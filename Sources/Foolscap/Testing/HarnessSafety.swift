#if DEBUG
import AppKit
import FoolscapCore
import simd

/// Tries to lose ink: saves that fail, files that disappear while they are open, damaged files, and
/// everything that can be done to a file in the instant after writing in it.
@MainActor
extension Harness {
    private func texts(_ view: NSView?) -> [String] {
        guard let view else { return [] }
        return ((view as? NSTextField).map { [$0.stringValue] } ?? (view as? NSButton).map { ["[\($0.title)]"] } ?? []) + view.subviews.flatMap { texts($0) }
    }

    private func ink(_ project: Project?) -> Int { project?.clips.flatMap(\.strokes).count ?? -1 }

    /// What the app has to say, as a sheet, a dialog of its own or a message at the bottom. Dismisses it.
    private func said(_ controller: EditorWindowController) -> String {
        var found: [String] = []
        for window in NSApp.windows {
            guard let sheet = window.attachedSheet else { continue }
            found.append("sheet: " + texts(sheet.contentView).filter { $0.count > 1 }.joined(separator: " | "))
            window.endSheet(sheet, returnCode: .cancel)
        }
        if let toast = controller.model.toast { found.append("message: " + toast.text) }
        found += SavingTrouble.shared.entries.map { "notice: \($0.name): \($0.reason)" }
        return found.joined(separator: "; ")
    }

    /// Dialogs without a window would stop everything here. Notes what they say and cancels them.
    private func watchDialogs(_ found: @escaping (String) -> Void) -> Timer {
        after(0.1, repeats: true) { [self] in
            guard let window = NSApp.modalWindow else { return }
            found(texts(window.contentView).filter { $0.count > 1 }.joined(separator: " | "))
            NSApp.abortModal()
            window.orderOut(nil)
        }
    }

    // On the app's own run loop, unlike the other checks. While an event lasts, macOS saves nothing by itself.
    private func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
    private func until(_ limit: Double = 5, _ done: () -> Bool) async {
        let end = Date().addingTimeInterval(limit)
        while !done(), Date() < end { await pause(0.02) }
    }

    @discardableResult
    private func shell(_ tool: String, _ arguments: String...) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try? process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    // MARK: Saves that fail

    func checkFailingSaves(_ video: ProjectDocument, _ controller: EditorWindowController, _ window: NSWindow) async {
        let library = LibraryModel.shared, files = FileManager.default
        NSDocumentController.shared.autosavingDelay = 0.4
        var dialog = ""
        let dialogs = watchDialogs { dialog = "dialog: \($0)" }
        defer { dialogs.invalidate() }
        /// Waits until the app says something, and tells how long that took.
        func hear() async -> String {
            let begun = Date()
            dialog = ""
            var words = ""
            await until(12) { words = self.said(controller); return !words.isEmpty || !dialog.isEmpty }
            return words.isEmpty && dialog.isEmpty ? "" : String(format: "after %.1f s: ", Date().timeIntervalSince(begun)) + words + dialog
        }
        // Like a full disk: writing stops after some thousand bytes, with an error.
        signal(SIGXFSZ, SIG_IGN)
        var limit = rlimit()
        getrlimit(RLIMIT_FSIZE, &limit)
        func fillDisk(_ full: Bool, lacking: Int = 0) {
            limit.rlim_cur = full ? UInt64(max(4000, (try? Data(contentsOf: controller.model.fileURL!).count) ?? 0) - lacking) : limit.rlim_max
            setrlimit(RLIMIT_FSIZE, &limit)
        }

        library.create(.sketch, in: controller)
        await until { controller.model.isSketch }
        guard let sketch = controller.document as? ProjectDocument, let url = sketch.fileURL else { return check(false, "a sketch opens") }
        write(controller.canvas, "e+1=0", at: SIMD2(200, 200), height: 150)
        let before = ink(sketch.model.project)
        await until { ink(onDisk(url)) == before }
        check(ink(onDisk(url)) == before, "a sketch saves (\((try? Data(contentsOf: url).count) ?? 0) bytes)")

        fillDisk(true)
        write(controller.canvas, "x2", at: SIMD2(200, 500), height: 150)
        let after = ink(sketch.model.project)
        await pause(0.8)
        var words = await hear()
        var kept = ink(onDisk(url)), unsaved = sketch.hasUnautosavedChanges
        fillDisk(false)
        check(kept == before, "with a full disk, the version saved before stays as it was")
        check(ink(sketch.model.project) == after && unsaved, "and nothing is lost in the app")
        check(!words.isEmpty, "and you are told (\(words))")
        await until(8) { ink(onDisk(url)) == after }
        check(ink(onDisk(url)) == after, "once there is space again, it is saved without doing anything")

        // The same, going on to another file while it can't be saved.
        fillDisk(true, lacking: 2000)
        let listed = (try? files.contentsOfDirectory(atPath: url.deletingLastPathComponent().path))?.sorted() ?? []
        library.duplicate(url, in: controller)
        await until(2) { window.attachedSheet != nil }
        words = said(controller)
        check(words.contains("can't be duplicated") && ((try? files.contentsOfDirectory(atPath: url.deletingLastPathComponent().path))?.sorted() ?? []) == listed,
              "a copy that doesn't fit on the disk leaves nothing half done (\(words))")
        fillDisk(true)
        draw(controller.canvas, [SIMD2(200, 800), SIMD2(700, 820)])
        library.open(video.fileURL!, in: controller)
        await until { controller.model === video.model }
        await pause(0.8)
        words = await hear()
        kept = ink(onDisk(url))
        fillDisk(false)
        check(kept == after && ink(sketch.model.project) == after + 1, "going to another file loses nothing either")
        check(!words.isEmpty, "and you are told (\(words))")
        await until(8) { ink(onDisk(url)) == after + 1 }
        check(ink(onDisk(url)) == after + 1, "and it is saved later, although it is out of sight")

        // A folder nothing can be written to.
        library.open(url, in: controller)
        await until { controller.model === sketch.model }
        await pause(0.3)
        let folder = url.deletingLastPathComponent()
        try? files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        draw(controller.canvas, [SIMD2(200, 900), SIMD2(700, 920)])
        await until(2) { ink(onDisk(url)) == after + 2 }
        words = ink(onDisk(url)) == after + 2 ? "" : await hear()
        screenshot(window, "45-saving-trouble")
        kept = ink(onDisk(url))
        try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        check([after + 1, after + 2].contains(kept), "a folder that can't be written to leaves the file alone (\(kept) of \(after + 2))")
        check(kept == after + 2 || !words.isEmpty, "and you are told, or it is saved anyway (\(words))")
        await until(8) { ink(onDisk(url)) == after + 2 }
        check(ink(onDisk(url)) == after + 2, "and it is saved once that is possible")

        // Closing the window at once, while saving is impossible.
        fillDisk(true)
        draw(controller.canvas, [SIMD2(200, 1000), SIMD2(700, 1020)])
        window.performClose(nil)
        words = await hear()
        let open = NSDocumentController.shared.documents.contains(sketch), visible = window.isVisible
        fillDisk(false)
        note("closing while the disk is full: \(words), document \(open ? "open" : "closed"), window \(visible ? "open" : "closed")")
        await until(8) { ink(onDisk(url)) == after + 3 }
        check(ink(onDisk(url)) == after + 3, "closing the window doesn't lose what couldn't be saved")
        if !window.isVisible { controller.showWindow(nil) }
        note("dialogs left: \(said(controller))")
        for name in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] { note("on disk: \(name)") }
    }

    // MARK: Crashes

    /// Saves without a pause until the script kills the app, then starts again and looks at what is there.
    /// "saved.txt" has the ink of every version that was reported as saved.
    func writeUntilKilled() {
        let library = LibraryModel.shared, log = out.appendingPathComponent("saved.txt"), findings = out.appendingPathComponent("findings.txt")
        func append(_ text: String, to url: URL) {
            if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data((text + "\n").utf8))
            try? handle.close()
        }
        NSDocumentController.shared.documents.forEach { $0.close() }
        library.refresh()
        let folder = library.current!.url, url = folder.appendingPathComponent("Victim.sketchpad")
        let expected = (try? String(contentsOf: log, encoding: .utf8))?.split(separator: "\n").last.flatMap { Int($0) }
        let disk = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        if let expected {
            let found = ink(onDisk(url)), strange = disk.filter { $0 != "Victim.sketchpad" }
            append("\(found >= expected ? "ok   " : "LOST ") \(found) of \(expected)\(strange.isEmpty ? "" : ", also there: \(strange), listed \(library.items.map(\.name))")", to: findings)
        } else {
            _ = library.create(.sketch, in: nil, name: "Victim")
        }
        Task { @MainActor in
            await until { library.document(at: url) != nil || expected != nil }
            if library.document(at: url) == nil { library.open(url, in: nil) }
            await until { library.document(at: url)?.windowControllers.first != nil }
            guard let document = library.document(at: url), let controller = document.windowControllers.first as? EditorWindowController else { append("LOST  it doesn't open", to: findings); exit(1) }
            let withPicture = out.lastPathComponent.hasSuffix("p")
            if withPicture, document.model.project.pictures.isEmpty { document.model.addPictures([plot("plot.png", photo: true)]) }
            while true {
                draw(controller.canvas, [SIMD2(Float.random(in: 200...600), 200), SIMD2(700, 400)])
                let count = ink(document.model.project)
                await withCheckedContinuation { next in
                    document.autosave(withImplicitCancellability: false) { error in
                        if error == nil { append("\(count)", to: log) }
                        next.resume()
                    }
                }
            }
        }
    }

    /// Writes for half a minute without ever stopping, and looks at how old the ink is that isn't on the disk yet.
    func writeWithoutPause(_ controller: EditorWindowController) {
        LibraryModel.shared.create(.sketch, in: controller)
        wait { controller.model.isSketch && controller.canvas.bounds.width > 200 }
        let begun = Date(), url = controller.model.fileURL
        var written: [Date] = [], oldest = 0.0, saves = 0, saved = 0, looked = Date()
        // Each stroke in an event of its own, as from a pen.
        func next() {
            let monitor = NSEvent.addLocalMonitorForEvents(matching: .applicationDefined) { event in
                let i = written.count, x = Float(150 + i % 30 * 28), y = Float(150 + i / 30 % 20 * 34)
                self.draw(controller.canvas, [SIMD2(x, y), SIMD2(x + 9, y + 18), SIMD2(x + 18, y + 2)])
                written.append(Date())
                return nil
            }
            NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
            after(0.08) { [self] in
                monitor.map(NSEvent.removeMonitor)
                if Date().timeIntervalSince(looked) > 0.4 {
                    looked = Date()
                    let now = ink(onDisk(url))
                    if now != saved { saves += 1 }
                    saved = max(0, now)
                    if saved < written.count { oldest = max(oldest, Date().timeIntervalSince(written[saved])) }
                }
                if Date().timeIntervalSince(begun) < 30 { return next() }
                self.check(oldest < 10 && saves >= 3, String(format: "while you write without a pause, ink is on the disk after %.1f s at most (%d strokes, saved %d times)", oldest, written.count, saves))
                self.finish()
            }
        }
        // Away from this event, which would otherwise never end.
        after(0.1) { next() }
    }

    /// Quits while the disk is full. The app may ask, but it must not just go. The script looks for "still here".
    func quitWithoutSpace(_ controller: EditorWindowController) async {
        LibraryModel.shared.create(.sketch, in: controller)
        await until { controller.model.isSketch }
        write(controller.canvas, "e+1=0", at: SIMD2(200, 200), height: 150)
        await until { ink(onDisk(controller.model.fileURL)) == ink(controller.model.project) }
        signal(SIGXFSZ, SIG_IGN)
        var limit = rlimit()
        getrlimit(RLIMIT_FSIZE, &limit)
        limit.rlim_cur = 4000
        setrlimit(RLIMIT_FSIZE, &limit)
        write(controller.canvas, "x2", at: SIMD2(200, 500), height: 150)
        await pause(0.2)
        var asked = ""
        after(3) { [self] in
            for window in NSApp.windows { if let sheet = window.attachedSheet { asked += self.texts(sheet.contentView).filter { $0.count > 1 }.joined(separator: " | ") } }
            if let window = NSApp.modalWindow { asked += " dialog: " + self.texts(window.contentView).filter { $0.count > 1 }.joined(separator: " | ") }
            limit.rlim_cur = limit.rlim_max
            setrlimit(RLIMIT_FSIZE, &limit)
            self.check(true, "quitting with a full disk doesn't just go: \(asked)")
            self.finish()
        }
        RunLoop.main.perform { NSApp.terminate(nil) }
    }

    // MARK: Files that change under our hands

    func checkSurprises(_ video: ProjectDocument, _ controller: EditorWindowController, _ window: NSWindow) async {
        let library = LibraryModel.shared, files = FileManager.default
        NSDocumentController.shared.autosavingDelay = 0.4
        let dialogs = watchDialogs { self.note("dialog: \($0)") }
        defer { dialogs.invalidate() }
        library.discardFile = { url, done in
            done(Result { try files.removeItem(at: url) }.problem)
        }
        func newSketch() async -> ProjectDocument? {
            let old = controller.model
            library.create(.sketch, in: controller)
            await until { controller.model !== old }
            write(controller.canvas, "x2", at: SIMD2(200, 200), height: 150)
            await until { (controller.document as? ProjectDocument)?.hasUnautosavedChanges == false && ink(onDisk(controller.model.fileURL)) == 3 }
            await pause(0.1)
            return controller.document as? ProjectDocument
        }
        func stroke(_ y: Float) { draw(controller.canvas, [SIMD2(200, y), SIMD2(700, y + 20)]) }
        func names() -> [String] { ((try? files.contentsOfDirectory(atPath: library.current?.url.path ?? "")) ?? []).filter { !$0.hasPrefix(".") }.sorted() }
        func item(_ name: String) -> Library.Item? { library.items.first { $0.name == name } }

        // Moved by something else than Finder, which doesn't tell anyone.
        if let sketch = await newSketch(), let url = sketch.fileURL {
            let count = ink(sketch.model.project)
            let elsewhere = url.deletingLastPathComponent().appendingPathComponent("Elsewhere.sketchpad")
            shell("/bin/mv", url.path, elsewhere.path)
            await pause(0.3)
            stroke(500)
            await pause(2)
            note("moved with mv: \(said(controller)); file \(sketch.fileURL?.lastPathComponent ?? "-"), disk \(names())")
            await until(3) { ink(onDisk(sketch.fileURL)) == count + 1 }
            check(ink(onDisk(sketch.fileURL)) == count + 1, "a file moved by something else is still saved")
        }
        // Deleted while open.
        if let sketch = await newSketch(), let url = sketch.fileURL {
            let count = ink(sketch.model.project)
            shell("/bin/rm", url.path)
            await pause(0.3)
            stroke(500)
            await pause(2)
            note("deleted with rm: \(said(controller)); file \(sketch.fileURL?.lastPathComponent ?? "-"), disk \(names())")
            await until(3) { ink(onDisk(sketch.fileURL)) == count + 1 }
            check(ink(onDisk(sketch.fileURL)) == count + 1, "a file deleted by something else comes back when you write on")
        }
        // As Finder does it, telling everyone: into another folder, as into the Trash.
        if let sketch = await newSketch(), let url = sketch.fileURL {
            let count = ink(sketch.model.project)
            let bin = out.appendingPathComponent("Bin"), target = bin.appendingPathComponent(url.lastPathComponent)
            try? files.createDirectory(at: bin, withIntermediateDirectories: true)
            try? files.removeItem(at: target)
            DispatchQueue.global().async {
                let coordinator = NSFileCoordinator()
                coordinator.coordinate(writingItemAt: url, options: .forMoving, writingItemAt: target, options: [], error: nil) { from, to in
                    try? FileManager.default.moveItem(at: from, to: to)
                    coordinator.item(at: from, didMoveTo: to)
                }
            }
            await until(3) { files.fileExists(atPath: target.path) }
            await pause(0.5)
            let open = NSDocumentController.shared.documents.contains(sketch)
            stroke(500)
            await pause(2)
            note("moved by Finder: \(said(controller)); \(open ? "open" : "closed"), file \(sketch.fileURL?.path ?? "-"), disk \(names())")
            await until(3) { ink(onDisk(sketch.fileURL)) == count + 1 }
            check(ink(onDisk(sketch.fileURL)) == count + 1, "a file that Finder moves is saved where it went")
        }

        // In the instant after writing.
        if let sketch = await newSketch(), let first = item(sketch.fileURL!.deletingPathExtension().lastPathComponent) {
            stroke(500)
            library.rename(first, to: "Quick", in: controller)
            stroke(600)
            await pause(0.01)
            stroke(700)
            await until { sketch.fileURL?.lastPathComponent == "Quick.sketchpad" && ink(onDisk(sketch.fileURL)) == ink(sketch.model.project) }
            check(ink(onDisk(sketch.fileURL)) == 6 && names().contains("Quick.sketchpad") && !names().contains(first.url.lastPathComponent), "writing while a file is renamed (\(ink(onDisk(sketch.fileURL))) of 6) \(said(controller))")
            library.refresh()
            if let quick = item("Quick") {
                stroke(800)
                library.rename(quick, to: "quick", in: controller)
                await until { names().contains("quick.sketchpad") }
                await pause(0.3)
                check(names().contains("quick.sketchpad") && ink(onDisk(sketch.fileURL)) == 7, "a name can change only its capitals (\(names()), \(said(controller)))")
            } else { check(false, "the renamed file is listed") }
            library.refresh()
            for (name, result) in [("a/b:c", "a-b-c"), (".hidden", "a-b-c"), ("   ", "a-b-c"), ("𝛑² – naïve “x” 👩‍🔬", "𝛑² – naïve “x” 👩‍🔬"), (String(repeating: "é👩‍🔬", count: 80), nil), ("Untitled", nil), ("last", "last")] as [(String, String?)] {
                guard let now = library.items.first(where: { $0.url.lastPathComponent == sketch.fileURL?.lastPathComponent }) else { check(false, "the file is listed before it is called \(name.prefix(20))"); break }
                stroke(900)
                library.rename(now, to: name, in: controller)
                await pause(0.6)
                let count = ink(sketch.model.project), words = said(controller)
                await until(3) { ink(onDisk(sketch.fileURL)) == count }
                let file = sketch.fileURL?.deletingPathExtension().lastPathComponent
                let ok = ink(onDisk(sketch.fileURL)) == count && (result.map { file == $0 } ?? (file == now.name || !words.isEmpty || file.map { name.hasPrefix($0) } == true))
                check(ok, "called “\(name.prefix(20))”, it becomes “\(file?.prefix(20) ?? "-")” \(words.prefix(90))")
                library.refresh()
            }
            stroke(1000)
            library.duplicate(sketch.fileURL!, in: controller)
            let count = ink(sketch.model.project)
            await until { controller.model !== sketch.model }
            check(ink(onDisk(controller.model.fileURL)) == count, "a copy has what was written just before")
            let copy = controller.document as? ProjectDocument, place = copy?.fileURL
            stroke(1100)
            library.create(.sketch, in: controller)
            await until { ink(onDisk(place)) == count + 1 }
            check(ink(onDisk(place)) == count + 1, "a new file right after writing")
        }
        // Closing the window in the instant after writing.
        if let sketch = await newSketch(), let url = sketch.fileURL {
            stroke(500)
            library.open(video.fileURL!, in: nil)
            await until { !video.windowControllers.isEmpty }
            window.performClose(nil)
            await until { !window.isVisible && ink(onDisk(url)) == 4 }
            check(!window.isVisible && ink(onDisk(url)) == 4, "closing the window right after writing (\(ink(onDisk(url))) of 4) \(said(controller))")
            library.open(url, in: nil)
            await until { NSDocumentController.shared.documents.contains { $0.fileURL == url && !$0.windowControllers.isEmpty } }
            let again = NSDocumentController.shared.documents.first { $0.fileURL == url } as? ProjectDocument
            check(ink(again?.model.project) == 4, "and it opens again, complete")
            again?.windowControllers.first?.close()
        }
        library.open(video.fileURL!, in: nil)
        await until { video.windowControllers.first != nil }
        guard let other = (NSDocumentController.shared.documents.lazy.compactMap { $0.windowControllers.first as? EditorWindowController }).first else { return check(false, "the video has a window") }

        // Damaged files.
        library.refresh()
        if let folder = library.current?.url {
            library.create(.sketch, in: other)
            await until { other.model.isSketch }
            other.model.addPictures([plot("plot.png")])
            await until { !other.model.project.pictures.isEmpty }
            let good = (try? ProjectFile.data(for: other.model.project)) ?? Data(), plain = (try? ProjectFile.data(for: Project(kind: .sketch))) ?? Data()
            var flipped = good
            flipped[flipped.count - 20] ^= 0xFF
            let damaged: [String: Data] = ["Empty": Data(), "Noise": Data((0..<5000).map { UInt8(truncatingIfNeeded: $0 &* 7919) }), "Half": good.prefix(good.count / 2), "Cut": good.dropLast(3),
                                           "Short": plain.dropLast(40), "Flipped": flipped, "Zeros": Data(count: 4000), "Newer": Data(String(decoding: plain, as: UTF8.self).replacingOccurrences(of: "\"version\":4", with: "\"version\":99").utf8)]
            for (name, data) in damaged { try? data.write(to: folder.appendingPathComponent(name + ".sketchpad")) }
            library.refresh()
            await pause(0.5)
            for (name, data) in damaged.sorted(by: { $0.key < $1.key }) {
                let url = folder.appendingPathComponent(name + ".sketchpad")
                library.open(url, in: other)
                await until(2) { other.window?.attachedSheet != nil }
                let words = said(other)
                check(words.contains("can't be opened") && (try? Data(contentsOf: url)) == data, "\(name): \(words)")
            }
            library.duplicate(folder.appendingPathComponent("Half.sketchpad"), in: other)
            await pause(0.2)
            note("a copy of a damaged file: \(said(other))")
            library.trash(folder.appendingPathComponent("Half.sketchpad"), in: other)
            await until { !names().contains("Half.sketchpad") }
            check(!names().contains("Half.sketchpad"), "a damaged file can be deleted")
            for name in damaged.keys { try? files.removeItem(at: folder.appendingPathComponent(name + ".sketchpad")) }

            // What a crash in the middle of saving can leave behind.
            let left = folder.appendingPathComponent("Left~.sketchpad")
            try? plain.write(to: left)
            try? files.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: left.path)
            library.refresh()
            check(item("Left~") != nil, "an old version that is all that's left of a file is listed (\(library.items.map(\.name)))")
        }
        // Going back to an earlier version.
        library.create(.sketch, in: other, name: "Draft")
        await until { other.model.fileURL?.lastPathComponent == "Draft.sketchpad" && other.canvas.bounds.width > 200 }
        await pause(0.3)
        other.model.tool = .pen
        write(other.canvas, "x2", at: SIMD2(200, 200), height: 150)
        if let url = other.model.fileURL {
            await until { ink(onDisk(url)) == 3 }
            do { _ = try NSFileVersion.addOfItem(at: url, withContentsOf: url) } catch { note("no version: \(error)") }
            write(other.canvas, "e", at: SIMD2(200, 500), height: 150)
            await until { ink(onDisk(url)) == 4 }
            let menu = NSMenu()
            EarlierVersions.shared.window = { other }
            EarlierVersions.shared.menuNeedsUpdate(menu)
            check(menu.items.first?.action != nil, "earlier versions are listed (\(menu.items.map(\.title)))")
            menu.performActionForItem(at: 0)
            await until { other.model.fileURL != url }
            check(ink(other.model.project) == 3 && ink(onDisk(url)) == 4 && other.model.fileURL?.lastPathComponent.hasPrefix("Draft (") == true, "and open as a copy (\(ink(other.model.project)) of 3, the file \(ink(onDisk(url))) of 4, \(other.model.fileURL?.lastPathComponent ?? "-") \(said(other)))")
        }
        note("disk at the end: \(names())")
    }
}
#endif
