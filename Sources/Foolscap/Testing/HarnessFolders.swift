#if DEBUG
import AppKit
import FoolscapCore
import simd

/// The first start, workspaces in other folders, and a library that can't be reached.
extension Harness {
    /// Answers the dialogs that a piece of work brings up, one after another.
    /// - Returns: what each of them said.
    private func answering(_ buttons: [String], _ work: () -> Void) -> [String] {
        var left = buttons, said: [String] = [], last: NSWindow?
        func all(_ view: NSView?) -> [NSButton] { view.map { ($0 as? NSButton).map { [$0] } ?? $0.subviews.flatMap(all) } ?? [] }
        let timer = after(0.05, repeats: true) {
            guard let dialog = NSApp.modalWindow, dialog !== last else { return }
            last = dialog
            said.append(self.texts(in: dialog.contentView).joined(separator: " "))
            if said.count == 1 { self.screenshot(dialog, "62-dialog-\(said[0].split(separator: " ").prefix(3).joined(separator: "-"))") }
            let wanted = left.isEmpty ? "" : left.removeFirst()
            if let button = all(dialog.contentView).first(where: { $0.title == wanted }) { button.performClick(nil) }
            else { said.append("no button “\(wanted)” among \(all(dialog.contentView).map(\.title))"); NSApp.abortModal() }
        }
        work()
        timer.invalidate()
        return said
    }

    func checkFolders(_ video: ProjectDocument, _ controller: EditorWindowController, _ window: NSWindow) {
        let library = LibraryModel.shared, files = FileManager.default
        let place = out.appendingPathComponent("Elsewhere"), uni = place.appendingPathComponent("Uni")
        let choose = LibraryFolder.choose
        defer { LibraryFolder.choose = choose }
        try? files.removeItem(at: place)
        try? files.createDirectory(at: uni, withIntermediateDirectories: true)
        try? Data("notes".utf8).write(to: uni.appendingPathComponent("notes.txt"))
        func names() -> [String] { library.workspaces.map(\.name) }
        func isThere(_ url: URL) -> Bool { files.fileExists(atPath: url.path) }
        readTheWindow()

        // The first start.
        let fresh = place.appendingPathComponent("Fresh Library"), other = place.appendingPathComponent("Other Library")
        check(LibraryFolder.isFirstStart(chosen: nil, standard: fresh) && !LibraryFolder.isFirstStart(chosen: "/x", standard: fresh)
            && !LibraryFolder.isFirstStart(chosen: nil, standard: uni), "only somebody without a library is asked")
        var used: [URL] = []
        var said = answering(["Start"]) { LibraryFolder.welcome(standard: fresh) { used.append($0); return nil } }
        check(said.count == 1 && said[0].contains("Fresh Library") && used == [fresh] && !isThere(fresh), "the first start says where things go: \(said)")
        LibraryFolder.choose = { _, _, _ in other }
        used = []
        said = answering(["Choose Another Folder…", "Start"]) { LibraryFolder.welcome(standard: fresh) { used.append($0); return nil } }
        check(said.count == 2 && said[1].contains("Other Library") && used == [other], "another folder can be chosen")
        used = []
        said = answering(["Start", "OK", "Start"]) {
            LibraryFolder.welcome(standard: fresh) { used.append($0); return used.count == 1 ? Library.LibraryError.notWritable("Fresh Library") : nil }
        }
        check(said.count == 3 && said[1].contains("can't save anything") && used.count == 2, "a folder that can't be used is refused, and it asks again")

        // Another folder as a workspace, from the menu of workspaces.
        func workspaces(_ path: String...) -> [String]? {
            wait(2) { self.find("Workspace: ", in: window) != nil }
            settle(0.2)
            guard let menu = find("Workspace: ", in: window) else { check(false, "the menu of workspaces is there"); return nil }
            return self.choose(path, at: menu.center, in: window, right: false)
        }
        LibraryFolder.choose = { _, _, _ in uni }
        _ = workspaces("Add Folder as Workspace…")
        check(names() == ["General", "Uni"] && library.current?.name == "Uni" && library.current?.isLinked == true, "any folder can be a workspace (\(names()))")
        library.create(.sketch, in: controller)
        wait { controller.model.isSketch }
        settle(0.2)
        draw(controller.canvas, [SIMD2(100, 100), SIMD2(300, 160)])
        func save(_ document: NSDocument?) {
            var isSaved = false
            document?.autosave(withImplicitCancellability: false) { _ in isSaved = true }
            wait { isSaved }
        }
        save(controller.document as? NSDocument)
        check(onDisk(uni.appendingPathComponent("Sketch.sketchpad"))?.clips[0].strokes.count == 1, "new files are saved in there")
        check(library.contains(controller.model.fileURL), "and belong to it")
        library.query = "sketch"
        check(library.items.map(\.name) == ["Sketch"], "the search looks there as well")
        library.query = ""
        library.select(library.workspaces[0])
        let sketch = uni.appendingPathComponent("Sketch.sketchpad")
        library.move(video.fileURL!, to: library.workspaces[1], in: controller)
        wait { video.fileURL?.path.contains("/Uni/") == true && library.items.isEmpty }
        check(video.fileURL?.path.contains("/Elsewhere/Uni/") == true && library.items.isEmpty, "files can be moved there (\(video.fileURL?.path ?? "nowhere"), left \(library.items.map(\.name)), \(texts(in: window.attachedSheet?.contentView)))")
        library.link(uni, in: controller)
        check(names() == ["General", "Uni"] && library.current?.name == "Uni", "adding it again only shows it")

        // Renamed here, and moved in Finder, with a file open.
        library.rename(library.current!, to: "Maths", in: controller)
        wait { library.current?.name == "Maths" }
        let maths = place.appendingPathComponent("Maths")
        wait { controller.model.fileURL?.path.contains("/Maths/") == true }
        check(names() == ["General", "Maths"] && isThere(maths.appendingPathComponent("notes.txt")) && controller.model.fileURL?.path.contains("/Maths/") == true, "renaming it renames the folder, and open files follow")
        library.setTint(6, of: library.current!)
        let moved = place.appendingPathComponent("Archive/Mathematics")
        try? files.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Finder tells whoever has something open in there.
        var isMoved = false
        DispatchQueue.global().async {
            let finder = NSFileCoordinator()
            finder.coordinate(writingItemAt: maths, options: .forMoving, writingItemAt: moved, options: [], error: nil) { from, to in
                try? FileManager.default.moveItem(at: from, to: to)
                finder.item(at: from, didMoveTo: to)
            }
            DispatchQueue.main.async { isMoved = true }
        }
        wait { isMoved }
        settle(0.2)
        library.refresh(elsewhere: true)
        check(library.current?.name == "Mathematics" && library.current?.tint == 6 && library.missing.isEmpty, "it is found again after moving in Finder (\(names()), \(library.current?.name ?? "none"), \(library.current?.tint ?? -1), \(library.missing.map(\.path)))")
        draw(controller.canvas, [SIMD2(100, 200), SIMD2(300, 260)])
        save(controller.document as? NSDocument)
        check(onDisk(moved.appendingPathComponent("Sketch.sketchpad"))?.clips[0].strokes.count == 2 && !isThere(sketch), "and the open file is saved in its new place")

        // Two of the same name.
        let twin = out.appendingPathComponent("Library/Mathematics")
        library.createWorkspace("Mathematics", in: controller)
        check(isThere(twin) && Set(library.workspaces.map(library.title)) == ["General", "Mathematics (Archive)", "Mathematics (Library)"], "two of the same name can be told apart (\(library.workspaces.map(library.title)))")

        // Gone, as if its disk was unplugged, and back again.
        library.select(library.workspaces.first(where: \.isLinked)!)
        library.create(.sketch, in: controller)
        settle(0.3)
        let away = out.appendingPathComponent("Unplugged")
        try? files.removeItem(at: away)
        // A copy, so that it isn't found by what it was before.
        try? files.copyItem(at: moved, to: away)
        try? files.removeItem(at: moved)
        library.refresh(elsewhere: true)
        check(library.missing.map(\.name) == ["Mathematics"] && library.current?.isLinked == false, "a folder that is gone isn't shown as empty")
        check(workspaces()?.contains("“Mathematics” can’t be found") == true, "the menu says so")
        screenshot(window, "63-folders")
        try? files.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? files.copyItem(at: away, to: moved)
        _ = workspaces("“Mathematics” can’t be found", "Look Again")
        check(library.missing.isEmpty && library.workspaces.contains { $0.isLinked }, "and it is back when the folder is")

        // Taken off the list.
        library.select(library.workspaces.first(where: \.isLinked)!)
        let count = (try? files.contentsOfDirectory(atPath: moved.path).count) ?? 0
        check(workspaces("Remove “Mathematics” from This List")?.contains { $0.hasPrefix("Delete") } == false, "a folder of your own can't be deleted from here")
        check(!library.workspaces.contains { $0.isLinked } && count > 3 && (try? files.contentsOfDirectory(atPath: moved.path).count) == count, "removing it leaves all \(count) files where they are")
        check(controller.model.toast?.text.contains("off the list") == true, "and says so")

        // A new one in another place, through the question that New Workspace asks.
        LibraryFolder.choose = { _, _, _ in place }
        _ = workspaces("New Workspace…")
        wait(2) { window.attachedSheet != nil }
        if let sheet = window.attachedSheet {
            screenshot(sheet, "64-new-workspace")
            type("Physics", in: sheet)
            func all(_ view: NSView?) -> [NSButton] { view.map { ($0 as? NSButton).map { [$0] } ?? $0.subviews.flatMap(all) } ?? [] }
            all(sheet.contentView).first { $0.title == "Other Place…" }?.performClick(nil)
        }
        wait { library.current?.name == "Physics" }
        check(library.current?.name == "Physics" && library.current?.isLinked == true && isThere(place.appendingPathComponent("Physics")), "a new workspace can go anywhere")
        library.link(library.root, in: controller)
        wait(1) { window.attachedSheet != nil }
        check(texts(in: window.attachedSheet?.contentView).joined().contains("holds your workspaces"), "the library itself can't be one")
        window.attachedSheet.map { window.endSheet($0) }

        // The settings list it.
        SettingsWindowController.shared.show()
        settle(0.4)
        if let settings = SettingsWindowController.shared.window {
            tap("Library", in: settings)
            settle(0.2)
            screenshot(settings, "65-settings-library")
            LibraryFolder.choose = { _, _, _ in moved }
            tap("Add Folder…", in: settings)
            check(library.current?.name == "Mathematics" && library.workspaces.filter(\.isLinked).count == 2, "Add Folder in the settings adds one")
            tap("Remove Physics", in: settings)
            settle(0.2)
            check(library.workspaces.filter(\.isLinked).map(\.name) == ["Mathematics"] && isThere(place.appendingPathComponent("Physics")), "and Remove takes one off the list")
            settings.close()
        }

        // A library that isn't there, or that may not be opened.
        let root = library.root
        library.use(root: other)
        check(library.trouble == nil && names() == ["Mathematics"], "another library keeps the other folders (\(names()))")
        try? files.removeItem(at: other)
        library.refresh()
        check(library.trouble == .missing && !isThere(other), "a library that is gone isn't replaced by an empty one")
        LibraryFolder.choose = { _, _, _ in root }
        var isFine = false
        said = answering(["Try Again", "Choose Another Folder…"]) { isFine = LibraryFolder.resolve(library) }
        check(isFine && said.count == 2 && said[0].contains("can’t be found") && library.root.path == root.path, "it says so, and another folder can be chosen: \(said.first ?? "")")
        try? files.setAttributes([.posixPermissions: 0], ofItemAtPath: root.path)
        var opened = false
        let settings = LibraryFolder.openSystemSettings
        LibraryFolder.openSystemSettings = { opened = true }
        said = answering(["Open System Settings"]) { isFine = LibraryFolder.resolve(library) }
        LibraryFolder.openSystemSettings = settings
        try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        check(!isFine && opened && said.first?.contains("may not open") == true, "without permission, it leads to the System Settings: \(said.first ?? "")")
        library.refresh()
        check(names().contains("General") && LibraryFolder.resolve(library), "and with it, all is there again")
    }
}
#endif
