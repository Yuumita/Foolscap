#if DEBUG
import AppKit
import FoolscapCore
import simd

/// From the pen to the screen: how old ink is when it shows, and how evenly it moves.
extension Harness {
    /// Handwriting at a realistic pace, sample by sample through the app's real event queue, timed until it
    /// is on screen. The screen can't be seen from here, so `shown` is when the system says it was.
    func measureLag(_ controller: EditorWindowController, _ window: NSWindow) async {
        func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
        NSDocumentController.shared.autosavingDelay = 3
        Preferences.shared.theme = .light
        let screen = NSScreen.screens.max { $0.backingScaleFactor < $1.backingScaleFactor }!
        let area = screen.visibleFrame
        window.setFrame(NSRect(x: area.minX, y: area.minY, width: min(1920, area.width), height: min(1139, area.height)), display: true)
        note("window \(Int(window.frame.width)) x \(Int(window.frame.height)) at \(Int(window.backingScaleFactor))x, screen \(screen.maximumFramesPerSecond) Hz")

        // Strokes of real letters, 240 samples per second.
        struct Script { var start: Double; var seconds: Double; var path: [SIMD2<Float>] }
        func along(_ points: [SIMD2<Float>], _ u: Float) -> SIMD2<Float> {
            guard points.count > 1 else { return points[0] }
            let f = min(Float(points.count) - 1.001, u * Float(points.count - 1)), i = Int(f), t = f - Float(i)
            func at(_ i: Int) -> SIMD2<Float> { points[max(0, min(points.count - 1, i))] }
            let a = at(i - 1), b = at(i), c = at(i + 1), d = at(i + 2)
            var p = b * 2 + (c - a) * t
            p += (a * 2 - b * 5 + c * 4 - d) * (t * t)
            p += (b * 3 - a - c * 3 + d) * (t * t * t)
            return p * 0.5
        }
        func strokes(_ text: String, from origin: SIMD2<Float>, width: Float, height: Float) -> [[SIMD2<Float>]] {
            var x = origin.x, y = origin.y, out: [[SIMD2<Float>]] = []
            for character in text {
                out += (Self.glyphs[character] ?? []).map { $0.map { SIMD2(x + $0.x * height, y + $0.y * height) } }
                x += height * 0.8
                if x > origin.x + width { x = origin.x; y += height * 1.6 }
            }
            return out
        }
        func length(_ path: [SIMD2<Float>]) -> Float { zip(path, path.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) } }
        func pressure(_ u: Double, _ i: Int) -> Float { Float(0.25 + 0.45 * sin(u * .pi) + 0.06 * sin(Double(i) * 1.7)) }
        let text = String(repeating: "eip+1=0Sx2dx3+", count: 400)
        func ink(_ count: Int, width: Float) -> [Stroke] {
            strokes(text, from: SIMD2(90, 80), width: width, height: 70).prefix(count).map { path in
                let n = max(12, Int(length(path) / 500 * 240))
                return Stroke(points: (0..<n).map {
                    let u = Float($0) / Float(n - 1), p = along(path, u)
                    return InkPoint(x: p.x, y: p.y, p: pressure(Double(u), $0), t: Float($0) / 240)
                }, color: InkColor(hex: 0x15171A), width: 7)
            }
        }

        let lock = NSLock()
        var frames: [CanvasView.FrameTrace] = []
        var late: [Double] = []
        var handled: (TimeInterval) -> Void = { _ in }
        var moves: [(CanvasView, TimeInterval) -> Void] = []
        // Frames of a covered window are never shown, so it stays in front. Whoever is using the computer
        // doesn't notice: it is all but transparent, and takes neither clicks nor the keyboard.
        window.ignoresMouseEvents = true
        window.alphaValue = 0.01
        window.level = .floating
        window.orderFrontRegardless()
        await pause(0.3)
        check(window.occlusionState.contains(.visible), "the window can be seen")
        func take(_ event: NSEvent) -> NSEvent? {
            guard event.data2 == 77, event.data1 < moves.count, let editor = window.windowController as? EditorWindowController else { return event }
            late.append((CACurrentMediaTime() - event.timestamp) * 1000)
            handled(event.timestamp)
            moves[event.data1](editor.canvas, event.timestamp)
            return nil
        }
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .applicationDefined, handler: take)
        defer { monitor.map(NSEvent.removeMonitor) }

        /// `atOnce` hands every sample over the moment it is made. Otherwise they go through the app's queue
        /// of events, which for made up events passes them on once per refresh of the screen.
        func measure(_ title: String, _ paths: [[SIMD2<Float>]], pace: Float = 700, lift: Double = 0.13, rest: Double = 0, atOnce: Bool = true, hover: Bool = false) async {
            let canvas = controller.canvas
            await pause(1)
            frames = []
            late = []
            moves = []
            canvas.onFrame = { trace in lock.withLock { frames.append(trace) } }
            var timeline: [(Double, String)] = []
            canvas.onTick = { at, target, draws in
                timeline.append((CACurrentMediaTime(), String(format: "tick  at %+.1f for %+.1f %@", (at - CACurrentMediaTime()) * 1000, (target - CACurrentMediaTime()) * 1000, draws ? "draws" : "-")))
            }
            var stills: [(Double, String)] = []
            InkRenderer.onStill = { from, to, width, height in
                lock.withLock { stills.append((from, String(format: "still %d x %d, gpu %.1f", width, height, (to - from) * 1000))) }
            }
            // Everything that keeps the app busy between two waits for something to do.
            var woke = 0.0, busy: [Double] = []
            let watcher = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity([.afterWaiting, .beforeWaiting]).rawValue, true, 0) { _, activity in
                let now = CACurrentMediaTime()
                if activity == .afterWaiting { woke = now } else if woke > 0, now - woke > 0.002 {
                    busy.append((now - woke) * 1000)
                    timeline.append((woke, String(format: "BUSY  %.1f ms", (now - woke) * 1000)))
                }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), watcher, .commonModes)
            PenActivity.onWork = { what in
                let now = CACurrentMediaTime()
                DispatchQueue.main.async { timeline.append((now, "* " + what)) }
            }
            handled = { timeline.append((CACurrentMediaTime(), String(format: "event %.1f old", (CACurrentMediaTime() - $0) * 1000))) }
            var plan: [Double] = [], ends: [Double] = []
            var clock = 0.05
            for (number, path) in paths.enumerated() {
                let seconds = Double(max(0.1, length(path) / pace)), n = Int(seconds * 240)
                for i in 0...n {
                    let u = Double(i) / Double(n), p = along(path, Float(u)), force = pressure(u, i)
                    plan.append(clock)
                    moves.append { canvas, time in
                        let e = PenEvent()
                        e.fakeLocation = canvas.convert(canvas.toView(p), to: nil)
                        e.fakePressure = force
                        e.fakeTime = time
                        if hover { canvas.mouseMoved(with: e) } else if i == 0 { canvas.mouseDown(with: e) } else if i == n { canvas.mouseUp(with: e) } else { canvas.mouseDragged(with: e) }
                    }
                    clock += 1 / 240
                }
                ends.append(clock)
                // Now and then the hand moves on to the next word.
                clock += rest > 0 && number % 5 == 4 ? rest : lift
            }
            let started = CACurrentMediaTime()
            // The tablet: a thread of its own that keeps time whatever the app is doing.
            let times = plan
            let pen = Thread {
                for (i, time) in times.enumerated() {
                    let left = started + time - CACurrentMediaTime()
                    if left > 0 { Thread.sleep(forTimeInterval: left) }
                    guard let e = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: CACurrentMediaTime(),
                                                     windowNumber: 0, context: nil, subtype: 0, data1: i, data2: 77) else { continue }
                    // Posted from the main thread, because only that wakes the app up at once.
                    CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
                        MainActor.assumeIsolated { if atOnce { _ = take(e) } else { NSApp.postEvent(e, atStart: false) } }
                    }
                    CFRunLoopWakeUp(CFRunLoopGetMain())
                }
            }
            pen.qualityOfService = .userInteractive
            pen.start()
            await pause(clock + 0.4)
            canvas.onFrame = nil
            canvas.onTick = nil
            InkRenderer.onStill = nil
            PenActivity.onWork = nil
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), watcher, .commonModes)
            timeline += lock.withLock { stills }
            for f in lock.withLock({ frames }) {
                timeline.append((f.began, String(format: "draw  ink %.1f old, cpu %.1f waited %.1f gpu %.1f", (f.began - f.input) * 1000, f.cpu * 1000, f.waited * 1000, f.gpu * 1000)))
                timeline.append((f.shown, String(format: "SHOWN ink %.1f old", (f.shown - f.input) * 1000)))
            }
            let lines = timeline.sorted { $0.0 < $1.0 }.map { String(format: "%9.1f  ", ($0.0 - started) * 1000) + $0.1 }
            try? lines.joined(separator: "\n").write(to: out.appendingPathComponent("timeline \(title).txt"), atomically: true, encoding: .utf8)

            let seen = lock.withLock { frames }.filter { $0.shown > 0 }.sorted { $0.shown < $1.shown }
            func spread(_ values: [Double], _ digits: Int = 1) -> String {
                guard !values.isEmpty else { return "none" }
                let v = values.sorted()
                func at(_ share: Double) -> Double { v[min(v.count - 1, Int(share * Double(v.count)))] }
                return [at(0.5), at(0.95), v.last!].map { String(format: "%.\(digits)f", $0) }.joined(separator: " / ")
            }
            // Within a stroke the ink should move on every refresh.
            let refresh = 1 / Double(screen.maximumFramesPerSecond)
            var missed = 0
            for (a, b) in zip(seen, seen.dropFirst()) where b.input - a.input < lift * 0.8 {
                missed += max(0, Int(((b.shown - a.shown) / refresh).rounded()) - 1)
            }
            note("\(title): \(paths.count) strokes, \(seen.count) frames")
            note("  pen to screen:   \(spread(seen.map { ($0.shown - $0.input) * 1000 })) ms")
            note("  events held up:  \(spread(late)) ms")
            note("  missed frames:   \(missed)")
            note("  frame on CPU:    \(spread(seen.map { ($0.cpu - $0.waited) * 1000 }, 2)) ms, waiting for the screen \(spread(seen.map { $0.waited * 1000 }, 2)) ms")
            note("  app busy:        \(busy.count) times over 2 ms, \(spread(busy)) ms; \(stills.count) stills drawn")
            note("  frame on GPU:    \(spread(seen.map { $0.gpu * 1000 }, 2)) ms")
        }
        note("typical / 19 of 20 / worst")

        func sketch(_ paper: Paper, _ count: Int) async -> EditorModel {
            LibraryModel.shared.create(.sketch, in: controller)
            await pause(0.4)
            let model = controller.model
            model.setBackdrop(.white)
            model.binding(\.paper, "").wrappedValue = paper
            let width: Float = paper == .letter ? 1050 : 1400
            model.change("Fill") { project, _ in project.updateClip(model.activeClipID) { $0.strokes = ink(count, width: width) } }
            model.tool = .pen
            await pause(0.3)
            controller.canvas.goToStart()
            return model
        }
        func here(_ count: Int, height: Float = 80) -> [[SIMD2<Float>]] {
            let area = controller.canvas.visibleArea
            let left = max(100, Float(area.minX) + 80), right = min(1180, Float(area.maxX) - 80)
            return Array(strokes(text, from: SIMD2(left, Float(area.minY) + 200), width: right - left, height: height).prefix(count))
        }

        // The first file of a run also pays for starting up.
        // The app someone writes in is in front, and macOS doesn't slow that one down.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Timing")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        if Self.mode == "erase" {
            // Along the lines of writing, a different one each time. What was erased is gone.
            func sweeps(_ lines: Range<Int>, from left: Float = 90, to right: Float = 1400) -> [[SIMD2<Float>]] {
                lines.map { line in
                    let y = 80 + 112 * Float(line) + 45
                    return (0...24).map { SIMD2(left + (right - left) * Float($0) / 24, y + ($0 % 2 == 0 ? -14 : 14)) }
                }
            }
            let model = await sketch(.strip, 300)
            model.tool = .eraser
            await measure("warming up", sweeps(0..<1), pace: 1100)
            await measure("erasing, endless page, 300 strokes", sweeps(1..<5), pace: 1100)
            await measure("the same where nothing is left", sweeps(1..<4), pace: 1100)
            await measure("moving the eraser without touching", sweeps(1..<4), pace: 1100, hover: true)
            await sketch(.strip, 3000).tool = .eraser
            await measure("erasing, endless page, 3000 strokes", sweeps(1..<5), pace: 1100)
            await sketch(.letter, 300).tool = .eraser
            await measure("erasing, Letter pages, 300 strokes", sweeps(1..<5, to: 1100), pace: 1100)
            // The other things that move under the pen.
            func loop(_ x: Float, _ y: Float, _ w: Float, _ h: Float) -> [SIMD2<Float>] {
                (0...24).map { SIMD2(x + w * cosf(Float($0) / 24 * 6.2), y + h * sinf(Float($0) / 24 * 6.2)) }
            }
            let other = await sketch(.strip, 300)
            other.tool = .select
            await measure("drawing a lasso", [loop(600, 400, 400, 200), loop(700, 500, 450, 220)], pace: 1400)
            other.selectAll()
            await measure("moving a selection", [loop(600, 400, 150, 90), loop(600, 400, 120, 90)], pace: 700)
            other.tool = .hand
            let side: [SIMD2<Float>] = (0...20).map { SIMD2(600, 500 + ($0 % 2 == 0 ? -120 : 120)) }
            await measure("moving the page by hand", [side], pace: 1500)
            LibraryModel.shared.create(.clips, in: controller)
            await pause(0.4)
            let video = controller.model
            video.change("Fill") { project, _ in project.updateClip(video.activeClipID) { $0.strokes = ink(300, width: 1700) } }
            video.tool = .eraser
            await measure("erasing in a video, 300 strokes", sweeps(1..<5, to: 1700), pace: 1100)
            return finish()
        }
        if Self.mode == "paper" {
            // The same writing without and with a PDF under it, in turn, since other apps disturb both alike.
            let book = problemSheet(pages: 40, noise: 320)
            _ = await sketch(.strip, 30)
            await measure("warming up", here(4))
            for round in 1...2 {
                for isOnPDF in [false, true] {
                    let model = await sketch(.strip, isOnPDF ? 0 : 300)
                    if isOnPDF {
                        // On an empty page the PDF starts at the top, so the same ink lies on it.
                        model.addPictures([book])
                        for _ in 0..<100 where model.project.pictures.isEmpty { await pause(0.1) }
                        model.change("Fill") { project, _ in project.updateClip(model.activeClipID) { $0.strokes = ink(300, width: 1400) } }
                        controller.canvas.goToStart()
                        for _ in 0..<100 where !controller.canvas.picturesAreReady { await pause(0.1) }
                        check(controller.canvas.picturesAreReady && model.project.pictures.count == 40, "the pages are there")
                        check(model.project.pictures[0].frame.intersects(controller.canvas.visibleArea), "and in view")
                    }
                    let place = (isOnPDF ? "on a PDF" : "on plain paper") + ", round \(round)"
                    model.tool = .pen
                    await measure("writing " + place, here(16))
                    let top = Float(controller.canvas.visibleArea.minY) + 200
                    model.tool = .eraser
                    await measure("erasing " + place, (0..<3).map { line in
                        (0...24).map { SIMD2(90 + 1200 * Float($0) / 24, top + 128 * Float(line) + ($0 % 2 == 0 ? 20 : 60)) }
                    }, pace: 1100)
                }
            }
            return finish()
        }
        if Self.mode == "steadywriting" {
            // Long enough for the app to save, and to bring its small pictures up to date, in between.
            NSDocumentController.shared.autosavingDelay = 3
            Preferences.shared.straightens = true
            _ = await sketch(.strip, 30)
            await measure("warming up", here(4))
            for paper in [Paper.strip, .letter] {
                _ = await sketch(paper, 3000)
                await measure("steady writing, \(paper.rawValue), 3000 strokes", here(60, height: 60), rest: 0.65)
            }
            return finish()
        }
        _ = await sketch(.letter, 30)
        await measure("warming up", here(4))
        var model = await sketch(.letter, 300)
        await measure("Letter pages, 300 strokes", here(16))
        await measure("the same with samples once per refresh", here(16), atOnce: false)
        Preferences.shared.mapPlace = .hidden
        await measure("the same without page pictures", here(16))
        model.showsInspector = false
        await measure("the same without the settings panel either", here(16))
        model.showsInspector = true
        Preferences.shared.mapPlace = .library
        model = await sketch(.strip, 3000)
        await measure("endless page with map, 3000 strokes", here(16))
        var scribble: [SIMD2<Float>] = []
        for i in 0..<130 { scribble.append(SIMD2(200 + Float(i) * 7, i % 2 == 0 ? 300 : 460)) }
        await measure("one long scribble", [scribble], pace: 2600)
        LibraryModel.shared.create(.clips, in: controller)
        await pause(0.4)
        model = controller.model
        model.change("Fill") { project, _ in project.updateClip(model.activeClipID) { $0.strokes = ink(300, width: 1700) } }
        await measure("video, 300 strokes in the clip", here(16))
        finish()
    }
}
#endif
