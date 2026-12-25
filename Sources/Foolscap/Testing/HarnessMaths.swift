#if DEBUG
import AppKit
import FoolscapCore
import simd

/// Shapes, graphs, symbols and shortcuts, used the way a person does: with clicks, keys and the pen.
extension Harness {
    func checkMaths(_ video: ProjectDocument, _ controller: EditorWindowController, _ window: NSWindow) {
        readTheWindow()
        let preferences = Preferences.shared
        var model: EditorModel { controller.model }
        var canvas: CanvasView { controller.canvas }
        var strokes: [Stroke] { model.activeClip.strokes }
        func clicking(_ label: String, _ what: String, _ done: () -> Bool) {
            guard tap(label, in: window) else { return }
            wait(1.5, until: done)
            check(done(), "“\(label)” \(what)")
        }
        /// Clicks into a field and types over what is there.
        func fill(_ label: String, _ text: String) {
            guard let field = find(label, in: window) else { return check(false, "there is a field “\(label)”") }
            // A field waits for the button to come up before it gives back control.
            if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: field.center, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0) { NSApp.postEvent(up, atStart: false) }
            mouse(.leftMouseDown, at: field.center, in: window)
            waitForField(in: window)
            guard let editor = window.firstResponder as? NSText else { return check(false, "“\(label)” takes text") }
            editor.selectAll(nil)
            type(text, in: window)
            pressReturn(in: window)
            settle(0.1)
        }
        func clear() {
            model.erase(Set(strokes.map(\.id)))
            settle(0.05)
        }

        // Picking shapes.
        clicking("Shapes and graphs", "takes the tool") { model.tool == .shape }
        tap("Shapes and graphs", in: window)
        wait(2) { NSApp.windows.contains { $0.isVisible && $0.className.contains("Popover") } }
        if let popover = NSApp.windows.first(where: { $0.isVisible && $0.className.contains("Popover") }) {
            settle(0.3)
            tap("Brace", in: popover)
            check(model.shape == .brace && model.tool == .shape, "a second click offers all shapes, and one can be picked there")
            wait(2) { !popover.isVisible }
            check(!popover.isVisible, "which puts them away again")
        } else { check(false, "a second click offers all shapes") }

        // Every shape, from the settings panel, drawn with the pen.
        var missing: [String] = []
        for (i, kind) in ShapeKind.allCases.enumerated() {
            guard tap(kind.title + preferences.keyHint(kind.command), in: window) else { continue }
            if model.shape != kind || model.tool != .shape { missing.append(kind.title) }
            let before = strokes.count, corner = SIMD2<Float>(110 + Float(i % 5) * 360, 70 + Float(i / 5) * 252)
            let to: SIMD2<Float> = switch kind {
            case .brace: corner + SIMD2(0, 180)
            case .numberLine: corner + SIMD2(250, 0)
            case .axes3D: corner + SIMD2(150, 0)
            case .angle: corner + SIMD2(150, -10)
            case .curvedArrow: corner + SIMD2(220, 60)
            default: corner + SIMD2(230, 190)
            }
            let from = kind == .angle ? corner + SIMD2(0, 180) : kind == .axes3D ? corner + SIMD2(90, 120) : kind == .numberLine ? corner + SIMD2(0, 90) : kind == .curvedArrow ? corner + SIMD2(0, 160) : corner
            draw(canvas, [from, kind == .axes3D ? from + SIMD2(150, 0) : kind == .numberLine ? from + SIMD2(250, 0) : to])
            if strokes.count == before { missing.append("\(kind.title) draws nothing") }
        }
        check(missing.isEmpty, "all \(ShapeKind.allCases.count) shapes can be picked and drawn \(missing)")
        screenshot(window, "50-shapes")
        clear()
        clicking("Polygon", "is picked") { model.shape == .polygon }
        clicking("Fewer sides", "leaves five") { model.shapeOptions.sides == 5 }
        clicking("Grid", "is picked") { model.shape == .grid }
        clicking("More rows", "adds one") { model.shapeOptions.rows == 4 }
        draw(canvas, [SIMD2(300, 300), SIMD2(700, 700)])
        check(strokes.count == 1 + 2 + 3, "and the grid has it (\(strokes.count))")
        clear()

        // Snapping.
        clicking("Rectangle", "is picked") { model.shape == .rectangle }
        clicking("Snap to the guides", "is turned on") { model.snapsToGuides }
        draw(canvas, [SIMD2(305, 295), SIMD2(711, 668)])
        func corners() -> (CGFloat, CGFloat, CGFloat, CGFloat) {
            let xs = strokes.flatMap(\.points).map { CGFloat($0.x) }, ys = strokes.flatMap(\.points).map { CGFloat($0.y) }
            return (xs.min() ?? 0, ys.min() ?? 0, xs.max() ?? 0, ys.max() ?? 0)
        }
        check(corners() == (300, 300, 720, 660), "a box snaps to the dots \(corners())")
        clear()
        draw(canvas, [SIMD2(305, 295), SIMD2(711, 668)], flags: .command)
        check(abs(corners().0 - 305) < 1 && abs(corners().3 - 668) < 1, "but not with ⌘ held \(corners())")
        press(window, "u", 32)
        check(!model.snapsToGuides, "U turns it off")
        clear()

        // Graphs.
        press(window, "y", 16)
        settle(0.2)
        check(model.tool == .shape && model.shape == .graph, "Y is for graphs")
        fill("Formula 1", "x^2 - 2")
        check(model.graph.formulas == ["x^2 - 2"] && window.firstResponder === canvas, "a formula can be typed, and Return goes back to the canvas (\(model.graph.formulas))")
        clicking("Draw it here", "draws it") { strokes.count > 10 }
        let box = strokes.reduce(CGRect.null) { $0.union($1.bounds) }
        check(CGRect(x: 0, y: 0, width: 1920, height: 1080).contains(box), "inside the frame")
        clear()
        clicking("Formula", "adds another formula") { model.graph.formulas.count == 2 }
        fill("Formula 2", "sinn x")
        screenshot(window, "50-mistake")
        check(find("I don’t know “sinn”", in: window) != nil && !model.canDrawGraph, "a mistake is explained")
        draw(canvas, [SIMD2(300, 200), SIMD2(1500, 900)])
        check(strokes.isEmpty && model.toast != nil, "and nothing half right is drawn")
        fill("Formula 2", "2 sin 2x")
        fill("x from", "-2pi")
        fill("x to", "2π")
        check(model.graph.x.map { abs($0.upperBound - 2 * .pi) < 1e-9 && abs($0.lowerBound + 2 * .pi) < 1e-9 } == true, "ranges take π")
        clicking("Fit y to the curves", "fits the height") { model.graph.y.map { $0.upperBound > 37 && $0.upperBound < 60 } ?? false }
        fill("y from", "-4")
        fill("y to", "4")
        clicking("Axes there from the start", "fixes the axes") { model.graph.fixesAxes }
        draw(canvas, [SIMD2(300, 200), SIMD2(1500, 900)])
        let curves = strokes.filter { !$0.isFixed }
        check(curves.count == 2 && curves[0].color != curves[1].color && strokes.count > 12, "two curves in two colours draw themselves, the rest is there (\(curves.count) of \(strokes.count))")
        check(model.activeTiming.duration > 1, "and it takes its time (\(seconds(model.activeTiming.duration)) s)")
        screenshot(window, "51-graph")
        clear()
        if let examples = find("Examples", in: window) {
            choose(["Elliptic curve"], at: examples.center, in: window, right: false)
            check(model.graph.formulas == ["y^2 = x^3 - x + 1"], "there are examples to start from")
        } else { check(false, "there is a menu of examples") }
        clicking("Grid", "is a shape too") { model.shape == .grid }
        clicking("Graph of a formula", "comes back with everything set") { model.shape == .graph && model.graph.formulas == ["y^2 = x^3 - x + 1"] }
        clicking("Draw it here", "draws an equation") { strokes.contains { !$0.isFixed && $0.points.count > 100 } }

        // Symbols.
        let graphSize = strokes.count
        model.selectAll()
        settle(0.2)
        clicking("Keep the selection", "keeps a symbol") { model.symbols.count == 1 }
        clear()
        clicking("Symbol 1", "puts it on the canvas") { strokes.count == graphSize && model.selection.count == graphSize }
        model.tool = .pen
        write(canvas, "e", at: SIMD2(330, 260), height: 190)
        model.select([strokes.last!.id])
        settle(0.2)
        clicking("Keep", "in the bar keeps another one") { model.symbols.count == 2 }
        model.clearSelection()
        settle(0.2)
        check(find("Keep the selection", in: window)?.isEnabled == false, "without a selection there is nothing to keep")
        if let second = find("Symbol 2", in: window) {
            let id = model.symbols[1].id
            choose(["Move to the Front"], at: second.center, in: window, right: true)
            check(model.symbols.first?.id == id, "a right click moves a symbol to the front")
        }
        screenshot(window, "52-symbols")
        let folder = out.appendingPathComponent("Symbols"), again = SymbolStore(folder: folder)
        check(again.all(.clips).map(\.id) == model.symbols.map(\.id) && again.all(.sketch).isEmpty, "symbols are there again after a restart")
        let file = folder.appendingPathComponent("Video symbols.json"), good = try? Data(contentsOf: file)
        try? Data("nonsense".utf8).write(to: file)
        let damaged = SymbolStore(folder: folder)
        let aside = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.filter { $0.hasSuffix(".damaged") } ?? []
        check(damaged.all(.clips).isEmpty && aside.count == 1, "a damaged collection is put aside, not written over")
        try? good?.write(to: file)
        if let first = find("Symbol 1", in: window) {
            choose(["Remove This Symbol"], at: first.center, in: window, right: true)
            check(model.symbols.count == 1, "and a right click removes one")
        }

        // The tool bar and the panel can be arranged.
        press(window, "l", 37)
        settle(0.2)
        if let angle = find("Angle", in: window) {
            choose(["Keep in the Tool Bar"], at: angle.center, in: window, right: true)
            check(preferences.pinnedShapes == [.angle], "a right click keeps a shape in the tool bar")
            settle(0.3)
            let buttons = elements(in: window).filter { $0.label == "Angle" }
            check(buttons.count == 2, "where it has a button of its own (\(buttons.count))")
            if let pinned = buttons.min(by: { $0.frame.minX < $1.frame.minX }) {
                click(at: pinned.center, in: window)
                check(model.shape == .angle, "that picks it")
                choose(["Remove from the Tool Bar"], at: pinned.center, in: window, right: true)
                check(preferences.pinnedShapes.isEmpty, "and that a right click takes away again")
            }
        }
        clicking("Shapes, open", "folds up") { preferences.folded == ["Shapes"] }
        settle(0.2)
        check(find("Snap to the guides", in: window) == nil, "and hides what is in it")
        clicking("Shapes, folded", "opens again") { preferences.folded.isEmpty }

        // Shortcuts.
        press(window, "π", 35)
        check(model.tool == .pen, "single keys also work with a Greek keyboard")
        SettingsWindowController.shared.show()
        settle(0.4)
        if let settings = SettingsWindowController.shared.window {
            tap("Shortcuts", in: settings)
            settle(0.2)
            tap("Shortcut for Eraser", in: settings)
            press(settings, "w", 13)
            check(preferences.key(for: .eraser) == "w", "a shortcut can be changed (\(preferences.keys))")
            tap("Shortcut for Highlighter", in: settings)
            press(settings, "p", 35)
            check(preferences.key(for: .highlighter) == "p" && preferences.key(for: .pen).isEmpty, "one that is taken moves over")
            tap("Shortcut for Select", in: settings)
            press(settings, "3", 20)
            check(preferences.key(for: .select) == "s", "the numbers stay with the colours")
            press(settings, "\u{1b}", 53)
            screenshot(settings, "53-shortcuts")
            settings.makeKeyAndOrderFront(nil)
            press(window, "w", 13)
            check(model.tool == .eraser, "the new key works in the window")
            press(window, "p", 35)
            check(model.tool == .highlighter, "and so does the other one")
            press(window, "e", 14)
            check(model.tool == .highlighter, "the old one does nothing")
            tap("Back to the standard keys", in: settings)
            check(preferences.keys.isEmpty && preferences.key(for: .pen) == "p", "and all of it can be taken back")
            settings.close()
        }
        press(window, "?", 44)
        settle(0.2)
        check(model.showsShortcuts, "? lists them")
        screenshot(window, "54-shortcut-sheet")
        press(window, "\u{1b}", 53)
        checkMenuBar("in a video", in: window)
        pick("Number Line", from: "Shape", in: window)
        check(model.shape == .numberLine, "the menu Shape picks one")
        pick("Snap to Guides", from: "Shape", in: window)
        check(model.snapsToGuides, "and turns snapping on")

        // It all is in the file.
        let saved = strokes, url = model.fileURL
        var done = false
        video.autosave(withImplicitCancellability: false) { _ in done = true }
        wait { done }
        check(onDisk(url)?.clips.first?.strokes.map(\.id) == saved.map(\.id), "everything is saved")

        // In a sketch.
        LibraryModel.shared.create(.sketch, in: controller)
        wait { model.isSketch && canvas.bounds.width > 200 }
        settle(0.3)
        check(model.symbols.isEmpty && find("Symbol 1", in: window) == nil, "a sketch has symbols of its own")
        press(window, "y", 16)
        settle(0.2)
        check(find("Axes there from the start", in: window) == nil, "and nothing about clips in its graphs")
        if let examples = find("Examples", in: window) { choose(["Cardioid  r = 1 - sin θ"], at: examples.center, in: window, right: false) }
        clicking("Draw it here", "draws in a sketch") { strokes.count > 5 && strokes.allSatisfy { !$0.isTimed && !$0.isFixed } }
        screenshot(window, "55-sketch-graph")
        preferences.theme = .rose
        settle(0.2)
        screenshot(window, "56-rose")
        preferences.theme = .forest
        model.isFocused = true
        screenshot(window, "57-forest-focus")
        model.isFocused = false
        preferences.theme = .slate
    }
}
#endif
