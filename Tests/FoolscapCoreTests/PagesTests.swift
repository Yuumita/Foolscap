import CoreGraphics
import Foundation
import Metal
import Testing
import simd

@testable import FoolscapCore

@Suite struct PagesTests {
    let height: Float = 1754

    /// One stroke in the middle of each page, told apart by where it starts sideways.
    func notebook(_ count: Int) -> Project {
        var p = Project(kind: .sketch)
        p.paper = .a4
        p.boards[0].clips[0].strokes = (0..<count).map { i in
            line(SIMD2(Float(100 + i), (Float(i) + 0.5) * height), SIMD2(600, (Float(i) + 0.5) * height))
        }
        return p
    }
    /// Which original page is on each page now. nil = blank.
    func layout(_ p: Project) -> [Int?] {
        (0..<p.pages).map { page in
            p.clips[0].strokes.first { p.page(of: $0) == page }.map { Int($0.points[0].x) - 100 }
        }
    }
    func offsetOnPage(_ p: Project) -> [Float] {
        p.clips[0].strokes.map { $0.points[0].y.truncatingRemainder(dividingBy: height) }
    }

    @Test func pagesCanGoAnywhere() {
        var p = notebook(3)
        #expect(p.pages == 3 && layout(p) == [0, 1, 2])
        p.insertPage(at: 1)
        #expect(layout(p) == [0, nil, 1, 2])
        p.insertPage(at: 0)
        #expect(layout(p) == [nil, 0, nil, 1, 2])
        p.insertPage(at: 5)
        #expect(layout(p) == [nil, 0, nil, 1, 2, nil], "a blank page at the end counts")
        #expect(offsetOnPage(p).allSatisfy { abs($0 - height / 2) < 0.01 }, "ink keeps its place on the page")
        p.insertPage(at: 9)
        #expect(p.pages == 6, "nonsense is ignored")
    }

    @Test func pagesMoveBothWays() {
        var p = notebook(5)
        p.movePage(0, to: 3)
        #expect(layout(p) == [1, 2, 3, 0, 4])
        p.movePage(3, to: 0)
        #expect(layout(p) == [0, 1, 2, 3, 4])
        p.movePage(4, to: 1)
        #expect(layout(p) == [0, 4, 1, 2, 3])
        #expect(p.clips[0].strokes.count == 5)
    }

    @Test func pagesCanBeRemovedAndCopied() {
        var p = notebook(3)
        p.duplicatePage(1)
        #expect(layout(p) == [0, 1, 1, 2] && p.clips[0].strokes.count == 4)
        #expect(Set(p.clips[0].strokes.map(\.id)).count == 4)
        p.removePage(0)
        #expect(layout(p) == [1, 1, 2])
        p.removePage(2)
        p.removePage(1)
        p.removePage(0)
        #expect(p.pages == 1 && p.clips[0].strokes.isEmpty, "one blank page always remains")
        p.removePage(0)
        #expect(p.pages == 1)
    }

    @Test func aStrokeAcrossTheFoldMovesWhole() {
        var p = notebook(2)
        // Starts on the first page, but most of it is on the second.
        p.boards[0].clips[0].strokes.append(line(SIMD2(900, height - 50), SIMD2(900, height + 400)))
        p.insertPage(at: 1)
        let moved = p.clips[0].strokes[2]
        #expect(abs(moved.points[0].y - (2 * height - 50)) < 0.01 && abs(moved.bounds.height - (450 + 8)) < 1)
        // A letter that dips a little under the last line doesn't add a page.
        #expect(Project.pages(count: 1, contentBottom: 1754.3, height: 1754) == 1)
        #expect(Project.pages(count: 1, contentBottom: 1760, height: 1754) == 2)
    }

    @Test func sheetsWithoutPagesHaveNone() {
        for paper in [Paper.endless, .strip] {
            var p = notebook(3)
            p.paper = paper
            let before = p
            p.insertPage(at: 1)
            p.removePage(0)
            p.movePage(0, to: 1)
            p.duplicatePage(0)
            #expect(p == before && p.pages == 1)
        }
    }

    @Test func movedInkKeepsItsExactShape() {
        let stroke = Stroke(points: line(SIMD2(3, 7), SIMD2(420, 260)).points, color: white, width: 9, nib: .calligraphy, lineStyle: .dashed)
        _ = (stroke.geometry, stroke.clock)
        let quick = stroke.transformed(InkTransform(offset: SIMD2(0, 3508)))
        let fresh = Stroke(points: quick.points, color: white, width: 9, nib: .calligraphy, lineStyle: .dashed)
        #expect(quick.geometry.nodes.count == fresh.geometry.nodes.count)
        #expect(zip(quick.geometry.nodes, fresh.geometry.nodes).allSatisfy { simd_distance($0, $1) < 0.01 })
        #expect(abs(quick.bounds.minY - fresh.bounds.minY) < 0.01 && quick.clock.handTime == stroke.clock.handTime)
    }

    @Test func blankPagesArePrintedToo() throws {
        var p = notebook(2)
        p.insertPage(at: 1)
        p.insertPage(at: 3)
        let pages = PDFExporter.pages(of: p)
        #expect(pages.map(\.strokes.count) == [1, 0, 1, 0])
    }

    @Test func aFixedWidthPagePrintsAtThatWidth() throws {
        var p = Project(kind: .sketch)
        p.paper = .strip
        p.stripWidth = 1000
        p.boards[0].clips[0].strokes = [line(SIMD2(300, 200), SIMD2(500, 200)), line(SIMD2(300, 7000), SIMD2(500, 7000))]
        let one = PDFExporter.pages(of: p)
        #expect(one.count == 1 && one[0].area.minX == 0 && one[0].area.width == 1000 && one[0].area.minY == 0)
        #expect(one[0].area.maxY > 7000 && one[0].area.maxY < 7100)
        p.stripWidth = 2000
        p.pdf.pages = .a4
        let cut = PDFExporter.pages(of: p)
        #expect(cut.allSatisfy { $0.area.minX == 0 && $0.area.width == 2000 })
        #expect(cut.map(\.strokes.count).reduce(0, +) == 2)
    }

    @Test func swappedInkUsesYourOwnBlack() {
        var p = Project(kind: .sketch)
        p.boards[0].clips[0].strokes = [line(.zero, SIMD2(90, 0)), line(.zero, SIMD2(90, 9), color: red)]
        let mine = InkColor(hex: 0x000000)
        p.setBackdrop(.white, custom: nil, colors: [red, InkColor(hex: 0x555555), mine])
        #expect(p.backdropColor == InkColor(hex: 0xFFFFFF))
        #expect(p.clips[0].strokes.map(\.color) == [mine, red])
    }

    @Test(.needsGPU) func paperEndsAfterTheLastPage() throws {
        // Reads the picture back through the same pass that draws the screen.
        let renderer = try InkRenderer.make()
        func look(_ range: (Float, Float, Float), _ y: Int) throws -> Int {
            let target = try renderer.makeTarget(width: 40, height: 100, cpuReadable: true)
            let output = try renderer.makeTarget(width: 40, height: 100, cpuReadable: true)
            var style = BackdropStyle(surround: InkColor(hex: 0), paper: white, guide: white, guideStrength: 0, guides: .none,
                                      spacing: 60, frame: SIMD2(40, 40), layout: .pages)
            style.paperRange = range
            let commands = renderer.queue.makeCommandBuffer()!
            try renderer.draw([], into: target, viewport: Viewport(scale: 1), clear: true, commands: commands)
            renderer.present(target, over: style, viewport: Viewport(scale: 1), to: output.texture, commands: commands)
            commands.commit()
            commands.waitUntilCompleted()
            var pixel = [UInt8](repeating: 0, count: 4)
            output.texture.getBytes(&pixel, bytesPerRow: 4, from: MTLRegionMake2D(20, y, 1, 1), mipmapLevel: 0)
            return Int(pixel[0])
        }
        #expect(try look((0, 40, 40), 20) == 255 && look((0, 40, 40), 95) == 0)
        let spare = try look((0, 40, 40), 60)
        #expect(spare > 60 && spare < 200, "the next page is there, but paler")
        #expect(try look((40, 80, 0), 20) == 0 && look((40, 80, 0), 60) == 255, "one page at a time shows only that one")
    }

    @Test func pastedInkReachesTheFrameBeforeAnythingIsOnScreen() {
        let far = CGRect(x: 100, y: 46_562, width: 221, height: 207), frame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        for visible in [CGRect.null, .zero, CGRect(x: -500, y: 900, width: 0, height: 0)] {
            let move = Placement.transform(for: far, visible: visible, frame: frame)
            #expect(abs(CGFloat(move.offset.x) + far.midX * CGFloat(move.scale) - 960) < 1)
            #expect(abs(CGFloat(move.offset.y) + far.midY * CGFloat(move.scale) - 540) < 1)
        }
    }

    @Test func theMapFollowsWhereYouAre() {
        let size = CGSize(width: 196, height: 220)
        func map(_ visible: CGRect, contentBottom: CGFloat) -> OverviewMap {
            let ink = CGRect(x: 100, y: 100, width: 1300, height: contentBottom - 100)
            return OverviewMap(content: OverviewMap.content(of: ink, sheetWidth: 1600, visible: visible), visible: visible, size: size)
        }
        let short = map(CGRect(x: 0, y: 0, width: 1600, height: 1000), contentBottom: 2000)
        #expect(short.window.contains(short.content), "a short sketch fits")
        // The frame can be read off the map and dragged to exactly where it already is, anywhere in a long sketch.
        for y in stride(from: CGFloat(0), through: 59_000, by: 5900) {
            let visible = CGRect(x: 0, y: y, width: 1600, height: 1000)
            let long = map(visible, contentBottom: 60_000), frame = long.toMap(visible)
            #expect(frame.height >= 39.9 && frame.minY >= -0.01 && frame.maxY <= size.height + 0.01)
            #expect(abs(long.visibleCorner(forFrameAt: frame.origin).y - y) < 1)
        }
        let long = map(CGRect(x: 0, y: 0, width: 1600, height: 1000), contentBottom: 60_000)
        #expect(abs(long.visibleCorner(forFrameAt: CGPoint(x: 0, y: size.height)).y - 59_000) < 1, "dragging to the bottom reaches the end")
        // Endless in every direction, far off to the left of the ink.
        let visible = CGRect(x: -9000, y: 0, width: 2000, height: 1200)
        let wide = OverviewMap(content: OverviewMap.content(of: CGRect(x: 0, y: 0, width: 900, height: 700), sheetWidth: nil, visible: visible),
                               visible: visible, size: size)
        #expect(abs(wide.visibleCorner(forFrameAt: wide.toMap(visible).origin).x + 9000) < 2)
        let empty = OverviewMap(content: OverviewMap.content(of: .null, sheetWidth: nil, visible: visible), visible: visible, size: size)
        #expect(empty.window.contains(visible))
    }

    @Test(.needsGPU) func tinyOverviewsStillShowTheInk() throws {
        let renderer = try InkRenderer.make()
        let ink = [InkItem(line(SIMD2(0, 1000), SIMD2(4000, 1000), width: 4))]
        func brightest(_ thinnest: Float) throws -> Int {
            let p = Pixels(try renderer.image(of: ink, width: 40, height: 20, viewport: Viewport(scale: 0.01), thinnest: thinnest))
            return (0..<20).map { p[20, $0].a }.max()!
        }
        #expect(try brightest(0) < 140 && brightest(0.7) > 170)
    }
}
