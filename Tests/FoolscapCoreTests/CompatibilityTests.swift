import CoreGraphics
import Foundation
import ImageIO
import Testing
import simd

@testable import FoolscapCore

/// Files made by the first version must open exactly as they were.
@Suite struct CompatibilityTests {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/version1.sketchapp")

    @Test func version1ProjectsOpenUnchanged() throws {
        let p = try JSONDecoder().decode(Project.self, from: Data(contentsOf: file))
        #expect(p.kind == .clips)
        #expect(p.boards.count == 2 && p.boards[0].clips.count == 2)
        #expect(p.clips[0].name == "Euler" && p.clips[0].strokes.count == 2)
        #expect(p.clips[1].fixedDuration == 3.5)
        #expect(p.clips[1].strokes[0].kind == .highlighter)
        #expect(p.pacing == Pacing(speed: 1.5, evenness: 0.7, penLift: 0.05))
        #expect(p.export.frameRate == .f24 && p.export.alpha == .premultiplied)
        #expect(p.backdrop == .board && p.guides == .grid && p.customBackdrop == nil && p.guideStrength == 1)
        #expect(p.exports[p.clips[0].id]?.fileName == "Euler.mov")
        #expect(p.clips[0].strokes.allSatisfy { $0.nib == .round && $0.lineStyle == .solid })
        let ends = p.clips[0].strokes[0].points
        #expect(ends.first!.position == SIMD2(100, 100) && ends.last!.position == SIMD2(400, 120))
    }

    @Test func version1StrokesKeepTheirExactShapeAndTiming() throws {
        let p = try JSONDecoder().decode(Project.self, from: Data(contentsOf: file))
        for stroke in p.clips.flatMap(\.strokes) {
            let plain = StrokeGeometry(points: stroke.points, width: stroke.width, smoothing: stroke.smoothing,
                                       pressureResponse: stroke.kind == .highlighter ? 0 : stroke.pressureResponse)
            #expect(plain.nodes == stroke.geometry.nodes)
        }
    }

    /// Written by version 2: an endless sketch with shapes, a custom backdrop and saved PDF options.
    @Test func version2SketchesOpenUnchanged() throws {
        let file = file.deletingLastPathComponent().appendingPathComponent("version2.sketchpad")
        let p = try JSONDecoder().decode(Project.self, from: Data(contentsOf: file))
        #expect(p.kind == .sketch && p.paper == .endless && p.pages == 1 && p.pageCount == 1)
        #expect(p.customBackdrop == InkColor(hex: 0x10253F) && p.guides == .dots)
        #expect(p.pdf.pages == .a4 && p.pdf.background == .white)
        #expect(p.clips[0].strokes.count > 15 && p.clips[0].strokes.contains { $0.lineStyle == .dashed })
    }

    /// Up to version 3, sketches remembered how their ink was written. Opening and saving one must not
    /// throw that away: it is yours, and it can't be brought back.
    @Test func olderSketchesKeepWhatTheyRemember() throws {
        let file = file.deletingLastPathComponent().appendingPathComponent("version2.sketchpad")
        let old = try JSONDecoder().decode(Project.self, from: Data(contentsOf: file))
        let again = try ProjectFile.read(ProjectFile.data(for: old))
        #expect(zip(old.clips[0].strokes, again.clips[0].strokes).allSatisfy { $0.points == $1.points && $0.isTimed && $1.isTimed })
        #expect(old.clips[0].strokes.contains { ($0.points.last?.t ?? 0) > 0 })
    }

    @Test func onlySketchesTradeBlackAndWhite() {
        for kind in ProjectKind.allCases {
            var p = Project(kind: kind)
            p.boards[0].clips[0].strokes = [line(.zero, SIMD2(90, 0)), line(.zero, SIMD2(90, 9), color: red)]
            p.setBackdrop(.paper, custom: nil)
            let colors = p.clips[0].strokes.map(\.color)
            #expect(colors[1] == red)
            #expect(colors[0] == (kind == .sketch ? InkColor.neutral(on: p.backdropColor) : white))
            p.setBackdrop(.slate, custom: nil)
            #expect(p.clips[0].strokes[0].color == white, "and back again")
        }
    }

    @Test func pastedInkGoesWhereItCanBeSeen() {
        let frame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let there = CGRect(x: 100, y: 100, width: 400, height: 300)
        #expect(Placement.transform(for: there, visible: frame, frame: frame) == .identity, "clips keep lining up")
        let far = CGRect(x: 100, y: 46_000, width: 400, height: 300)
        let landed = Placement.transform(for: far, visible: frame, frame: frame).apply(far)
        #expect(frame.contains(landed) && abs(landed.width - 400) < 0.1, "moved, not resized")
        let huge = CGRect(x: 0, y: 0, width: 5000, height: 9000)
        #expect(frame.contains(Placement.transform(for: huge, visible: frame, frame: frame).apply(huge)), "shrunk to fit")
        let screen = CGRect(x: 0, y: 8000, width: 2000, height: 1200)
        let moved = Placement.transform(for: there, visible: screen, frame: nil).apply(there)
        #expect(screen.contains(moved) && abs(moved.width - 400) < 0.1)
        #expect(Placement.transform(for: there, visible: .null, frame: nil) == .identity)
    }

    @Test func newerFilesAreRefusedPolitely() throws {
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        json["version"] = 99
        let data = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: ProjectError.self) { try JSONDecoder().decode(Project.self, from: data) }
    }

    @Test func everythingNewSurvivesSaving() throws {
        var p = Project(kind: .sketch)
        p.paper = .strip
        p.stripWidth = 2100
        p.pageCount = 7
        p.customBackdrop = InkColor(hex: 0x123456)
        p.guides = .isometric
        p.guideStrength = 1.7
        p.pdf = PDFSettings(pages: .letter, background: .white, includesGuides: true)
        let points = line(.zero, SIMD2(100, 0)).points
        p.boards[0].clips[0].strokes = [Stroke(points: points, color: red, width: 5, nib: .calligraphy, lineStyle: .dashed)]
        let copy = try ProjectFile.read(ProjectFile.data(for: p))
        #expect(copy == p)
        #expect(copy.clips[0].strokes[0].nib == .calligraphy && copy.clips[0].strokes[0].lineStyle == .dashed)
    }
}
