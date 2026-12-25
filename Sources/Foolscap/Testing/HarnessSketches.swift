#if DEBUG
import AppKit
import Combine
import FoolscapCore
import simd

/// Sketches, pages, colours, the map, the eraser and the bare canvas.
extension Harness {
    func checkLibraryAndSketches(_ video: ProjectDocument, _ controller: EditorWindowController, _ window: NSWindow) {
        let library = LibraryModel.shared
        // The untitled project this run started with should have become a file.
        check(video.fileURL.map { library.contains($0) } == true, "an untitled project gets a file in the library")
        check(video.fileURL?.lastPathComponent == "Untitled.foolscap", "and keeps its name")
        let videoStrokes = video.model.project.clips.flatMap(\.strokes).count

        // A second workspace with a sketch in it.
        library.createWorkspace("Topology", in: controller)
        check(library.workspaces.map(\.name) == ["General", "Topology"] && library.current?.name == "Topology" && library.items.isEmpty,
              "a new workspace starts empty")
        let windows = NSApp.windows.filter { $0.windowController is EditorWindowController }.count
        NSApp.sendAction(#selector(AppDelegate.newSketch(_:)), to: nil, from: nil)
        wait { controller.model.isSketch }
        guard let sketch = controller.document as? ProjectDocument, sketch !== video else { return check(false, "a new sketch opens") }
        settle(0.3)
        let model = controller.model, canvas = controller.canvas
        check(model.isSketch && model === sketch.model && NSApp.windows.filter { $0.windowController is EditorWindowController }.count == windows,
              "a new sketch opens in the same window")
        wait { window.firstResponder === canvas }
        check(window.firstResponder === canvas, "and is ready to write on")
        check(library.items.map(\.name) == ["Sketch"] && library.items[0].kind == .sketch, "it is listed in its workspace")
        wait { self.onDisk(video.fileURL)?.clips.flatMap(\.strokes).count == videoStrokes }
        check(onDisk(video.fileURL) == video.model.project, "the project that was open before is saved")

        // Write, move far down, write again.
        model.pick(EditorModel.palette[0].color)
        var x = write(canvas, "eip", at: SIMD2(200, 160), height: 150)
        write(canvas, "+1=0", at: SIMD2(x + 20, 160), height: 150)
        x = 0
        check(model.activeClip.strokes.count == 12, "a sketch records every stroke")
        for _ in 0..<40 { canvas.scrollScreens(0.9) }
        settle()
        let far = canvas.visibleArea
        check(far.minY > 20_000, "a sketch keeps scrolling (now at \(Int(far.minY)))")
        write(canvas, "Sx", at: SIMD2(Float(far.minX) + 200, Float(far.minY) + 300), height: 170)
        check(model.activeClip.strokes.last.map { $0.bounds.minY > far.minY } == true, "and can be written on down there")
        canvas.scroll(by: CGPoint(x: -9000, y: 400))
        settle(0.1)
        check(model.viewInfo.isLost, "it notices when no ink is in sight")
        canvas.goToNearestInk()
        settle(0.1)
        check(!model.viewInfo.isLost && canvas.visibleArea.minY > 15_000, "and brings back the nearest writing")
        canvas.goToStart()
        settle(0.2)
        check(canvas.visibleArea.contains(CGPoint(x: 300, y: 250)), "Home goes back to the start")

        // Holding space moves the sheet instead of drawing or playing.
        let before = model.activeClip.strokes.count, origin = canvas.toView(.zero)
        press(window, " ", 49)
        draw(canvas, [SIMD2(300, 500), SIMD2(420, 640)])
        press(window, " ", 49, up: true)
        check(model.activeClip.strokes.count == before && abs(canvas.toView(.zero).x - origin.x) > 20 && !canvas.spaceIsHeld,
              "holding Space drags the sheet")
        canvas.goToStart()

        // Shapes and line styles.
        press(window, "r", 15)
        check(model.tool == .shape && model.shape == .rectangle, "R picks the rectangle")
        draw(canvas, [SIMD2(200, 480), SIMD2(560, 700)])
        press(window, "o", 31)
        model.pick(EditorModel.palette[6].color)
        draw(canvas, [SIMD2(640, 480), SIMD2(900, 620)], flags: .shift)
        let circle = model.activeClip.strokes.last!.bounds
        check(abs(circle.width - circle.height) < 2, "⇧ makes a circle")
        model.pen.lineStyle = .dashed
        press(window, "a", 0)
        draw(canvas, [SIMD2(600, 590), SIMD2(1000, 760)])
        check(model.activeClip.strokes.count == before + 4, "a dashed arrow has a separate solid head")
        model.pen.lineStyle = .dotted
        press(window, "l", 37)
        draw(canvas, [SIMD2(200, 780), SIMD2(1000, 780)])
        model.pen.lineStyle = .solid
        model.pen.nib = .calligraphy
        model.pen.width = 14
        model.pick(EditorModel.palette[2].color)
        press(window, "p", 35)
        write(canvas, "2x", at: SIMD2(1080, 460), height: 190)
        model.savePen()
        model.pen = PenStyle()
        check(Preferences.shared.pens.count == 1 && !model.isUsing(Preferences.shared.pens[0]), "a pen can be kept")
        model.use(Preferences.shared.pens[0])
        check(model.pen.nib == .calligraphy && model.pen.width == 14, "and used again")
        model.pen = PenStyle()
        model.pick(EditorModel.palette[0].color)
        press(window, "\t", 48)
        check(model.isFocused, "Tab hides everything but the canvas")
        press(window, "\t", 48)
        screenshot(window, "9-sketch")

        // Backdrops, guides, pages.
        model.setBackdrop(.paper)
        check(model.color.brightness < 0.3 && model.activeClip.strokes[0].color.brightness < 0.3, "white ink and the pen turn dark on light paper")
        model.binding(\.guides, "").wrappedValue = .graph
        model.binding(\.paper, "").wrappedValue = .a4
        canvas.goToStart()
        screenshot(window, "10-pages")
        model.binding(\.guides, "").wrappedValue = .isometric
        model.binding(\.paper, "").wrappedValue = .endless
        Preferences.shared.theme = .light
        Preferences.shared.toolsOnRight = true
        canvas.zoomToFit()
        settle(0.2)
        check(canvas.visibleArea.maxY > far.minY, "F fits all the ink, however long the sketch")
        canvas.goToStart()
        screenshot(window, "11-light")
        Preferences.shared.theme = .ocean
        Preferences.shared.accent = .teal
        Preferences.shared.toolsOnRight = false
        model.setBackdrop(InkColor(hex: 0x10253F))
        model.binding(\.guides, "").wrappedValue = .dots
        screenshot(window, "12-ocean")
        SettingsWindowController.shared.show()
        if let settings = SettingsWindowController.shared.window {
            screenshot(settings, "13-settings")
            settings.close()
        }
        Preferences.shared.theme = .slate
        Preferences.shared.accent = .amber
        window.makeKeyAndOrderFront(nil)
        settle(0.2)

        // PDF, one long page and cut into A4.
        for (pages, name) in [(PDFSettings.Pages.single, "long"), (.a4, "a4")] {
            model.binding(\.pdf.pages, "").wrappedValue = pages
            model.binding(\.pdf.background, "").wrappedValue = pages == .a4 ? .white : .screen
            var ok: Bool?
            let url = out.appendingPathComponent("sketch-\(name).pdf")
            model.writePDF(to: url) { ok = $0 }
            wait { ok != nil }
            let count = CGPDFDocument(url as CFURL)?.numberOfPages ?? 0
            check(ok == true && (pages == .single ? count == 1 : count == 2), "exports a PDF (\(name): \(count) page\(count == 1 ? "" : "s"))")
        }

        // Sketches only keep the drawing, not how it was made.
        check(model.activeClip.strokes.allSatisfy { !$0.isTimed }, "a sketch forgets how its ink was written")
        check(video.model.project.clips.flatMap(\.strokes).allSatisfy(\.isTimed), "a video remembers")
        model.tool = .select
        model.select(Set(model.activeClip.strokes.prefix(12).map(\.id)))
        screenshot(window, "14-selected")

        NSApp.sendAction(#selector(EditorWindowController.toggleLibrary(_:)), to: controller, from: nil)
        check(!Preferences.shared.showsLibrary, "the library can be hidden")
        Preferences.shared.showsLibrary = true

        // The smallest window, with every panel open.
        let size = window.frame.size
        window.setContentSize(NSSize(width: 900, height: 600))
        screenshot(window, "17-small")
        window.setContentSize(size)

        // Copy from the far end of the sketch, and paste near its start.
        // There and back at once, without giving the window time to show the other file.
        library.open(video.fileURL!, in: controller)
        library.open(sketch.fileURL!, in: controller)
        settle(0.2)
        check(controller.document === sketch, "a click goes back to the sketch")
        let back = controller.model
        check(sketch.undoManager?.canUndo == true, "with its undo history")
        let distant = back.activeClip.strokes.filter { $0.bounds.minY > 20_000 }
        back.tool = .select
        back.select(Set(distant.map(\.id)))
        back.copySelection()
        check(EditorModel.pasteboard.data(forType: .pdf) != nil, "copied ink pastes into other apps too")
        let had = back.activeClip.strokes.count
        wait { back.visibleArea().width > 200 }
        check(controller.canvas.window === window, "and the canvas on screen is the one in use")
        screenshot(window, "16-back")
        controller.canvas.goToStart()
        settle(0.2)
        back.paste()
        let landed = back.selectedStrokes.reduce(CGRect.null) { $0.union($1.bounds) }
        check(back.activeClip.strokes.count == had + distant.count && back.visibleArea().contains(landed), "pasted ink lands where you are looking (\(landed.integral) in \(back.visibleArea().integral))")
        back.deleteSelection()

        // Its ink stays in sketches, and that of videos in videos.
        library.open(video.fileURL!, in: controller)
        settle(0.2)
        let film = video.model
        var count = film.activeClip.strokes.count
        film.paste()
        check(film.activeClip.strokes.count == count && film.toast?.text.contains("only be pasted into sketches") == true, "ink from a sketch stays in sketches")
        film.tool = .select
        film.select(Set(film.activeClip.strokes.map(\.id)))
        let picked = film.selection.count
        film.copySelection()
        for _ in 0..<2 { film.paste() }
        count += 2 * picked
        let inside = film.selectedStrokes.reduce(CGRect.null) { $0.union($1.bounds) }
        check(picked > 0 && film.activeClip.strokes.count == count && CGRect(x: 0, y: 0, width: 1920, height: 1080).contains(inside), "ink from a video can be pasted there again and again")
        library.open(sketch.fileURL!, in: controller)
        settle(0.2)
        let kept = back.activeClip.strokes.count
        back.paste()
        check(back.activeClip.strokes.count == kept && back.toast?.text.contains("only be pasted into videos") == true, "but not into a sketch")
        library.open(video.fileURL!, in: controller)
        settle(0.2)
        EditorModel.pasteboard.clearContents()
    }

    /// Colours that stay, paper of a fixed width, pages, the map, zoom and the bare canvas.
    func checkPagesAndColours(_ video: ProjectDocument, _ controller: EditorWindowController, _ window: NSWindow) {
        let preferences = Preferences.shared, library = LibraryModel.shared

        // Colour sets.
        let teal = InkColor(hex: 0x00A8A8), wine = InkColor(hex: 0x7A1030)
        preferences.useColorSet("Vivid")
        preferences.setColor(2, to: teal)
        let mine = preferences.colorSet
        check(preferences.usesOwnColors && mine.colors[2] == teal, "changing a ready-made colour starts a set of your own")
        preferences.setColor(3, to: wine)
        check(preferences.ownColorSets.count == 1 && preferences.palette[3] == wine, "further changes go into the same set")
        preferences.useColorSet("Classic")
        check(preferences.palette == Preferences.defaultPalette, "a ready-made set is as it always was")
        check(Preferences.readyMadeColorSets.first { $0.id == "Vivid" }?.colors[2] != teal, "including the one that was changed")
        preferences.useColorSet(mine.id)
        check(preferences.palette[2] == teal && preferences.palette[3] == wine, "your own colours are still there after switching")
        preferences.renameColorSet(mine.id, to: "Lectures")
        let fresh = preferences.reloadColorsForTesting()
        check(fresh.current == mine.id && fresh.palette[3] == wine && fresh.own.first?.name == "Lectures", "and after starting the app again")
        // As version 2 left them: only colours, no sets.
        let store = UserDefaults.standard, kept = store.data(forKey: "colorSets")
        store.removeObject(forKey: "colorSets")
        store.removeObject(forKey: "colorSet")
        let old = preferences.reloadColorsForTesting()
        check(old.own.count == 1 && old.own[0].colors == preferences.palette && old.current == old.own[0].id, "colours changed in version 2 become your first set")
        Preferences.write(Preferences.readyMadeColorSets[3].colors, "palette")
        check(preferences.reloadColorsForTesting().current == "For paper", "a ready-made set chosen in version 2 is recognised")
        store.set(kept, forKey: "colorSets")
        store.set(mine.id, forKey: "colorSet")
        Preferences.write(preferences.palette, "palette")

        library.create(.sketch, in: controller)
        wait { controller.model.isSketch }
        settle(0.3)
        let model = controller.model, canvas = controller.canvas

        // White is white, and ink that had to give way comes back.
        let black = InkColor(hex: 0x000000)
        model.setBackdrop(.white)
        check(model.project.backdropColor == InkColor(hex: 0xFFFFFF), "there is a pure white backdrop")
        model.pick(black)
        model.setBackdrop(.black)
        check(model.color.brightness > 0.9, "black ink gives way on black")
        model.setBackdrop(.white)
        check(model.color == black, "and exactly the ink you picked comes back")

        // An endless page of fixed width.
        model.binding(\.paper, "").wrappedValue = .strip
        settle(0.2)
        let left = canvas.toView(.zero).x, right = canvas.toView(SIMD2(1600, 0)).x
        check(abs(left - 30) < 2 && abs(canvas.bounds.width - right - 30) < 2, "an endless page fills the width of the view")
        write(canvas, "eip+1=0", at: SIMD2(150, 160), height: 170)
        canvas.scroll(by: CGPoint(x: -3000, y: 900))
        settle(0.05)
        check(abs(canvas.toView(.zero).x - left) < 2 && canvas.toView(.zero).y < 40, "it can't slip away sideways or upwards")
        for _ in 0..<30 { canvas.scrollScreens(0.9) }
        settle(0.05)
        let far = canvas.visibleArea
        check(far.minY > 20_000, "but goes on downwards (now at \(Int(far.minY)))")
        write(canvas, "2x+3", at: SIMD2(200, Float(far.minY) + 200), height: 170)
        model.binding(\.stripWidth, "").wrappedValue = 2400
        wait(2) { abs(canvas.toView(SIMD2(2400, 0)).x - right) < 2 }
        check(abs(canvas.toView(SIMD2(2400, 0)).x - right) < 2, "changing its width keeps it fitted")
        model.binding(\.stripWidth, "").wrappedValue = 1600
        settle(0.1)

        // The map.
        for y in stride(from: Float(900), to: 20_000, by: 700) { draw(canvas, [SIMD2(200, y), SIMD2(1300, y + 90)], speed: 9000) }
        settle(0.6)
        screenshot(window, "20-endless-page")
        if let mapView = find(MapView.self, in: window.contentView), let map = mapView.map {
            func mouse(_ type: NSEvent.EventType, _ p: CGPoint) {
                guard let e = NSEvent.mouseEvent(
                    with: type, location: mapView.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                window.sendEvent(e)
                settle(0.02)
            }
            let frame = map.toMap(map.visible)
            check(frame.height > 30 && mapView.bounds.insetBy(dx: -1, dy: -40).intersects(frame), "the map shows where you are")
            mouse(.leftMouseDown, CGPoint(x: 90, y: 4))
            mouse(.leftMouseDragged, CGPoint(x: 90, y: 0))
            mouse(.leftMouseUp, CGPoint(x: 90, y: 0))
            check(canvas.visibleArea.minY < 100, "clicking its top and dragging up goes to the start (\(Int(canvas.visibleArea.minY)))")
            let start = mapView.map.map { $0.toMap($0.visible) } ?? .zero
            mouse(.leftMouseDown, CGPoint(x: start.midX, y: start.midY))
            mouse(.leftMouseDragged, CGPoint(x: start.midX, y: start.midY + 60))
            let moved = mapView.map.map { $0.toMap($0.visible) } ?? .zero
            check(abs(moved.minY - start.minY - 60) < 2, "the frame stays under the pointer (\(Int(moved.minY - start.minY)) of 60)")
            mouse(.leftMouseDragged, CGPoint(x: start.midX, y: 400))
            mouse(.leftMouseUp, CGPoint(x: start.midX, y: 400))
            check(canvas.visibleArea.maxY > 20_000, "and reaches the very end")
            canvas.goToStart()
            canvas.scrollScreens(6)
            settle(0.6)
            screenshot(window, "20b-map")
            check(window.firstResponder === canvas, "shortcuts still work after using it")
        } else {
            check(false, "there is a map")
        }

        // Zoom.
        canvas.zoom(to: .everything)
        settle(0.1)
        check(canvas.visibleArea.contains(CGPoint(x: 800, y: 100)) && canvas.visibleArea.maxY > far.minY, "Fit Everything shows it all")
        canvas.goToStart()
        canvas.setZoom(2)
        settle(0.1)
        check(model.viewInfo.percent == 200 && model.viewInfo.fit == nil, "200% is 200%")
        canvas.zoom(to: .width)
        let size = window.frame.size
        window.setContentSize(NSSize(width: 1000, height: 700))
        settle(0.2)
        check(abs(canvas.bounds.width - canvas.toView(SIMD2(1600, 0)).x - 30) < 2, "a fitted page stays fitted when the window changes")
        window.setFrame(NSRect(origin: window.frame.origin, size: size), display: true)
        settle(0.2)

        checkPages(controller, window)
        checkBareCanvas(controller, window)
        _ = video
    }

    /// Leafing through pages, adding some in between, and one page at a time.
    func checkPages(_ controller: EditorWindowController, _ window: NSWindow) {
        LibraryModel.shared.create(.sketch, in: controller)
        settle(0.4)
        let model = controller.model, canvas = controller.canvas
        model.setBackdrop(.white)
        model.binding(\.paper, "").wrappedValue = .letter
        settle(0.2)
        let height: Float = 1650
        let words = ["e+1", "2x", "S3"]
        for (i, word) in words.enumerated() {
            canvas.goToPage(i)
            settle(0.03)
            write(canvas, word, at: SIMD2(200, Float(i) * height + 200), height: 220)
        }
        func inked() -> [Bool] {
            let filled = Set(model.activeClip.strokes.map { model.project.page(of: $0) })
            return (0..<model.project.pages).map { filled.contains($0) }
        }
        check(inked() == [true, true, true], "writing on the empty page at the end adds it (\(model.project.pages) pages)")
        canvas.goToPage(0)
        settle(0.05)
        press(window, "", 121)
        check(canvas.currentPage == 1, "Page Down goes to the next page")
        press(window, "", 116)
        check(canvas.currentPage == 0, "Page Up goes back")
        NSApp.sendAction(#selector(EditorWindowController.insertPageAfter(_:)), to: controller, from: nil)
        settle(0.1)
        check(inked() == [true, false, true, true] && canvas.currentPage == 1, "a page can be inserted in between, and is shown")
        write(canvas, "0", at: SIMD2(300, height + 300), height: 300)
        model.movePage(1, to: 3)
        settle(0.1)
        check(canvas.currentPage == 3 && model.activeClip.strokes.last.map { model.project.page(of: $0) } == 3, "a page can be moved")
        model.duplicatePage(0)
        check(model.project.pages == 5 && inked().allSatisfy { $0 }, "and copied")
        model.deletePage(1)
        check(model.project.pages == 4, "and deleted")
        model.insertPage(at: 4)
        settle(0.1)
        check(model.project.pages == 5 && canvas.currentPage == 4, "a blank page at the end stays")
        wait { model.overview.pages.count == 5 && model.overview.pages.prefix(4).allSatisfy { $0.image != nil } }
        check(model.overview.pages.count == 5 && model.overview.pages.prefix(4).allSatisfy { $0.image != nil } && model.overview.pages[4].image == nil,
              "every page has its picture")
        canvas.goToPage(1)
        screenshot(window, "21-pages")
        checkWhileWriting(canvas, model, window)
        checkEraser(canvas, model, window)
        canvas.goToPage(5)
        screenshot(window, "22-next-page")

        model.showsShortcuts = true
        settle(0.2)
        screenshot(window, "22b-shortcuts")
        model.showsShortcuts = false

        // One at a time.
        canvas.goToPage(1)
        Preferences.shared.flipsPages = true
        settle(0.3)
        check(canvas.flips && canvas.currentPage == 1 && canvas.visibleArea.contains(CGRect(x: 0, y: 1650, width: 1275, height: 1650)),
              "one page at a time shows the whole page you were on")
        screenshot(window, "23-one-page")
        let count = model.activeClip.strokes.count
        draw(canvas, [SIMD2(300, height - 60), SIMD2(700, height - 60)])
        check(model.activeClip.strokes.count == count, "nothing lands on a page you can't see")
        draw(canvas, [SIMD2(300, height + 1200), SIMD2(700, height + 1200)])
        check(model.activeClip.strokes.count == count + 1, "writing on the page works")
        canvas.selectAll(nil)
        check(!model.selection.isEmpty && model.selectedStrokes.allSatisfy { model.project.page(of: $0) == 1 }, "Select All takes only this page")
        model.clearSelection()
        model.tool = .pen
        press(window, "", 124)
        check(canvas.currentPage == 2, "→ turns the page")
        press(window, "", 123)
        func wheel(_ lines: Int32) {
            clock += 1
            guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0) else { return }
            e.timestamp = UInt64(ProcessInfo.processInfo.systemUptime * 1e9)
            NSEvent(cgEvent: e).map(canvas.scrollWheel)
        }
        for _ in 0..<4 { wheel(-1) }
        settle(0.05)
        check(canvas.currentPage == 2, "scrolling past the end turns one page (now \(canvas.currentPage + 1))")
        settle(0.4)
        for _ in 0..<4 { wheel(1) }
        settle(0.05)
        check(canvas.currentPage == 1, "and scrolling back turns it back")
        canvas.goToPage(5)
        settle(0.05)
        write(canvas, "x", at: SIMD2(300, 5 * height + 300), height: 300)
        check(model.project.pages == 6 && canvas.currentPage == 5, "writing on the page after the last one adds it")
        canvas.goToPage(0)
        settle(0.3)
        let title = (controller.document as? ProjectDocument)?.fileURL
        var saved = false
        (controller.document as? ProjectDocument)?.autosave(withImplicitCancellability: false) { _ in saved = true }
        wait { saved }
        check(onDisk(title) == model.project && onDisk(title)?.pages == 6, "pages are saved")
        var printed: Bool?
        model.writePDF(to: out.appendingPathComponent("pages.pdf")) { printed = $0 }
        wait { printed != nil }
        check(CGPDFDocument(out.appendingPathComponent("pages.pdf") as CFURL)?.numberOfPages == 6, "and printed, blank one included")
    }

    /// The ring follows the eraser, and what it touches fades until the pen lifts.
    func checkEraser(_ canvas: CanvasView, _ model: EditorModel, _ window: NSWindow) {
        let top: Float = 1650, count = model.activeClip.strokes.count
        for i in 0..<4 { draw(canvas, [SIMD2(250 + Float(i) * 130, top + 700), SIMD2(300 + Float(i) * 130, top + 950)]) }
        draw(canvas, [SIMD2(230, top + 900), SIMD2(800, top + 880)])
        canvas.mouseMoved(with: event(canvas, SIMD2(900, top + 700), 0))
        settle(0.1)
        check(!canvas.showsRingNow, "the pen has no ring")
        model.tool = .eraser
        canvas.mouseMoved(with: event(canvas, SIMD2(900, top + 800), 0))
        wait(2) { canvas.showsRingNow }
        check(canvas.showsRingNow, "the eraser has a ring before it touches anything")
        canvas.mouseDown(with: event(canvas, SIMD2(210, top + 800), 0.5))
        for x in stride(from: Float(214), through: 480, by: 4) {
            clock += 0.005
            canvas.mouseDragged(with: event(canvas, SIMD2(x, top + 800), 0.5))
            settle(0.004)
        }
        settle(0.1)
        check(canvas.fadedStrokes == 2 && canvas.showsRingNow, "what it touches fades (\(canvas.fadedStrokes) of 2), and the ring stays")
        check(model.activeClip.strokes.count == count + 5, "nothing is gone until it lifts")
        screenshot(window, "21c-erasing")
        canvas.mouseUp(with: event(canvas, SIMD2(480, top + 800), 0))
        clock += 2
        settle(0.1)
        check(model.activeClip.strokes.count == count + 3, "then it is")
        screenshot(window, "21d-erased")
        model.tool = .pen
        let drawn = canvas.framesDrawn, begun = Date()
        canvas.mouseMoved(with: event(canvas, SIMD2(900, top + 700), 0))
        wait(2) { !canvas.showsRingNow }
        check(!canvas.showsRingNow, "and the ring leaves with the eraser (\(Int(Date().timeIntervalSince(begun) * 1000)) ms, \(canvas.framesDrawn - drawn) frames)")
        model.erase(Set(model.activeClip.strokes.suffix(3).map(\.id)))
        settle(0.1)
    }

    /// Nothing gets between the pen and its ink: what can wait does, and catches up afterwards.
    func checkWhileWriting(_ canvas: CanvasView, _ model: EditorModel, _ window: NSWindow) {
        let before = model.overview.pages[1].image, ink = Set(model.activeClip.strokes.map(\.id))
        draw(canvas, [SIMD2(200, 1650 + 700), SIMD2(700, 1650 + 720)])
        var x: Float = 200
        canvas.mouseDown(with: event(canvas, SIMD2(x, 1650 + 900), 0.8))
        func carryOn(_ seconds: Double) -> Int {
            let drawn = canvas.framesDrawn, end = Date().addingTimeInterval(seconds)
            while Date() < end {
                x += 2
                clock += 0.005
                canvas.mouseDragged(with: event(canvas, SIMD2(x, 1650 + 900 + 40 * sinf(x / 30)), 0.8))
                settle(0.004)
            }
            return canvas.framesDrawn - drawn
        }
        let usual = carryOn(0.8)
        check(usual > 12, "ink is drawn all the while (\(usual) frames in 0.8 s)")
        check(model.overview.pages[1].image === before, "pictures of pages wait while the pen is down")
        canvas.loseTrackOfFrames()
        let after = carryOn(0.4)
        check(after > 4, "and it doesn't stop if the screen doesn't answer (\(after) frames in 0.4 s)")
        screenshot(window, "21b-while-writing")
        canvas.mouseUp(with: event(canvas, SIMD2(x, 1650 + 900), 0))
        clock += 2
        wait { model.overview.pages[1].image !== before }
        check(model.overview.pages[1].image !== before, "and catch up once it rests")
        model.erase(Set(model.activeClip.strokes.map(\.id)).subtracting(ink))
        settle(0.1)
    }

    /// After a stroke only its surroundings are drawn again. That must look as if everything had been.
    func checkSpots(_ controller: EditorWindowController) {
        for kind in [ProjectKind.sketch, .clips] {
            LibraryModel.shared.create(kind, in: controller)
            wait { controller.model.project.kind == kind }
            settle(0.4)
            let model = controller.model, canvas = controller.canvas, name = kind == .sketch ? "sketch" : "video"
            Preferences.shared.straightens = true
            defer { Preferences.shared.straightens = false }
            model.tool = .pen
            write(canvas, "eip+1=0", at: SIMD2(200, 200), height: 160)
            settle(0.2)
            var worst: [Int] = [], panels = 0
            let watcher = model.objectWillChange.sink { panels += 1 }
            func look() {
                settle(0.04)
                wait { canvas.worstLeftover() != nil }
                worst.append(canvas.worstLeftover() ?? 999)
            }
            look()
            let before = canvas.redraws
            for i in 0..<6 {
                let y = 230 + Float(i) * 25
                draw(canvas, [SIMD2(180, y), SIMD2(500, y + 40), SIMD2(900, y - 30)])
                look()
            }
            if kind == .sketch { check(panels == 0, "writing in a sketch doesn't bother the panels around it (\(panels) times)") }
            watcher.cancel()
            model.tool = .highlighter
            draw(canvas, [SIMD2(150, 300), SIMD2(500, 310), SIMD2(1000, 290)])
            look()
            model.tool = .pen
            model.pick(EditorModel.palette[3].color)
            draw(canvas, (0...30).map { SIMD2(500 + 140 * cosf(Float($0) * 0.21), 320 + 130 * sinf(Float($0) * 0.21)) })
            look()
            check(model.undoManager?.undoActionName == "Straighten", "a circle across them is straightened")
            model.tool = .eraser
            draw(canvas, [SIMD2(300, 180), SIMD2(310, 450)])
            look()
            let after = canvas.redraws
            check(after.all == before.all && after.spot >= before.spot + 9, "in a \(name), a stroke only redraws its spot (\(after.spot - before.spot) spots, everything \(after.all - before.all) times)")
            model.undoManager?.undo()
            look()
            model.tool = .pen
            draw(canvas, [SIMD2(180, 500), SIMD2(700, 200)])
            canvas.scroll(by: CGPoint(x: -30, y: -20))
            look()
            draw(canvas, [SIMD2(180, 520), SIMD2(700, 240)])
            model.undoManager?.undo()
            draw(canvas, [SIMD2(180, 540), SIMD2(700, 260)])
            look()
            check(worst.allSatisfy { $0 == 0 }, "and nothing is left behind (\(worst))")
        }
    }

    func checkBareCanvas(_ controller: EditorWindowController, _ window: NSWindow) {
        let model = controller.model, canvas = controller.canvas
        canvas.goToPage(1)
        settle(0.1)
        let before = canvas.viewScale
        press(window, "\t", 48)
        settle(0.3)
        check(model.isFocused && canvas.viewScale > before, "with the panels gone, the page grows to fill the space")
        let top = canvas.toView(SIMD2(0, 1650)).y
        check(top > 44 && top < 90, "the page starts below the small toolbar (at \(Int(top)))")
        screenshot(window, "24-canvas-only")
        // The small toolbar covers little: right below it the pen writes.
        let hit = window.contentView?.hitTest(window.contentView!.convert(CGPoint(x: canvas.bounds.midX, y: 70), from: canvas))
        check(hit === canvas, "the canvas is free right below the small toolbar")
        press(window, "", 53)
        settle(0.3)
        check(!model.isFocused && abs(canvas.viewScale - before) < 0.01, "Esc brings everything back as it was")
        Preferences.shared.mapPlace = .settings
        Preferences.shared.flipsPages = false
        canvas.zoom(to: .width)
        screenshot(window, "25-map-in-settings")
        window.setContentSize(NSSize(width: 900, height: 600))
        Preferences.shared.mapPlace = .library
        settle(0.2)
        model.selectAll()
        screenshot(window, "26-small")
        SettingsWindowController.shared.show()
        if let settings = SettingsWindowController.shared.window {
            screenshot(settings, "27-settings")
            settings.close()
        }
        window.makeKeyAndOrderFront(nil)
        // The same in a video, where the toolbar can play.
        if let video = LibraryModel.shared.items.first(where: { $0.kind == .clips }) {
            window.setContentSize(NSSize(width: 1360, height: 820))
            LibraryModel.shared.open(video.url, in: controller)
            settle(0.3)
            controller.model.isFocused = true
            controller.model.tool = .pen
            settle(0.2)
            write(controller.canvas, "e+1", at: SIMD2(400, 300), height: 200)
            screenshot(window, "28-video-canvas-only")
            controller.model.isFocused = false
            settle(0.2)
            controller.canvas.setZoom(2)
            wait { controller.model.viewInfo.percent == 200 }
            check(controller.model.viewInfo.percent == 200, "zoom shows in a video as well")
            screenshot(window, "29-video-zoomed")
        }
    }
}
#endif
