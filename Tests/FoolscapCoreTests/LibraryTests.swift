import CoreGraphics
import Foundation
import ImageIO
import Testing
import simd

@testable import FoolscapCore

@Suite struct LibraryTests {
    func withLibrary(_ body: (Library) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("library-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try body(Library(root: root))
    }

    @Test func workspacesKeepTheirOrderAndColour() throws {
        try withLibrary { library in
            #expect(library.workspaces().isEmpty)
            let b = try library.createWorkspace("Topology")
            let a = try library.createWorkspace("Analysis")
            #expect(library.workspaces().map(\.name) == ["Topology", "Analysis"])
            #expect(a.tint != b.tint)
            library.moveWorkspace(a, by: -1)
            library.setTint(5, of: b)
            let renamed = try library.renameWorkspace(b, to: "Knots")
            #expect(library.workspaces().map(\.name) == ["Analysis", "Knots"])
            #expect(library.workspaces()[1].tint == 5 && renamed.name == "Knots")
        }
    }

    @Test func filesKeepTheOrderTheyWerePutIn() throws {
        try withFolders { library, outside in
            for workspace in [try library.createWorkspace("Maths"), try library.link(outside)] {
                func names(_ url: URL? = nil) -> [String] { library.arrangedItems(in: url ?? workspace.url, otherwise: .name).map(\.name) }
                for name in ["A", "B", "C"] { try library.create(Project(kind: .sketch), name: name, in: workspace.url) }
                #expect(names() == ["A", "B", "C"] && !library.isArranged(workspace.url) && !library.useArrangement(true, in: workspace.url))
                let items = library.items(in: workspace.url, order: .name)
                library.arrange([items[2], items[0], items[1]], in: workspace.url)
                #expect(names() == ["C", "A", "B"] && library.isArranged(workspace.url))

                // New ones come first, renamed ones stay where they are, and what is gone leaves no gap.
                try library.create(Project(kind: .clips), name: "New", in: workspace.url)
                let renamed = try library.renamedURL(items[0].url, to: "Z")
                try FileManager.default.moveItem(at: items[0].url, to: renamed)
                library.itemMoved(from: items[0].url, to: renamed)
                #expect(names() == ["New", "C", "Z", "B"])
                try FileManager.default.removeItem(at: items[2].url)
                #expect(names() == ["New", "Z", "B"])

                // Sorted by name for a while, then back again, also after a restart.
                library.useArrangement(false, in: workspace.url)
                #expect(names() == ["B", "New", "Z"])
                library.useArrangement(true, in: workspace.url)
                #expect(Library(root: library.root, linked: library.linked).arrangedItems(in: workspace.url, otherwise: .name).map(\.name) == ["New", "Z", "B"])

                // It goes with the workspace.
                let moved = try library.renameWorkspace(workspace, to: workspace.name + " 2")
                if moved.isLinked { library.linkMoved(from: workspace.url, to: moved.url) }
                #expect(names(moved.url) == ["New", "Z", "B"])
                #expect(library.workspaces().contains { $0.name == moved.name })
            }
        }
    }

    @Test func notesFromEarlierVersionsStillCount() throws {
        try withLibrary { library in
            try library.createWorkspace("A")
            let b = try library.createWorkspace("B")
            try Data(#"{"order":["B","A"],"tints":{"B":5}}"#.utf8).write(to: library.root.appendingPathComponent(".library.json"))
            #expect(library.workspaces().map(\.name) == ["B", "A"] && library.workspaces()[0].tint == 5 && !library.isArranged(b.url))
        }
    }

    /// A library, and a folder next to it that has nothing to do with it.
    func withFolders(_ body: (_ library: Library, _ outside: URL) throws -> Void) throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let outside = Library.plain(home).appendingPathComponent("Uni")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try body(Library(root: home.appendingPathComponent("Library")), outside)
    }

    @Test func aWorkspaceCanBeAnyFolder() throws {
        try withFolders { library, outside in
            let files = FileManager.default
            try Data("notes".utf8).write(to: outside.appendingPathComponent("notes.txt"))
            let general = try library.createWorkspace("General"), uni = try library.link(outside)
            #expect(library.workspaces() == [general, uni] && uni.isLinked && uni.name == "Uni" && uni.tint != general.tint)
            #expect(try library.link(outside) == uni && library.linked.count == 1, "adding it twice changes nothing")
            let file = try library.create(Project(kind: .sketch), name: "Algebra", in: uni.url)
            #expect(library.items(in: uni.url).map(\.name) == ["Algebra"] && library.workspace(containing: file) == uni)

            // Order and colour work as for the others, and are still there next time.
            library.moveWorkspace(uni, by: -1)
            library.setTint(6, of: uni)
            let again = Library(root: library.root, linked: library.linked)
            #expect(again.workspaces().map(\.name) == ["Uni", "General"] && again.workspaces()[0].tint == 6)

            // Renaming renames the folder where it is.
            let maths = try library.renameWorkspace(library.workspaces()[0], to: "Maths")
            library.linkMoved(from: uni.url, to: maths.url)
            #expect(maths.isLinked && maths.url.path == outside.deletingLastPathComponent().appendingPathComponent("Maths").path)
            #expect(library.workspaces().map(\.name) == ["Maths", "General"] && library.workspaces()[0].tint == 6)
            #expect(try String(contentsOf: maths.url.appendingPathComponent("notes.txt"), encoding: .utf8) == "notes")
            #expect(throws: Library.LibraryError.self) { try library.renameWorkspace(maths, to: "library") }

            // Taking it off the list leaves everything where it is.
            library.unlink(maths)
            library.unlink(general)
            #expect(library.workspaces().map(\.name) == ["General"] && files.fileExists(atPath: maths.url.appendingPathComponent("Algebra.sketchpad").path))
        }
    }

    @Test func foldersThatCannotBeWorkspaces() throws {
        try withFolders { library, outside in
            let files = FileManager.default
            let general = try library.createWorkspace("General")
            #expect(throws: Library.LibraryError.self) { try library.link(library.root) }
            #expect(try library.link(general.url) == general && library.linked.isEmpty, "it is one already")
            #expect(throws: Library.LibraryError.self) { try library.link(outside.appendingPathComponent("Nowhere")) }
            try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: outside.path)
            #expect(throws: Library.LibraryError.self) { try library.link(outside) }
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: outside.path)
            // A new one somewhere else, next to something of that name.
            let place = outside.deletingLastPathComponent(), new = try library.createWorkspace("Uni", in: place)
            #expect(new.isLinked && new.name == "Uni 2" && files.fileExists(atPath: place.appendingPathComponent("Uni 2").path))
            #expect(try !library.createWorkspace("Inside", in: library.root).isLinked)
            // Gone from the disk, it isn't listed. Nor is one that has moved into the library.
            try files.moveItem(at: new.url, to: library.root.appendingPathComponent("Uni 2"))
            #expect(library.workspaces().map(\.name) == ["General", "Inside", "Uni 2"] && !library.workspaces()[2].isLinked)
        }
    }

    @Test func aLinkedFolderIsFoundAgain() throws {
        try withFolders { library, outside in
            let files = FileManager.default, moved = outside.deletingLastPathComponent().appendingPathComponent("Moved/University")
            var folder = LinkedFolder(outside)
            folder = try JSONDecoder().decode(LinkedFolder.self, from: JSONEncoder().encode(folder))
            #expect(folder.find()?.path == outside.path && folder.name == "Uni")
            _ = try library.createWorkspace("General")
            let uni = try library.link(outside)
            library.setTint(5, of: uni)
            // As Finder would.
            try files.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.moveItem(at: outside, to: moved)
            #expect(folder.find(elsewhere: false) == nil && library.workspaces().map(\.name) == ["General"])
            #expect(folder.find()?.path == moved.path && folder.path == moved.path)
            library.linkMoved(from: outside, to: moved)
            #expect(library.workspaces().map(\.name) == ["General", "University"] && library.workspaces()[1].tint == 5)
            // Not from the Trash.
            let trash = moved.deletingLastPathComponent().appendingPathComponent(".Trash/University")
            try files.createDirectory(at: trash.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.moveItem(at: moved, to: trash)
            #expect(folder.find() == nil && folder.path == moved.path)
        }
    }

    @Test func aLibraryThatCannotBeRead() throws {
        try withFolders { library, _ in
            #expect(!library.isReadable)
            _ = try library.createWorkspace("General")
            #expect(library.isReadable)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: library.root.path)
            #expect(!library.isReadable && library.workspaces().isEmpty)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: library.root.path)
        }
    }

    @Test func videosWithTheOldEndingStayWhatTheyAre() throws {
        try withLibrary { library in
            let workspace = try library.createWorkspace("Work").url, old = workspace.appendingPathComponent("Euler.sketchapp")
            try ProjectFile.write(Project(), to: old)
            #expect(library.items(in: workspace).map(\.name) == ["Euler"] && library.items(in: workspace)[0].kind == .clips)
            #expect(try library.renamedURL(old, to: "Gauss").lastPathComponent == "Gauss.sketchapp")
            // One name, whatever the ending.
            #expect(try library.create(Project(), name: "Euler", in: workspace).lastPathComponent == "Euler 2.foolscap")
            #expect(try library.duplicate(old).lastPathComponent == "Euler copy.foolscap")
        }
    }

    @Test func whatACrashLeavesBehindIsClearedAwayOrRescued() throws {
        try withLibrary { library in
            let home = try library.createWorkspace("General").url
            func at(_ name: String) -> URL { home.appendingPathComponent(name) }
            func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: home.path).sorted() }
            var project = Project(kind: .sketch)
            project.updateClip(project.clips[0].id) { $0.strokes = [Stroke(points: [InkPoint(x: 1, y: 2, p: 0.5, t: 0)], color: .init(hex: 0), width: 5)] }
            let good = try ProjectFile.data(for: project), half = good.dropLast(30)
            for (name, data) in ["Fine.sketchpad": good, "Fine.sketchpad.sb-3e5775dc-KAwV5c": half, "Fine.sketchpad.sb-3e5775dc-KAwV5d": good,
                                 "Gone.sketchpad.sb-3e5775dc-KAwV5c": good, "Torn.sketchpad": half, "Torn.sketchpad.sb-3e5775dc-KAwV5c": good,
                                 "Lost.sketchpad": half, "Lost.sketchpad.sb-3e5775dc-KAwV5c": half, ".x.new": half, "Notes.txt": half, "My~.sketchpad": good] {
                try data.write(to: at(name))
            }
            // Too recent: it may belong to a save that is going on right now.
            #expect(library.tidy { _ in Issue.record("nothing is old enough") }.isEmpty)
            var discarded: [String] = []
            let rescued = library.tidy(olderThan: -5) { discarded.append($0.lastPathComponent); try? FileManager.default.removeItem(at: $0) }
            #expect(discarded.sorted() == [".x.new", "Fine.sketchpad.sb-3e5775dc-KAwV5c", "Fine.sketchpad.sb-3e5775dc-KAwV5d"])
            #expect(rescued.map(\.lastPathComponent).sorted() == ["Gone.sketchpad", "Torn (rescued).sketchpad"])
            #expect(try names() == ["Fine.sketchpad", "Gone.sketchpad", "Lost.sketchpad", "Lost.sketchpad.sb-3e5775dc-KAwV5c", "My~.sketchpad", "Notes.txt", "Torn (rescued).sketchpad", "Torn.sketchpad"])
            #expect(try ProjectFile.read(at("Gone.sketchpad")) == project && ProjectFile.read(at("Torn (rescued).sketchpad")) == project)
            // A file may be called that. It is only left out next to the version that replaces it.
            #expect(library.items(in: home).contains { $0.name == "My~" })
            try good.write(to: at("My.sketchpad"))
            #expect(!library.items(in: home).contains { $0.name == "My~" })
        }
    }

    @Test func impossibleNumbersDontCostTheFile() throws {
        var project = Project(kind: .sketch)
        let points = [InkPoint(x: 1, y: 2, p: 0.5, t: 0), InkPoint(x: .nan, y: 2, p: 0.5, t: 0.1), InkPoint(x: 3, y: 2, p: .infinity, t: 0.2), InkPoint(x: 4, y: 5, p: 0.5, t: 0.3)]
        project.updateClip(project.clips[0].id) {
            $0.strokes = [Stroke(points: points, color: .init(hex: 0), width: .nan), Stroke(points: [points[1]], color: .init(hex: 0), width: 5), Stroke(points: [points[0]], color: .init(hex: 0), width: 5)]
        }
        let read = try ProjectFile.read(ProjectFile.data(for: project)).clips[0].strokes
        #expect(read.count == 3 && read[0].points.map(\.x) == [1, 4] && read[0].width == 7 && read[1].points.count == 1 && read[2].points == [points[0]])
    }

    /// Whatever happened to a file on the disk, reading it may fail, but never crash the app.
    @Test func damagedFilesAreRefusedWithoutCrashing() throws {
        var project = Project(kind: .sketch)
        project.updateClip(project.clips[0].id) { $0.strokes = (0..<20).map { i in Stroke(points: (0..<9).map { InkPoint(x: Float($0 * i), y: 2, p: 0.5, t: Float($0)) }, color: .init(hex: 0), width: 5) } }
        let plain = try ProjectFile.data(for: project)
        let context = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let png = NSMutableData()
        let to = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(to, context.makeImage()!, nil)
        CGImageDestinationFinalize(to)
        project.pictures = try PictureFile(reading: png as Data).pictures()
        let full = try ProjectFile.data(for: project)
        #expect(try ProjectFile.read(full).pictures.count == 1)
        var random = SystemRandomNumberGenerator(), refused = 0
        for round in 0..<3000 {
            var data = round % 2 == 0 ? plain : full
            switch round % 5 {
            case 0: data = data.prefix(Int.random(in: 0..<data.count, using: &random))
            case 1: data = data.dropFirst(Int.random(in: 1..<data.count, using: &random))
            // The lengths and the list of pictures are at the very end.
            case 2: for _ in 0..<3 { data[data.count - Int.random(in: 1...min(400, data.count), using: &random)] = .random(in: 0...255) }
            case 3: for _ in 0..<8 { data[Int.random(in: 0..<data.count, using: &random)] = .random(in: 0...255) }
            default:
                let from = Int.random(in: 0..<data.count, using: &random)
                data.replaceSubrange(from..<min(data.count, from + 64), with: Data(count: min(64, data.count - from)))
            }
            do {
                let read = try ProjectFile.read(data)
                _ = (read.contentBounds, read.clips.flatMap(\.strokes).map(\.bounds), try ProjectFile.data(for: read))
            } catch { refused += 1 }
        }
        #expect(refused > 1000)
    }

    @Test func namesNeverCollide() throws {
        try withLibrary { library in
            let w = try library.createWorkspace("Work")
            #expect(try library.createWorkspace("work").name == "work 2")
            let first = try library.create(Project(), name: "Limits", in: w.url)
            // A different kind of file with the same name is still confusing, so it gets a number too.
            let second = try library.create(Project(kind: .sketch), name: "limits", in: w.url)
            #expect(second.lastPathComponent == "limits 2.sketchpad")
            #expect(throws: Library.LibraryError.self) { try library.renamedURL(second, to: "LIMITS") }
            #expect(try library.renamedURL(first, to: "LIMITS").lastPathComponent == "LIMITS.foolscap")
            #expect(throws: Library.LibraryError.self) { try library.createWorkspace("  ") }
            #expect(try library.createWorkspace("a/b").name == "a-b")
        }
    }

    @Test func itemsKnowTheirKindAndHome() throws {
        try withLibrary { library in
            let w = try library.createWorkspace("Work")
            let url = try library.create(Project(kind: .sketch), name: "Notes", in: w.url)
            try Data("x".utf8).write(to: w.url.appendingPathComponent("unrelated.txt"))
            try Data("x".utf8).write(to: w.url.appendingPathComponent("Notes~.sketchpad"))
            let items = library.items(in: w.url)
            #expect(items.map(\.name) == ["Notes"] && items[0].kind == .sketch)
            #expect(library.workspace(containing: url)?.name == "Work")
            #expect(library.workspace(containing: URL(fileURLWithPath: "/tmp/x.foolscap")) == nil)
        }
    }

    @Test func aDuplicateDoesNotShareExportedClips() throws {
        try withLibrary { library in
            let w = try library.createWorkspace("Work")
            var p = project([[line(.zero, SIMD2(50, 50))]])
            p.exportFolder = "/somewhere"
            p.exports = [p.clips[0].id: ExportRecord(fingerprint: "a", fileName: "Clip 1.mov")]
            let copy = try library.duplicate(try library.create(p, name: "Video", in: w.url))
            #expect(copy.lastPathComponent == "Video copy.foolscap")
            let opened = try JSONDecoder().decode(Project.self, from: Data(contentsOf: copy))
            #expect(opened.exportFolder == nil && opened.exports.isEmpty)
            #expect(opened.clips[0].strokes.count == 1)
        }
    }
}
