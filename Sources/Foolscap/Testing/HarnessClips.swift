#if DEBUG
import AppKit
import FoolscapCore
import simd

/// Fixed ink, and mouse events on their way through a real window.
extension Harness {
    /// A graph whose axes are there from the start, and a curve that draws itself.
    func checkFixedInk(_ document: ProjectDocument, _ controller: EditorWindowController, _ window: NSWindow) {
        let model = document.model, canvas = controller.canvas
        func strokes() -> [Stroke] { model.activeClip.strokes }
        press(window, "x", 7)
        check(model.writesFixed && model.toast?.text.contains("fixed") == true, "X writes fixed ink, and says so")
        draw(canvas, [SIMD2(400, 900), SIMD2(1500, 900)], flags: .shift)
        draw(canvas, [SIMD2(400, 900), SIMD2(400, 200)], flags: .shift)
        check(strokes().count == 2 && strokes().allSatisfy(\.isFixed) && model.activeTiming.duration == 0, "it is there, and takes no time")
        screenshot(window, "30-axes")
        press(window, "x", 7)
        check(!model.writesFixed, "X again goes back to ink that draws itself")
        model.pick(EditorModel.palette[1].color)
        let curve: [SIMD2<Float>] = (0...30).map { SIMD2(420 + Float($0) * 34, 560 - 260 * sinf(Float($0) * 0.21)) }
        draw(canvas, curve, speed: 900)
        write(canvas, "Sx", at: SIMD2(1150, 640), height: 130)
        let animated = strokes().filter { !$0.isFixed }
        check(animated.count == strokes().count - 2 && model.activeTiming.duration > 0.8, "the rest draws itself (\(seconds(model.activeTiming.duration)) s)")

        // Fixed ink written later, with the playhead in the middle, doesn't move the playhead or take a turn.
        model.seek(model.activeTiming.duration / 2)
        let time = model.transport.time, duration = model.activeTiming.duration
        model.writesFixed = true
        model.pick(EditorModel.palette[0].color)
        draw(canvas, [SIMD2(1000, 880), SIMD2(1000, 920)], flags: .shift)
        check(model.transport.time == time && model.activeTiming.duration == duration && strokes().last?.isFixed == true, "a tick on the axis can be added at any moment")
        screenshot(window, "31-halfway")
        model.seek(nil)
        settle(0.1)
        screenshot(window, "32-writing-fixed")
        model.writesFixed = false

        // From animated to fixed and back.
        let order = strokes().map { ($0.points.count) }, target = animated[1]
        model.tool = .select
        model.select([target.id])
        press(window, "x", 7)
        check(model.selectionIsFixed && model.selection.count == 1 && model.activeTiming.duration < duration, "X fixes what is selected")
        screenshot(window, "33-selected-fixed")
        press(window, "x", 7)
        check(!model.selectionIsFixed && abs(model.activeTiming.duration - duration) < 1e-6 && strokes().map { $0.points.count } == order, "and animates it again, in its old place")
        model.selectAll(where: \.isFixed)
        check(model.selection.count == 3, "all fixed ink can be selected at once")
        model.clearSelection()
        model.tool = .pen

        // Undo, saving, and playing.
        let final = model.project
        document.undoManager?.undo()
        document.undoManager?.redo()
        check(model.project == final, "undo and redo keep it")
        if let copy = try? ProjectFile.read(ProjectFile.data(for: final)) {
            check(copy == final && copy.clips[0].strokes.map(\.isFixed) == strokes().map(\.isFixed), "so does saving")
        } else { check(false, "the project can be saved and opened") }
        model.togglePlay()
        settle(0.25)
        check(model.transport.isPlaying && model.activePerformance.before.count == 3, "it plays over its fixed ink")
        screenshot(window, "34-playing")
        model.seek(nil)

        // The exported movie starts with it.
        model.useFolder(out.appendingPathComponent("clips"))
        model.exportChanged()
        wait(20) { !model.isExporting }
        check(model.clipsToExport.isEmpty, "the clip exports")
        model.select([strokes()[0].id])
        model.fixSelection(false)
        check(model.clipsToExport.count == 1, "changing what is fixed means exporting again")
        model.fixSelection(true)
        model.clearSelection()

        // The next clip starts with ordinary ink, and a small window still has room for everything.
        model.writesFixed = true
        model.newClip()
        check(!model.writesFixed, "a new clip starts with ink that draws itself")
        model.stepClip(-1)
        window.setContentSize(NSSize(width: 900, height: 600))
        model.tool = .select
        model.select(Set(strokes().map(\.id)))
        settle(0.2)
        screenshot(window, "35-small")

        // Sketches know nothing of it.
        LibraryModel.shared.create(.sketch, in: controller)
        wait { controller.model.isSketch }
        press(window, "x", 7)
        check(!controller.model.writesFixed, "sketches have no fixed ink")
    }

    /// Ordinary mouse events sent to the window, so they find their own way to the canvas and controls.
    func checkMouseRouting(_ document: ProjectDocument, _ controller: EditorWindowController, _ window: NSWindow) {
        let model = document.model, canvas = controller.canvas
        func send(_ type: NSEvent.EventType, _ p: NSPoint) {
            guard let e = NSEvent.mouseEvent(
                with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            window.sendEvent(e)
            settle(0.004)
        }
        func drag(_ from: SIMD2<Float>, _ to: SIMD2<Float>, _ types: (NSEvent.EventType, NSEvent.EventType, NSEvent.EventType)) {
            func at(_ u: Float) -> NSPoint { canvas.convert(canvas.toView(from + (to - from) * u), to: nil) }
            send(types.0, at(0))
            for i in 1...20 { send(types.1, at(Float(i) / 20)) }
            send(types.2, at(1))
        }
        func press(_ characters: String, _ code: UInt16) {
            guard let e = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code) else { return }
            NSApp.sendEvent(e)
            settle(0.05)
        }
        let left: (NSEvent.EventType, NSEvent.EventType, NSEvent.EventType) = (.leftMouseDown, .leftMouseDragged, .leftMouseUp)
        let right: (NSEvent.EventType, NSEvent.EventType, NSEvent.EventType) = (.rightMouseDown, .rightMouseDragged, .rightMouseUp)

        drag(SIMD2(400, 300), SIMD2(900, 500), left)
        drag(SIMD2(400, 700), SIMD2(900, 800), left)
        check(model.activeClip.strokes.count == 2, "a plain mouse can write through the window")
        let widths = model.activeClip.strokes.first.map { Set($0.points.map(\.p)) } ?? []
        check(widths == [0.5], "a mouse writes at steady medium pressure")
        drag(SIMD2(650, 250), SIMD2(650, 560), right)
        check(model.activeClip.strokes.count == 1, "dragging with the right button erases through the window")

        press("e", 14)
        check(model.tool == .eraser, "single-key shortcuts reach the editor")
        press("p", 35)
        check(model.tool == .pen, "and switch back")
        press("n", 45)
        check(model.project.clips.count == 2, "N starts a new clip")
        press("\u{F72C}", 116)
        check(model.activeClip.strokes.count == 1, "Page Up goes back to the first clip")
        press(" ", 49)
        check(model.transport.isPlaying, "Space plays")
        press(" ", 49)
        check(!model.transport.isPlaying, "Space pauses")
        press("\u{1B}", 53)
        check(model.transport.time == nil, "Esc returns to the end")

        // A click in the middle of the stroke lane, which sits just under the canvas.
        let laneY = canvas.convert(NSPoint(x: 0, y: canvas.bounds.maxY), to: nil).y - 27
        let lane = NSPoint(x: window.frame.width / 2, y: laneY)
        send(.leftMouseDown, lane)
        send(.leftMouseUp, lane)
        settle(0.1)
        note("window is \(window.isKeyWindow ? "in front" : "in the background")")
        check(model.transport.time != nil, "clicking the stroke lane moves the playhead")
        model.seek(nil)

        while document.undoManager?.canUndo == true { document.undoManager?.undo(); settle(0.001) }
        document.undoManager?.removeAllActions()
        check(model.project.clips.count == 1 && model.activeClip.strokes.isEmpty, "back to an empty project")
    }
}
#endif
