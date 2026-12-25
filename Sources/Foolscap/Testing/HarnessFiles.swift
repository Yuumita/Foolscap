#if DEBUG
import AppKit
import FoolscapCore
import simd

/// Opening, renaming, moving and deleting files in the library.
extension Harness {
    /// Renaming, moving, duplicating and deleting files, open or not.
    func checkFiles(_ video: ProjectDocument, _ controller: EditorWindowController, _ window: NSWindow) {
        let library = LibraryModel.shared
        var trashed: [String] = []
        library.discardFile = { url, done in
            trashed.append(url.lastPathComponent)
            done(Result { try FileManager.default.removeItem(at: url) }.failureOrNil)
        }
        func item(_ name: String) -> Library.Item? { library.items.first { $0.name == name } }
        library.createWorkspace("Topology", in: controller)
        library.create(.sketch, in: controller)
        wait { controller.model.isSketch }
        settle(0.2)
        guard let sketch = controller.document as? ProjectDocument, sketch !== video else { return check(false, "a sketch opens") }
        write(controller.canvas, "e+1", at: SIMD2(300, 300), height: 150)
        settle(0.05)
        guard let first = item("Sketch") else { return check(false, "the sketch is in its workspace") }
        let created = first.created

        library.rename(first, to: "Knots", in: controller)
        wait { sketch.fileURL?.lastPathComponent == "Knots.sketchpad" && item("Knots") != nil }
        check(item("Knots") != nil && item("Sketch") == nil && sketch.fileURL?.lastPathComponent == "Knots.sketchpad", "an open sketch can be renamed")
        check(window.title == "Knots", "the window follows (“\(window.title)”)")
        let ink = sketch.model.activeClip.strokes.count
        sketch.model.tool = .pen
        draw(controller.canvas, [SIMD2(100, 100), SIMD2(180, 130)])
        settle(0.02)
        var saved = false
        sketch.autosave(withImplicitCancellability: false) { _ in saved = true }
        wait { saved }
        check(saved && onDisk(sketch.fileURL)?.clips[0].strokes.count == ink + 1, "and keeps saving under its new name")
        library.refresh()
        check(item("Knots").map { abs($0.created.timeIntervalSince(created)) < 2 } == true, "saving keeps its place in the list")

        library.duplicate(sketch.fileURL!, in: controller)
        wait { controller.document !== sketch }
        check(item("Knots copy") != nil && controller.model.project.clips[0].strokes.count == ink + 1, "duplicating opens the copy")
        library.move(sketch.fileURL!, to: library.workspaces[0], in: controller)
        wait { sketch.fileURL?.path.contains("/General/") == true && item("Knots") == nil }
        check(item("Knots") == nil && sketch.fileURL?.path.contains("/General/") == true, "a file moves to another workspace while open")

        library.query = "knot"
        check(Set(library.items.map(\.name)) == ["Knots", "Knots copy"], "search looks in every workspace")
        library.query = ""

        library.rename(library.workspaces[1], to: "Knot theory", in: controller)
        let copy = controller.document as? ProjectDocument
        wait { library.current?.name == "Knot theory" && copy?.fileURL?.path.contains("/Knot theory/") == true }
        settle(0.2)
        check(copy?.fileURL?.path.contains("/Knot theory/") == true, "open files follow a renamed workspace")
        draw(controller.canvas, [SIMD2(300, 100), SIMD2(380, 130)])
        settle(0.02)
        saved = false
        copy?.autosave(withImplicitCancellability: false) { _ in saved = true }
        wait { saved }
        if let sheet = window.attachedSheet {
            note("a sheet is showing: " + texts(in: sheet.contentView).joined(separator: " | "))
            screenshot(sheet, "sheet")
        }
        check(saved && onDisk(copy?.fileURL)?.clips[0].strokes.count == ink + 2
            && !FileManager.default.fileExists(atPath: library.root.appendingPathComponent("Topology").path), "and save there, not in the old folder")

        // Two windows next to each other.
        library.open(video.fileURL!, in: nil)
        wait { !video.windowControllers.isEmpty }
        check(video.windowControllers.count == 1 && video.windowControllers[0] !== controller, "a file can open in a second window")
        library.open(video.fileURL!, in: controller)
        settle(0.2)
        check(controller.document === copy, "a file that is already showing comes forward instead of opening twice")
        video.windowControllers.first?.close()
        settle(0.2)

        if let open = item("Knots copy") {
            // The next file in the list turns out to be unreadable. Deleting must still go through.
            let broken = library.root.appendingPathComponent("Knot theory/Broken.sketchpad")
            try? Data("not a sketch".utf8).write(to: broken)
            library.refresh()
            library.trash(open.url, in: controller)
            wait { trashed.count == 1 && controller.document !== copy }
            settle(0.2)
            note("deleted \(trashed), listed \(library.items.map(\.name)), showing \((controller.document as? ProjectDocument)?.fileURL?.lastPathComponent ?? "nothing"), visible \(window.isVisible)")
            try? FileManager.default.removeItem(at: broken)
            check(trashed == ["Knots copy.sketchpad"] && item("Knots copy") == nil && window.isVisible, "deleting the open file shows another one")
        }
        if let current = library.current {
            library.trash(current, in: controller)
            wait { trashed.count == 2 }
            settle(0.3)
            check(library.workspaces.map(\.name) == ["General"] && window.isVisible
                && (controller.document as? ProjectDocument)?.fileURL?.path.contains("/General/") == true, "deleting a workspace moves on to the next")
        }

        // Settings for new files.
        Preferences.shared.useAsTemplate({ var p = Project(kind: .sketch); p.paper = .letter; p.guides = .lines; return p }())
        library.create(.sketch, in: controller)
        settle(0.3)
        check(controller.model.project.paper == .letter && controller.model.project.guides == .lines && controller.model.project.clips[0].strokes.isEmpty,
              "new sketches start with the chosen settings")
        note("files at the end: " + library.items.map { $0.url.lastPathComponent }.joined(separator: ", "))
        screenshot(window, "16-library")
    }
}
#endif
