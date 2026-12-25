import CoreGraphics
import Foundation
import ImageIO
import Testing
import simd

@testable import FoolscapCore

/// A file can be damaged on the disk, cut off by a full one, or made by another program. It may be refused,
/// but whatever is opened must be safe to look at, change, export and save. A crash here fails the whole suite.
@Suite struct DamagedFileTests {
    let renderer = try? InkRenderer.make()

    /// One of everything that is saved.
    private func sample(_ kind: ProjectKind) throws -> Project {
        var p = Project(kind: kind)
        let fixed = line(SIMD2(300, 300), SIMD2(700, 350)).fixed(true)
        p.boards[0].clips[0].strokes = [line(SIMD2(100, 100), SIMD2(400, 120)).restyled(.dashed), fixed,
                                        line(SIMD2(100, 500), SIMD2(900, 520), kind: .highlighter), line(SIMD2(50, 50), SIMD2(60, 900)).restyled(.dotted)]
        p.boards[0].clips[0].fixedDuration = 2
        p.customBackdrop = InkColor(hex: 0x204060)
        p.guides = .graph
        p.exportFolder = "/tmp/clips"
        p.exports[p.clips[0].id] = ExportRecord(fingerprint: "x", fileName: "Clip 1.mov")
        if kind == .sketch {
            p.paper = .a4
            p.boards[0].clips[0].strokes = p.boards[0].clips[0].strokes.map { $0.settled() }
            let context = try #require(CGContext.ink(width: 40, height: 30)), data = NSMutableData()
            let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
            #expect(CGImageDestinationFinalize(destination))
            p.pictures = try PictureFile(reading: data as Data).pictures()
        }
        return p
    }

    /// Everything the app does with a file as soon as it is open, and what a few clicks later would do.
    private func use(_ project: Project) throws {
        var p = project
        let bounds = p.contentBounds, screen = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let map = OverviewMap(content: OverviewMap.content(of: bounds, sheetWidth: p.sheetWidth.map { CGFloat($0) }, visible: screen),
                              visible: screen, size: CGSize(width: 200, height: 200))
        _ = map.visibleCorner(forFrameAt: CGPoint(x: 100, y: 100))
        for clip in p.clips {
            let timing = ClipTiming(strokes: clip.strokes, pacing: p.pacing, fixedDuration: clip.fixedDuration)
            for (i, stroke) in clip.strokes.enumerated() { _ = timing.reveal(of: i, stroke: stroke, at: timing.duration / 2) }
            _ = timing.completed(at: timing.duration / 2)
            if let performance = ClipPerformance(project: p, clipID: clip.id) {
                let job = ClipExporter.Job(performance: performance, settings: p.export, aspect: p.aspect, background: p.backdropColor,
                                           destination: URL(fileURLWithPath: "/tmp/never written"))
                #expect(job.totalFrames >= job.writingFrames && job.writingFrames > 0)
            }
        }
        let size = p.export.pixelSize(for: p.aspect)
        #expect(size.width > 0 && size.height > 0 && max(size.width, size.height) <= 16_384, "more than a graphics chip can draw")

        #expect(p.pages >= 1)
        if PDFExporter.pages(of: p).count < 6 {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
            defer { try? FileManager.default.removeItem(at: url) }
            _ = try? PDFExporter.write(p, to: url)
        }
        if let renderer {
            for scale: Float in [0.1, 2] {
                _ = try renderer.image(of: p.clips.flatMap(\.strokes).map { InkItem($0) }, pictures: p.pictures, width: 240, height: 160,
                                       viewport: Viewport(scale: scale), thinnest: 0.6)
            }
        }
        p.insertPage(at: 0)
        p.duplicatePage(0)
        p.movePage(0, to: 1)
        p.removePage(0)
        _ = p.addClip(after: p.clips[0].id)
        _ = p.addClip(after: p.clips[0].id)
        for value in [p.guideSpacing, p.guideStrength] { _ = Int(value) }
        for value in [p.pacing.speed, p.pacing.evenness, p.pacing.penLift, p.export.hold] { _ = Int(value * 1000) }
        // Saved and opened again, it is the same.
        let again = try ProjectFile.read(ProjectFile.data(for: project))
        #expect(again == project)
    }

    /// Where the numbers are in some JSON.
    private func numbers(in value: Any, at path: [Any] = []) -> [[Any]] {
        switch value {
        case let object as [String: Any]: object.sorted { $0.key < $1.key }.flatMap { numbers(in: $0.value, at: path + [$0.key]) }
        case let list as [Any]: list.enumerated().flatMap { numbers(in: $0.element, at: path + [$0.offset]) }
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID(): [path]
        default: []
        }
    }
    private func replacing(_ path: ArraySlice<Any>, in value: Any, with new: Any) -> Any {
        guard let step = path.first else { return new }
        if var object = value as? [String: Any], let key = step as? String {
            object[key] = replacing(path.dropFirst(), in: object[key]!, with: new)
            return object
        }
        var list = value as! [Any]
        list[step as! Int] = replacing(path.dropFirst(), in: list[step as! Int], with: new)
        return list
    }

    /// The project's JSON, and how to read it again after a change.
    private func parts(_ p: Project) throws -> (json: Any, read: (Any) throws -> Project) {
        let data = try ProjectFile.data(for: p)
        guard !p.pictures.isEmpty else {
            return (try JSONSerialization.jsonObject(with: data), { try ProjectFile.read(JSONSerialization.data(withJSONObject: $0)) })
        }
        func length(_ fromEnd: Int) -> Int { data[(data.count - fromEnd)..<(data.count - fromEnd + 8)].reversed().reduce(0) { $0 << 8 | Int($1) } }
        let project = length(24), list = length(16), end = data.count - 24 - list
        let json = try JSONSerialization.jsonObject(with: data[end - project..<end])
        return (json, { changed in
            let new = try JSONSerialization.data(withJSONObject: changed)
            var file = data[..<(end - project)] + new + data[end..<end + list]
            withUnsafeBytes(of: UInt64(new.count).littleEndian) { file.append(contentsOf: $0) }
            return try ProjectFile.read(Data(file + data[(end + list + 8)...]))
        })
    }

    @Test(arguments: ProjectKind.allCases) func impossibleNumbersDoNoHarm(_ kind: ProjectKind) throws {
        let (json, read) = try parts(sample(kind))
        try use(read(json))
        let paths = numbers(in: json)
        #expect(paths.count > 25)
        var opened = 0
        for path in paths {
            for value: Any in [0, -1, 1e-30, 1e9, -1e30, 1e300, Int.max, Int.min, "inf", "nan"] {
                guard let p = try? read(replacing(path[...], in: json, with: value)) else { continue }
                opened += 1
                try use(p)
            }
        }
        #expect(opened > paths.count * 5, "an odd number is no reason to refuse a whole file: \(opened) of \(paths.count * 10)")
    }

    @Test(arguments: [StrokeKind.pen, .highlighter], LineStyle.allCases) func impossiblePointsDoNoHarm(_ kind: StrokeKind, _ style: LineStyle) throws {
        for value: Float in [1e6, 1e9, 1e20, 3e38, -3e38, .infinity, .nan] {
            for field in 0..<4 {
                for isTimed in [true, false] {
                    var points = line(SIMD2(100, 100), SIMD2(400, 120)).points
                    switch field {
                    case 0: points[20].x = value
                    case 1: points[20].y = value
                    case 2: points[20].p = value
                    default: points[20].t = value
                    }
                    var p = Project(kind: isTimed ? .clips : .sketch)
                    p.boards[0].clips[0].strokes = [Stroke(kind: kind, points: points, color: red, width: 2, nib: .calligraphy, lineStyle: style, isTimed: isTimed)]
                    let read = try ProjectFile.read(ProjectFile.data(for: p))
                    #expect(read.clips[0].strokes[0].points.count >= points.count - 1, "the rest of the stroke is still there")
                    #expect(read.clips[0].strokes[0].geometry.nodes.count < 1_000_000)
                    try use(read)
                }
            }
        }
    }

    @Test(arguments: ProjectKind.allCases) func flippedAndMissingBytesDoNoHarm(_ kind: ProjectKind) throws {
        let data = try ProjectFile.data(for: sample(kind))
        // Always the same "random" places, so that a failure can be repeated.
        var state: UInt64 = 42
        func next(_ limit: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(limit))
        }
        var opened = 0
        for round in 0..<600 {
            var broken = data
            // Mostly bytes that belong into such a file. Others are noticed at once.
            for _ in 0...(round % 3) { broken[next(data.count)] = round % 4 == 0 ? UInt8(next(256)) : data[next(data.count)] }
            if round % 5 == 0 { broken = broken.prefix(next(data.count)) }
            guard let p = try? ProjectFile.read(broken) else { continue }
            opened += 1
            try use(p)
        }
        #expect(opened > 100, "most of the file is ink, where a wrong byte is only a wrong point: \(opened)")
    }

    @Test func aFolderOfSomebodyElseIsForgotten() throws {
        func folder(_ path: String, home: String = "/Users/ada") -> String? {
            var p = Project()
            p.exportFolder = path
            p.exports[p.clips[0].id] = ExportRecord(fingerprint: "x", fileName: "Clip 1.mov")
            p.forgetForeignFolder(home: home)
            #expect(p.exports.isEmpty == (p.exportFolder == nil))
            return p.exportFolder
        }
        #expect(folder("/Users/nobody-\(UUID().uuidString)/Movies/Foolscap/Euler") == nil)
        // Your own, even if it has to be made again. A disk that isn't plugged in must be noticed, not replaced.
        for path in ["/Users/ada/Movies/Foolscap/Euler", "/Users/Shared/Clips", "/Volumes/Films/Euler", "/Users/ada"] { #expect(folder(path) == path) }
        // It is there and can be used, whoever it belongs to.
        let there = NSHomeDirectory()
        #expect(folder(there) == there)
    }

    @Test func namesFitOnTheDisk() throws {
        let family = "👨‍👩‍👧‍👦", root = FileManager.default.temporaryDirectory.appendingPathComponent("names-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(root: root)
        for name in [String(repeating: family, count: 200), String(repeating: "∫", count: 300), String(repeating: "e\u{301}\u{302}\u{303}", count: 200)] {
            let short = name.asFileName(or: "Clip")
            #expect(short.count <= 80 && name.hasPrefix(short) && short.utf16.count <= 180)
            // With everything that is ever added to it.
            let workspace = try library.createWorkspace(name)
            let item = workspace.url.appendingPathComponent(short + " 12.sketchapp.sb-3e5775dc-KAwV5c")
            try Data("x".utf8).write(to: item)
        }
        #expect("a/b:c".asFileName(or: "Clip") == "a-b-c" && "  ".asFileName(or: "Clip") == "Clip" && ".hidden".asFileName(or: "Clip") == "_hidden")
        #expect((String(repeating: "a", count: 79) + " b").asFileName(or: "Clip").count == 79, "no space at the end")
    }

    @Test func sensibleNumbersStayExactlyAsTheyWere() throws {
        var p = try sample(.clips)
        p.pacing = Pacing(speed: 6, evenness: 1, penLift: 0.3)
        p.export.hold = 20
        (p.guideSpacing, p.guideStrength) = (160, 3)
        p.boards[0].clips[0].fixedDuration = 600
        p.boards[0].clips[0].strokes.append(line(SIMD2(-900_000, 0), SIMD2(0, 2_000_000)))
        let read = try ProjectFile.read(ProjectFile.data(for: p))
        #expect(read == p)
        #expect(zip(read.clips[0].strokes, p.clips[0].strokes).allSatisfy { $0.points == $1.points && $0.width == $1.width && $0.color == $1.color })
    }
}
