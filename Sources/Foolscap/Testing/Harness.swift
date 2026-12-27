#if DEBUG
import AppKit
import FoolscapCore
import simd

/// Drives the real window with synthetic pen input and checks what happens. Debug builds only:
///   FOOLSCAP_HARNESS=/some/folder Foolscap.app/Contents/MacOS/Foolscap
/// Writes screenshots, exported clips and report.txt to that folder, then quits.
@MainActor
final class Harness {
    nonisolated static let folder = ProcessInfo.processInfo.environment["FOOLSCAP_HARNESS"].map { URL(fileURLWithPath: $0) }

    let out: URL
    var report: [String] = []
    var failures = 0
    var lastCheck = Date()
    var clock: TimeInterval = 1000

    init(out: URL) { self.out = out }

    /// Which part to check, so that they can run side by side:
    /// "clips" writing, timeline and export. "fixed" fixed ink in clips. "sketch" sketches, PDF and looks. "files" the library.
    /// "moving" files that change places in the library. "folders" workspaces in other folders and the first start. "straighten" lines and shapes drawn by hand.
    /// "pictures" pictures and PDFs in sketches. "menus" and "buttons" click what a person clicks, see HarnessButtons.
    /// "speed" timings, best run alone. "draft" leaves an unsaved draft behind, as the first version did, and
    /// "upgrade" then checks that it is found and put into the library.
    static let mode = ProcessInfo.processInfo.environment["FOOLSCAP_HARNESS_MODE"] ?? "clips"

    static var awake: NSObjectProtocol?

    /// Runs before anything touches the library: starts from an empty one.
    static func prepare() {
        // macOS slows down apps whose windows are covered, and the checks with them.
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Checking")
        guard let folder, !["reopen", "victim"].contains(mode) else { return }
        EditorModel.pasteboard = NSPasteboard(name: .init("local.foolscap.test.\(folder.lastPathComponent)"))
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("Library"))
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("Symbols"))
        for key in ["workspace", "lastOpened", "places", "palette", "colorSets", "colorSet", "mapPlace", "flipsPages", "showsFocusBar", "pens", "theme", "accent", "toolsOnRight", "pointer", "showsLibrary", "libraryWidth",
                    "shape", "shapeOptions", "graph", "snaps", "keys", "pinnedShapes", "folded", "template.clips", "template.sketch", "libraryOrder", "linkedFolders", "libraryRoot"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        // The checks count their strokes and undo steps. The one for this turns it on.
        UserDefaults.standard.set(false, forKey: "straightens")
    }

    /// An event with exactly the fields the canvas reads, as a tablet driver would fill them in.
    final class PenEvent: NSEvent {
        var fakeLocation = NSPoint.zero
        var fakePressure: Float = 0
        var fakeTime: TimeInterval = 0
        var fakeFlags: NSEvent.ModifierFlags = []
        override var locationInWindow: NSPoint { fakeLocation }
        override var pressure: Float { fakePressure }
        override var timestamp: TimeInterval { fakeTime }
        override var modifierFlags: NSEvent.ModifierFlags { fakeFlags }
        override var subtype: NSEvent.EventSubtype { .tabletPoint }
    }

    func check(_ ok: Bool, _ what: String) {
        let took = Date().timeIntervalSince(lastCheck)
        lastCheck = Date()
        if took > 3 { note(String(format: "took %.1f s:", took)) }
        report.append((ok ? "ok    " : "FAIL  ") + what)
        if !ok { failures += 1 }
        // As far as it got, in case something hangs.
        try? report.joined(separator: "\n").write(to: out.appendingPathComponent("progress.txt"), atomically: true, encoding: .utf8)
    }

    /// A timer on the main thread, also while a menu or a dialog is open.
    @discardableResult
    func after(_ delay: Double, repeats: Bool = false, _ body: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: delay, repeats: repeats) { _ in MainActor.assumeIsolated(body) }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    func note(_ text: String) { report.append("      " + text) }

    func settle(_ seconds: Double = 0.15) {
        // The app closes undo groups when it is done with an event. In here the event never ends, so
        // single undo steps are checked in the "quit" part, which goes through the real event loop.
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func event(_ canvas: CanvasView, _ p: SIMD2<Float>, _ pressure: Float, _ flags: NSEvent.ModifierFlags = []) -> PenEvent {
        let e = PenEvent()
        e.fakeLocation = canvas.convert(canvas.toView(p), to: nil)
        e.fakePressure = pressure
        e.fakeTime = clock
        e.fakeFlags = flags
        return e
    }

    /// Runs the pen through a smooth path at 200 samples per second.
    func draw(_ canvas: CanvasView, _ points: [SIMD2<Float>], speed: Float = 900, right: Bool = false,
                      flags: NSEvent.ModifierFlags = []) {
        var path: [SIMD2<Float>] = []
        func at(_ i: Int) -> SIMD2<Float> { points[max(0, min(points.count - 1, i))] }
        if points.count == 1 { path = points }
        for i in 0..<max(0, points.count - 1) {
            let (a, b, c, d) = (at(i - 1), at(i), at(i + 1), at(i + 2))
            let n = max(3, Int(simd_distance(b, c) / speed * 200))
            for k in 0..<n {
                let t = Float(k) / Float(n)
                // Catmull-Rom weights
                let wa: Float = -t + 2 * t * t - t * t * t
                let wb: Float = 2 - 5 * t * t + 3 * t * t * t
                let wc: Float = t + 4 * t * t - 3 * t * t * t
                let wd: Float = t * t * t - t * t
                var p: SIMD2<Float> = a * wa
                p += b * wb
                p += c * wc
                p += d * wd
                path.append(p * 0.5)
            }
        }
        if let last = points.last { path.append(last) }
        for (i, p) in path.enumerated() {
            let u = Float(i) / Float(max(1, path.count - 1))
            let e = event(canvas, p, path.count == 1 ? 0.6 : 0.25 + 0.45 * sinf(u * .pi), flags)
            if i == 0 { right ? canvas.rightMouseDown(with: e) : canvas.mouseDown(with: e) }
            else { right ? canvas.rightMouseDragged(with: e) : canvas.mouseDragged(with: e) }
            clock += 0.005
        }
        let e = event(canvas, path.last!, 0, flags)
        right ? canvas.rightMouseUp(with: e) : canvas.mouseUp(with: e)
        clock += 2  // the writer always stops to think between strokes
    }

    static let glyphs: [Character: [[SIMD2<Float>]]] = [
        "e": [[[0.05, 0.72], [0.5, 0.68], [0.46, 0.5], [0.27, 0.46], [0.06, 0.7], [0.2, 0.97], [0.55, 0.88]]],
        "i": [[[0.15, 0.5], [0.15, 0.85], [0.27, 0.97]], [[0.15, 0.28]]],
        "p": [[[0.0, 0.52], [0.15, 0.45], [0.72, 0.46]], [[0.22, 0.47], [0.2, 0.8], [0.08, 0.98]], [[0.52, 0.47], [0.5, 0.85], [0.64, 0.97]]],
        "+": [[[0.05, 0.65], [0.6, 0.64]], [[0.32, 0.38], [0.32, 0.93]]],
        "1": [[[0.12, 0.25], [0.32, 0.05], [0.32, 1.0]]],
        "=": [[[0.05, 0.54], [0.6, 0.52]], [[0.05, 0.78], [0.6, 0.76]]],
        "0": [[[0.32, 0.03], [0.08, 0.3], [0.08, 0.75], [0.32, 0.98], [0.55, 0.72], [0.55, 0.28], [0.32, 0.03]]],
        "S": [[[0.66, 0.02], [0.52, -0.12], [0.4, 0.08], [0.34, 0.5], [0.28, 0.95], [0.16, 1.12], [0.02, 1.0]]],
        "x": [[[0.05, 0.48], [0.25, 0.7], [0.5, 0.97]], [[0.5, 0.47], [0.28, 0.72], [0.03, 1.0]]],
        "2": [[[0.08, 0.22], [0.3, 0.03], [0.5, 0.24], [0.3, 0.62], [0.06, 0.96], [0.32, 0.93], [0.6, 0.95]]],
        "d": [[[0.5, 0.55], [0.27, 0.46], [0.06, 0.72], [0.25, 0.98], [0.48, 0.8], [0.52, 0.0], [0.53, 0.6], [0.6, 0.97]]],
        "3": [[[0.08, 0.15], [0.32, 0.03], [0.48, 0.22], [0.25, 0.46], [0.52, 0.7], [0.32, 0.98], [0.05, 0.86]]],
    ]

    @discardableResult
    func write(_ canvas: CanvasView, _ text: String, at origin: SIMD2<Float>, height: Float) -> Float {
        var x = origin.x
        for character in text {
            for stroke in Self.glyphs[character] ?? [] {
                draw(canvas, stroke.map { SIMD2(x + $0.x * height, origin.y + $0.y * height) })
            }
            x += height * (character == "i" || character == "1" ? 0.5 : 0.78)
        }
        return x
    }

    func screenshot(_ window: NSWindow, _ name: String) {
        settle(0.45)
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        // 8 = just this window, 1 = without its shadow.
        guard let image = capture(.null, 8, UInt32(window.windowNumber), 1)?.takeRetainedValue(),
            let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else {
            note("no screenshot for \(name)")
            return
        }
        try? png.write(to: out.appendingPathComponent(name + ".png"))
    }

    /// Lets things that finish later finish, up to a limit.
    func wait(_ limit: Double = 5, until done: () -> Bool) {
        let end = Date().addingTimeInterval(limit)
        while !done(), Date() < end { settle(0.02) }
    }

    var front: EditorWindowController? {
        NSApp.windows.lazy.compactMap { $0.windowController as? EditorWindowController }.first
    }

    func run() {
        if Self.mode == "quit" { return writeAndQuit() }
        if Self.mode == "reopen" { return checkReopened() }
        if Self.mode == "draft" { return leaveDraft() }
        if Self.mode == "upgrade" { return checkUpgrade() }
        if Self.mode == "victim" { return MainActor.assumeIsolated { writeUntilKilled() } }
        // Anything reopened here is a leftover from an earlier run of this debug app.
        NSDocumentController.shared.documents.forEach(discard)
        guard let document = (try? NSDocumentController.shared.openUntitledDocumentAndDisplay(true)) as? ProjectDocument,
            let controller = document.windowControllers.first as? EditorWindowController, let window = controller.window
        else {
            check(false, "a project window opens")
            return finish()
        }
        let model = document.model, canvas = controller.canvas
        window.setContentSize(NSSize(width: 1360, height: 820))
        // Known starting point, whatever the last user of these preferences chose.
        model.tool = .pen
        model.color = EditorModel.palette[0].color
        model.pen = PenStyle()
        model.showsInspector = true
        model.dimsOtherClips = true
        settle(0.5)

        if ["lag", "erase", "paper", "steadywriting"].contains(Self.mode) {
            Task { @MainActor in await self.measureLag(controller, window) }
            return
        }
        if Self.mode == "speed" {
            write(canvas, "eip+1=0", at: SIMD2(330, 260), height: 150)
            measureSpeed(document, controller, window)
            screenshot(window, "7-crowded")
            return finish()
        }
        if Self.mode == "sketch" {
            write(canvas, "e+1=0", at: SIMD2(330, 260), height: 190)
            checkLibraryAndSketches(document, controller, window)
            checkSpots(controller)
            return finish()
        }
        if Self.mode == "fixed" {
            checkFixedInk(document, controller, window)
            return finish()
        }
        if Self.mode == "buttons" {
            checkButtons(document, controller, window)
            return finish()
        }
        if Self.mode == "maths" {
            checkMaths(document, controller, window)
            return finish()
        }
        if Self.mode == "saving" {
            Task { @MainActor in
                await self.checkFailingSaves(document, controller, window)
                self.finish()
            }
            return
        }
        if ["memory", "session"].contains(Self.mode) {
            Task { @MainActor in
                await self.checkMemory(document, controller, window, session: Self.mode == "session")
                self.finish()
            }
            return
        }
        if Self.mode == "steady" { return MainActor.assumeIsolated { writeWithoutPause(controller) } }
        if Self.mode == "stuck" {
            Task { @MainActor in await self.quitWithoutSpace(controller) }
            return
        }
        if Self.mode == "surprises" {
            Task { @MainActor in
                await self.checkSurprises(document, controller, window)
                self.finish()
            }
            return
        }
        if Self.mode == "menus" {
            checkFileMenus(document, controller, window)
            return finish()
        }
        if Self.mode == "straighten" { return checkStraightening(controller, window) }
        if Self.mode == "folders" {
            LibraryModel.shared.adopt(document)
            wait { document.fileURL != nil }
            checkFolders(document, controller, window)
            return finish()
        }
        if Self.mode == "moving" {
            checkMoving(document, controller, window)
            return finish()
        }
        if Self.mode == "files" {
            write(canvas, "e+1=0", at: SIMD2(330, 260), height: 190)
            checkFiles(document, controller, window)
            return finish()
        }

        if Self.mode == "pictures" {
            checkPictures(document, controller, window)
            return finish()
        }

        if Self.mode == "pages" {
            checkPagesAndColours(document, controller, window)
            return finish()
        }

        check(window.firstResponder === canvas, "a new window listens for shortcuts straight away")
        checkMouseRouting(document, controller, window)

        // Writing, with a two second pause after every stroke.
        var x = write(canvas, "e", at: SIMD2(330, 260), height: 190)
        x = write(canvas, "ip", at: SIMD2(x - 20, 200), height: 105)
        write(canvas, "+1=0", at: SIMD2(x + 40, 260), height: 190)
        let first = model.activeClip
        check(first.strokes.count == 12, "every pen stroke is recorded (\(first.strokes.count) of 12)")
        check(first.strokes.filter { $0.points.count > 5 }.allSatisfy { $0.points.contains { $0.p > 0.65 } && $0.points.contains { $0.p < 0.35 } }, "pressure is recorded")
        let performed = first.strokes.count * 2
        check(model.activeTiming.duration < 8, "pauses are gone: \(performed) s of thinking became a \(seconds(model.activeTiming.duration)) s clip")
        screenshot(window, "1-writing")

        // A second clip.
        model.newClip()
        model.pick(EditorModel.palette[6].color)
        write(canvas, "Sx", at: SIMD2(560, 640), height: 170)
        write(canvas, "3", at: SIMD2(830, 610), height: 85)
        write(canvas, "dx", at: SIMD2(920, 640), height: 170)
        let clip = model.activeClipID
        check(model.project.clips.count == 2 && model.activeClip.strokes.count == 7, "the second clip has its own strokes")

        // Rub out the exponent with the side button, then rewrite it.
        let exponent = model.activeClip.strokes[3]
        let before = model.activeClip.strokes.map(\.id)
        draw(canvas, [SIMD2(Float(exponent.bounds.minX) - 20, Float(exponent.bounds.midY)), SIMD2(Float(exponent.bounds.maxX) + 5, Float(exponent.bounds.midY))], right: true)
        check(model.activeClip.strokes.map(\.id) == before.filter { $0 != exponent.id }, "the side button erases just the stroke it touches")
        screenshot(window, "2-erased")
        write(canvas, "2", at: SIMD2(830, 610), height: 85)
        check(model.activeClip.strokes.count == 7 && model.activeClip.strokes[3].id != exponent.id
            && model.activeClip.strokes[4].id == before[4], "the rewritten exponent draws in the old one's place, not last")

        // Undo and redo all the way through.
        let final = model.project
        var steps = 0
        while document.undoManager?.canUndo == true, steps < 200 { document.undoManager?.undo(); settle(0.001); steps += 1 }
        check(model.project.clips.flatMap(\.strokes).isEmpty, "undo goes back to an empty canvas")
        while document.undoManager?.canRedo == true, steps < 400 { document.undoManager?.redo(); settle(0.001); steps += 1 }
        check(model.project == final, "redo brings everything back")
        model.activate(clip)

        // Lasso, move, reorder.
        model.tool = .select
        let box = model.activeClip.strokes.suffix(2).reduce(CGRect.null) { $0.union($1.bounds) }.insetBy(dx: -14, dy: -14)
        draw(canvas, [SIMD2(Float(box.minX), Float(box.minY)), SIMD2(Float(box.maxX), Float(box.minY)),
                      SIMD2(Float(box.maxX), Float(box.maxY)), SIMD2(Float(box.minX), Float(box.maxY))], speed: 2500)
        check(model.selection == Set(model.activeClip.strokes.suffix(2).map(\.id)), "the lasso picks the strokes inside it")
        screenshot(window, "3-selected")
        let old = model.selectedStrokes[0].bounds
        draw(canvas, [SIMD2(Float(old.midX), Float(old.midY)), SIMD2(Float(old.midX) + 40, Float(old.midY))])
        check(abs(model.selectedStrokes[0].bounds.minX - old.minX - 40) < 1.5, "dragging moves the selection")
        model.clearSelection()
        model.tool = .pen

        // Writing in the middle of the clip.
        model.seek(model.activeTiming.entries[2].end + 0.001)
        screenshot(window, "4-scrubbed")
        let count = model.activeClip.strokes.count
        model.pick(EditorModel.palette[1].color)
        draw(canvas, [SIMD2(1250, 640), SIMD2(1320, 700)])
        draw(canvas, [SIMD2(1320, 640), SIMD2(1250, 700)])
        check(model.activeClip.strokes.count == count + 2 && model.activeClip.strokes[3].bounds.minX > 1240
            && model.activeClip.strokes[4].bounds.minX > 1240, "ink written at the playhead is inserted there, in order")
        model.seek(nil)

        // Straight line with shift.
        draw(canvas, [SIMD2(560, 900), SIMD2(800, 912), SIMD2(1200, 903)], flags: .shift)
        let line = model.activeClip.strokes.last!
        check(line.points.allSatisfy { abs($0.y - 900) < 0.01 }, "shift draws a level line")

        // A fixed length.
        model.setFixedDuration(4)
        check(abs(model.activeTiming.duration - 4) < 1e-6, "a typed length is exact")

        // Playback.
        model.togglePlay()
        settle(1)
        let time = model.transport.time ?? -1
        check(model.transport.isPlaying && time > 0.6 && time < 1.4, "playback runs in real time (\(seconds(max(0, time))) s after 1 s)")
        screenshot(window, "5-playing")
        model.seek(nil)

        // Save and reopen.
        do {
            let copy = ProjectDocument()
            try copy.read(from: document.data(ofType: "local.foolscap.video"), ofType: "local.foolscap.video")
            check(copy.model.project == model.project, "a saved project reopens unchanged")
        } catch { check(false, "saving and reopening: \(error)") }

        // Export.
        model.useFolder(out.appendingPathComponent("clips"))
        let started = Date()
        model.exportChanged()
        while model.isExporting, Date().timeIntervalSince(started) < 40 { settle(0.05) }
        check(model.clipsToExport.isEmpty && model.status.values.allSatisfy { if case .ready = $0 { true } else { false } }, "both clips export")
        note("exported \(model.project.clips.count) clips at 4K60 in \(seconds(Date().timeIntervalSince(started))) s")
        screenshot(window, "6-exported")
        model.pick(EditorModel.palette[0].color)
        draw(canvas, [SIMD2(300, 980), SIMD2(420, 1000)])
        check(model.clipsToExport.count == 1, "only the clip that changed needs exporting again")

        model.showsShortcuts = true
        screenshot(window, "8-shortcuts")
        finish()
    }

    func onDisk(_ url: URL?) -> Project? {
        url.flatMap { try? ProjectFile.read($0) }
    }

    func press(_ window: NSWindow, _ characters: String, _ code: UInt16, up: Bool = false, flags: NSEvent.ModifierFlags = []) {
        guard let e = NSEvent.keyEvent(
            with: up ? .keyUp : .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: code) else { return }
        NSApp.sendEvent(e)
        settle(0.03)
    }

    func find<V: NSView>(_ type: V.Type, in view: NSView?) -> V? {
        guard let view else { return nil }
        if let found = view as? V { return found }
        for child in view.subviews { if let found = find(type, in: child) { return found } }
        return nil
    }

    func texts(in view: NSView?) -> [String] {
        guard let view else { return [] }
        return ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap { texts(in: $0) }
    }

    /// Closes a document together with its autosaved draft.
    func discard(_ document: NSDocument) {
        let draft = document.fileURL == nil ? document.autosavedContentsFileURL : nil
        document.updateChangeCount(.changeCleared)
        document.close()
        if let draft { try? FileManager.default.removeItem(at: draft) }
    }

    func finish() {
        report.append(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        try? report.joined(separator: "\n").write(to: out.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        NSDocumentController.shared.documents.forEach(discard)
        settle(0.3)
        exit(failures == 0 ? 0 : 1)
    }
}

extension Result where Failure == Error {
    var failureOrNil: Error? { if case .failure(let error) = self { error } else { nil } }
}

extension ProjectDocument {
    /// An untitled document that is left alone, as the first version would have.
    static func untitledForTesting() -> ProjectDocument? {
        try? NSDocumentController.shared.openUntitledDocumentAndDisplay(false) as? ProjectDocument
    }
}
#endif
