#if DEBUG
import AppKit
import FoolscapCore
import simd

/// Clicks what a person clicks. Everything here goes through the buttons and menus themselves, never
/// around them, because what a button calls can work perfectly while the button does nothing.
extension Harness {
    struct Element {
        var label: String
        var role: String
        /// In the window.
        var frame: NSRect
        var isEnabled: Bool
    }

    /// Everything that VoiceOver would find in a window.
    func elements(in window: NSWindow) -> [Element] {
        // While another window covers this one, nothing is laid out until someone asks for it.
        window.contentView?.needsLayout = true
        window.layoutIfNeeded()
        window.displayIfNeeded()
        var found: [Element] = []
        func visit(_ object: Any, _ depth: Int) {
            let node = object as AnyObject
            guard depth < 60 else { return }
            let label = (node.accessibilityLabel?() ?? nil) ?? ""
            let title = (node.accessibilityTitle?() ?? nil) ?? ""
            let role = ((node.accessibilityRole?() ?? nil) as NSAccessibility.Role?)?.rawValue ?? ""
            let frame = node.accessibilityFrame?() ?? .zero
            // Plain text has no name. What it says is its value.
            let value = NSSelectorFromString("accessibilityValue"), isText = role == NSAccessibility.Role.staticText.rawValue && node.responds(to: value)
            let text = isText ? node.perform(value)?.takeUnretainedValue() as? String ?? "" : ""
            found.append(Element(label: !label.isEmpty ? label : !title.isEmpty ? title : text, role: role, frame: window.convertFromScreen(frame), isEnabled: node.isAccessibilityEnabled?() ?? true))
            for child in (node.accessibilityChildren?() ?? nil) ?? [] { visit(child, depth + 1) }
        }
        if let root = window.contentView { visit(root, 0) }
        return found
    }

    func mouse(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) {
        guard let e = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1) else { return }
        NSApp.sendEvent(e)
    }

    func click(at point: NSPoint, in window: NSWindow, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) {
        mouse(.leftMouseDown, at: point, in: window, clicks: clicks, flags: flags)
        settle(0.02)
        mouse(.leftMouseUp, at: point, in: window, clicks: clicks, flags: flags)
        settle(0.1)
    }

    /// Opens the menu that a click at `point` brings up and picks an item from it.
    /// - Returns: everything it offers, in brackets what can't be picked. nil if no menu came up.
    @discardableResult
    func choose(_ path: [String], at point: NSPoint, in window: NSWindow, right: Bool) -> [String]? {
        // Only one menu can be open on a Mac. Checks that run side by side take turns, and if someone
        // working on this Mac clicks at the wrong moment, the menu closes and is opened once more.
        let turn = Darwin.open(out.deletingLastPathComponent().appendingPathComponent("menu.lock").path, O_CREAT | O_RDWR, 0o644)
        for _ in 0..<200 where flock(turn, LOCK_EX | LOCK_NB) != 0 { settle(0.05) }
        defer { flock(turn, LOCK_UN); Darwin.close(turn) }
        for attempt in 1...6 {
            if let offered = openMenu(path, at: point, in: window, right: right) { return offered }
            note("no menu at \(point), attempt \(attempt), active \(NSApp.isActive), key \(window.isKeyWindow), visible \(window.occlusionState.contains(.visible))")
            // Another app has come to the front, perhaps a check that runs next to this one.
            if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
            if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
            settle(0.3 * Double(attempt))
        }
        return nil
    }

    private func openMenu(_ path: [String], at point: NSPoint, in window: NSWindow, right: Bool) -> [String]? {
        var offered: [String]?, opened = false
        let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            guard !opened, let menu = note.object as? NSMenu else { return }
            opened = true
            RunLoop.main.perform(inModes: [.eventTracking, .default, .common]) {
                offered = menu.items.filter { !$0.isSeparatorItem }.map { $0.isEnabled ? $0.title : "[\($0.title)]" }
                var place: NSMenu? = menu
                for title in path.dropLast() {
                    place = place?.items.first { $0.title == title }?.submenu
                    place?.update()
                }
                if let place, let last = path.last, let i = place.items.firstIndex(where: { $0.title == last && $0.isEnabled }) { place.performActionForItem(at: i) }
                menu.cancelTrackingWithoutAnimation()
            }
        }
        mouse(right ? .rightMouseDown : .leftMouseDown, at: point, in: window)
        settle(0.05)
        mouse(right ? .rightMouseUp : .leftMouseUp, at: point, in: window)
        NotificationCenter.default.removeObserver(observer)
        settle(0.15)
        return offered
    }

    /// Reads the window anew. Only what is on screen counts, because only that can be clicked.
    /// - Parameter label: all of it, or its beginning.
    func find(_ label: String, role: NSAccessibility.Role? = nil, in window: NSWindow) -> Element? {
        let area = NSRect(origin: .zero, size: window.frame.size)
        let found = elements(in: window).filter { $0.label.hasPrefix(label) && (role == nil || $0.role == role!.rawValue) && area.contains($0.center) }
        return found.last { $0.label == label } ?? found.first
    }

    /// Clicks a button. Fails if there is none, or if it can't be clicked.
    @discardableResult
    func tap(_ label: String, in window: NSWindow, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) -> Bool {
        guard let found = find(label, in: window), found.isEnabled else {
            check(false, "there is a button “\(label)” to click")
            return false
        }
        click(at: found.center, in: window, clicks: clicks, flags: flags)
        return true
    }

    /// Nobody types in the very instant a field appears.
    func waitForField(in window: NSWindow) {
        wait(2) { window.firstResponder is NSText }
        settle(0.15)
    }

    func type(_ text: String, in window: NSWindow) {
        for c in text { press(window, String(c), 0) }
    }
    func pressReturn(in window: NSWindow) { press(window, "\r", 36) }

    /// Turns on what Foolscap only prepares when something like VoiceOver asks.
    func readTheWindow() {
        let turnOn = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        NSApp.perform(turnOn, with: true as NSNumber, with: "AXEnhancedUserInterface")
        settle(0.2)
    }

    /// Clicks a button of the question a sheet asks, after typing an answer.
    func answer(_ button: String, typing text: String? = nil, in window: NSWindow) {
        wait(2) { window.attachedSheet != nil }
        guard let sheet = window.attachedSheet else { return check(false, "a sheet asks") }
        if let text {
            waitForField(in: sheet)
            sheet.fieldEditor(false, for: nil)?.selectAll(nil)
            type(text, in: sheet)
        }
        func buttons(_ view: NSView?) -> [NSButton] { view.map { ($0 as? NSButton).map { [$0] } ?? $0.subviews.flatMap(buttons) } ?? [] }
        guard let found = buttons(sheet.contentView).first(where: { $0.title == button }) else { return check(false, "the sheet has a button “\(button)”") }
        found.performClick(nil)
        wait(2) { window.attachedSheet == nil }
        settle(0.2)
    }

    /// Who does what a menu item says. Like AppKit's own search, but also while another app is in front,
    /// so that checking doesn't take the keyboard away from whoever is working on this Mac.
    private func responder(to action: Selector, in window: NSWindow) -> NSObject? {
        var chain: [NSResponder] = [], next = window.firstResponder
        while let responder = next, chain.count < 100 {
            chain.append(responder)
            next = responder.nextResponder
        }
        let controller = window.windowController
        let others: [Any?] = [window, window.delegate, controller, controller?.document, NSApp, NSApp.delegate, NSDocumentController.shared]
        return (chain as [NSObject] + others.compactMap { $0 as? NSObject }).first { $0.responds(to: action) }
    }

    private func isEnabled(_ item: NSMenuItem, _ target: NSObject) -> Bool {
        (target as? NSMenuItemValidation)?.validateMenuItem(item) ?? (target as? NSUserInterfaceValidations)?.validateUserInterfaceItem(item) ?? true
    }

    /// Every item of the menu bar has someone who answers to it.
    func checkMenuBar(_ what: String, in window: NSWindow) {
        var silent: [String] = [], count = 0
        func visit(_ menu: NSMenu) {
            for item in menu.items where !item.isSeparatorItem {
                if let submenu = item.submenu {
                    if submenu !== NSApp.windowsMenu { visit(submenu) }
                    continue
                }
                // What macOS puts where it has nothing to offer.
                if item.action == nil, item.title == "No Document" { continue }
                count += 1
                if item.action.map({ (item.target as? NSObject)?.responds(to: $0) ?? (responder(to: $0, in: window) != nil) }) != true { silent.append("\(menu.title) > \(item.title)") }
            }
        }
        NSApp.mainMenu.map(visit)
        for menu in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
            let titles = menu.items.filter { !$0.isSeparatorItem && !$0.isHidden && !$0.isAlternate }.map(\.title)
            if Set(titles).count != titles.count { check(false, "nothing is twice in the menu \(menu.title): \(titles)") }
        }
        check(silent.isEmpty && count > 30, "every item of the menu bar does something \(what) (\(count) items\(silent.isEmpty ? "" : ", not " + silent.joined(separator: ", ")))")
    }

    func pick(_ title: String, from menu: String, in window: NSWindow) {
        guard let item = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == menu })?.submenu?.item(withTitle: title), let action = item.action,
            let target = responder(to: action, in: window), isEnabled(item, target)
        else { return check(false, "“\(title)” can be picked") }
        NSApp.sendAction(action, to: target, from: item)
        settle(0.2)
    }

    // MARK: Files and workspaces

    func checkFileMenus(_ video: ProjectDocument, _ controller: EditorWindowController, _ window: NSWindow) {
        let library = LibraryModel.shared, files = FileManager.default
        var trashed: [String] = [], shown: [String] = []
        library.discardFile = { url, done in
            trashed.append(url.lastPathComponent)
            done(Result { try files.removeItem(at: url) }.problem)
        }
        Finder.show = { shown += $0.map(\.lastPathComponent) }
        Finder.open = { shown.append($0.lastPathComponent) }
        readTheWindow()

        func names() -> [String] {
            let found = (try? files.contentsOfDirectory(atPath: library.current?.url.path ?? "")) ?? []
            return found.filter { !$0.hasPrefix(".") && !$0.contains("~") }.sorted()
        }
        func listed(_ name: String) -> Element? { find(name + ", ", role: .button, in: window) }
        /// Picks something from the menu of a file in the list.
        @discardableResult
        func file(_ name: String, _ path: String...) -> [String]? {
            guard let row = listed(name) else {
                check(false, "“\(name)” is in the list")
                return nil
            }
            return choose(path, at: row.center, in: window, right: true)
        }
        func isShowing(_ name: String) -> Bool { controller.model.fileURL?.lastPathComponent == name }
        func ink() -> Int { controller.model.project.clips.flatMap(\.strokes).count }

        write(controller.canvas, "e+1", at: SIMD2(330, 260), height: 190)
        let written = ink()
        tap("New sketch", in: window)
        wait { controller.model.isSketch }
        check(controller.model.isSketch && names() == ["Sketch.sketchpad", "Untitled.foolscap"], "the button New Sketch makes and opens a sketch")
        write(controller.canvas, "x2", at: SIMD2(200, 200), height: 150)
        let sketched = ink()

        // One that has been open before, one that is open, and one that has never been opened.
        check(file("Untitled") == ["Open", "Open in New Window", "Rename", "Duplicate", "Move to", "Move Up", "[Move Down]", "Show in Finder", "Move to Trash"], "a right click on a file opens its menu")
        check(file("Sketch")?.prefix(3) == ["[Open]", "[Open in New Window]", "Rename"], "and offers nothing that would do nothing")
        file("Untitled", "Duplicate")
        wait { isShowing("Untitled copy.foolscap") }
        check(isShowing("Untitled copy.foolscap") && ink() == written && names().contains("Untitled copy.foolscap"), "Duplicate copies a video, with what was just written in it")
        file("Sketch", "Duplicate")
        wait { isShowing("Sketch copy.sketchpad") }
        check(isShowing("Sketch copy.sketchpad") && ink() == sketched, "and a sketch")
        file("Sketch copy", "Duplicate")
        wait { isShowing("Sketch copy copy.sketchpad") }
        check(isShowing("Sketch copy copy.sketchpad") && ink() == sketched, "and the one that is open")

        file("Sketch copy copy", "Rename")
        waitForField(in: window)
        check(window.firstResponder is NSText, "Rename lets you type a name")
        type("Knots", in: window)
        pressReturn(in: window)
        wait { isShowing("Knots.sketchpad") }
        check(isShowing("Knots.sketchpad") && names().contains("Knots.sketchpad") && !names().contains("Sketch copy copy.sketchpad"), "Return renames the open file")
        check(window.firstResponder === controller.canvas && window.title == "Knots", "and the keyboard goes back to the canvas")
        check(controller.document?.undoManager??.canUndo == false, "typing a name isn't something to undo in the sketch")
        file("Sketch copy", "Rename")
        waitForField(in: window)
        type("Braids", in: window)
        let canvasMiddle = controller.canvas.convert(NSPoint(x: 500, y: 300), to: nil)
        controller.model.tool = .select
        click(at: canvasMiddle, in: window)
        wait(2) { names().contains("Braids.sketchpad") }
        wait(2) { listed("Braids") != nil }
        if listed("Braids") == nil {
        note("renaming \(library.renamingItem ?? "nothing"), first responder \(String(describing: window.firstResponder)), on disk \(names()), items \(library.items.map(\.name))")
        for e in elements(in: window) where e.frame.maxX < 217 && e.frame.width > 0 { note("  \(e.role) “\(e.label)” \(NSStringFromRect(e.frame))") }
        screenshot(window, "x")
        }
        check(names().contains("Braids.sketchpad") && listed("Braids") != nil && isShowing("Knots.sketchpad"), "clicking somewhere else keeps a name as well, for a file that isn't open")
        controller.model.tool = .pen
        file("Braids", "Rename")
        waitForField(in: window)
        type("Nothing", in: window)
        press(window, "\u{1b}", 53)
        settle(0.2)
        check(names().contains("Braids.sketchpad") && library.renamingItem == nil, "Esc leaves the name alone")

        file("Braids", "Open")
        wait { isShowing("Braids.sketchpad") }
        check(isShowing("Braids.sketchpad"), "Open opens a file")
        listed("Knots").map { click(at: $0.center, in: window) }
        wait { isShowing("Knots.sketchpad") }
        check(isShowing("Knots.sketchpad"), "and so does a click")
        let before = NSApp.windows.filter { $0.isVisible && $0.windowController is EditorWindowController }.count
        file("Braids", "Open in New Window")
        func second() -> NSWindow? { NSApp.windows.first { $0.isVisible && $0.title == "Braids" } }
        wait { second() != nil }
        check(second() != nil && isShowing("Knots.sketchpad") && NSApp.windows.filter { $0.isVisible && $0.windowController is EditorWindowController }.count == before + 1,
              "Open in New Window opens it next to this one")
        file("Braids", "Show in Finder")
        check(shown == ["Braids.sketchpad"], "Show in Finder shows the file (\(shown))")

        // Deleting: open in another window, open here, closed, never opened.
        file("Braids", "Move to Trash")
        wait { trashed.count == 1 && second() == nil }
        check(trashed == ["Braids.sketchpad"] && listed("Braids") == nil && isShowing("Knots.sketchpad"), "Move to Trash deletes a file that is open in another window")
        check(controller.model.toast?.text == "“Braids” is in the Trash", "and says so where you clicked")
        let spare = NSApp.windows.filter { $0.isVisible && $0.windowController is EditorWindowController && $0 !== window }
        note("windows left open: \(spare.map(\.title))")
        spare.forEach { $0.close() }
        settle(0.2)
        file("Knots", "Move to Trash")
        wait { trashed.count == 2 && !isShowing("Knots.sketchpad") }
        check(trashed.last == "Knots.sketchpad" && window.isVisible && controller.model.fileURL != nil && listed("Knots") == nil, "Move to Trash deletes the open file and shows the next (\(window.title))")
        _ = try? library.library.create(Project(kind: .clips), name: "Fresh", in: library.current!.url)
        library.refresh()
        settle(0.2)
        file("Fresh", "Move to Trash")
        wait { trashed.count == 3 }
        check(trashed.last == "Fresh.foolscap" && listed("Fresh") == nil, "and one that was never opened")

        // Another workspace, through its menu.
        func workspaces(_ path: String...) -> [String]? {
            // On a busy Mac it takes a moment until the menu is about the workspace you just switched to.
            wait { find("Workspace: \(library.current?.name ?? "")", in: window) != nil }
            settle(0.2)
            guard let button = find("Workspace: ", in: window) else { return nil }
            return choose(path, at: button.center, in: window, right: false)
        }
        _ = workspaces("New Workspace…")
        answer("Create", typing: "Topology", in: window)
        check(library.current?.name == "Topology" && library.workspaces.count == 2, "New Workspace asks for a name and makes it")
        _ = workspaces("General")
        check(library.current?.name == "General" && listed("Untitled") != nil, "its menu switches workspaces")
        check(file("Untitled")?.contains("Move to") == true, "files can move now")
        let moving = file("Untitled", "Move to", "Topology")
        wait { !names().contains("Untitled.foolscap") && listed("Untitled") == nil }
        let isThere = files.fileExists(atPath: library.root.appendingPathComponent("Topology/Untitled.foolscap").path)
        check(isThere && listed("Untitled") == nil, "Move to moves a file to another workspace (there \(isThere), here \(names()), listed \(listed("Untitled") != nil), menu \(moving ?? []))")
        _ = workspaces("Topology")
        _ = workspaces("Rename “Topology”…")
        answer("Rename", typing: "Knot theory", in: window)
        wait { library.current?.name == "Knot theory" }
        check(library.current?.name == "Knot theory" && names() == ["Untitled.foolscap"], "a workspace can be renamed")
        _ = workspaces("Colour", "Red")
        check(library.current?.tint == 4, "and coloured")
        _ = workspaces("Move Up in This List")
        check(library.workspaces.map(\.name) == ["Knot theory", "General"], "and moved in the list")
        _ = workspaces("Sort By", "Name")
        check(library.order == .name, "the list can be sorted")
        _ = workspaces("Show in Finder")
        check(shown.last == "Knot theory", "and shown in Finder")

        // The only match of a search, while its workspace has more.
        _ = workspaces("General")
        listed("Sketch").map { click(at: $0.center, in: window) }
        wait { isShowing("Sketch.sketchpad") }
        library.query = "sketch"
        settle(0.3)
        let count = names().count
        check(library.items.count == 1, "a search finds one file")
        file("Sketch", "Move to Trash")
        wait { trashed.last == "Sketch.sketchpad" }
        settle(0.2)
        check(trashed.last == "Sketch.sketchpad" && names().count == count - 1 && isShowing("Untitled copy.foolscap"), "deleting the only match shows another file of its workspace, instead of making a new one")
        library.query = ""
        settle(0.2)
        for name in names() where name != "Untitled copy.foolscap" { file(String(name.split(separator: ".")[0]), "Move to Trash"); settle(0.3) }
        file("Untitled copy", "Move to Trash")
        wait { names() == ["Sketch.sketchpad"] }
        check(names() == ["Sketch.sketchpad"] && isShowing("Sketch.sketchpad") && ink() == 0 && window.isVisible, "deleting the last one leaves a new, blank sketch")

        // The same things in the menu bar.
        wait { window.firstResponder === controller.canvas }
        check(window.firstResponder === controller.canvas, "and the keyboard belongs to it")
        checkMenuBar("in a sketch", in: window)
        pick("Duplicate", from: "File", in: window)
        wait { isShowing("Sketch copy.sketchpad") }
        check(isShowing("Sketch copy.sketchpad"), "File > Duplicate")
        pick("Move to Trash", from: "File", in: window)
        wait { trashed.last == "Sketch copy.sketchpad" }
        check(trashed.last == "Sketch copy.sketchpad" && isShowing("Sketch.sketchpad"), "File > Move to Trash")
        tap("New video", in: window)
        wait { !controller.model.isSketch }
        check(!controller.model.isSketch && names().contains("Video.foolscap"), "the button New Video")
        wait { window.firstResponder === controller.canvas }
        checkMenuBar("in a video", in: window)
        screenshot(window, "41-files")

        // And away with the workspace.
        _ = workspaces("Delete “General”…")
        answer("Cancel", in: window)
        check(library.workspaces.count == 2, "deleting a workspace asks first")
        _ = workspaces("Delete “General”…")
        answer("Move to Trash", in: window)
        wait { library.workspaces.count == 1 }
        settle(0.3)
        check(library.workspaces.map(\.name) == ["Knot theory"] && isShowing("Untitled.foolscap") && window.isVisible, "and moves on to the other one")
        check(workspaces()?.contains("[Delete “Knot theory”…]") == true, "the only workspace can't be deleted")
        // Double clicks, first on the open file and then on one that the first of the two clicks opens.
        library.duplicate(controller.model.fileURL!, in: controller)
        wait { isShowing("Untitled copy.foolscap") }
        for (name, new) in [("Untitled copy", "Moves"), ("Untitled", "Links")] {
            if let place = listed(name)?.center {
                click(at: place, in: window)
                click(at: place, in: window, clicks: 2)
            }
            waitForField(in: window)
            check(window.firstResponder is NSText && library.renamingItem?.hasSuffix("/\(name).foolscap") == true, "a double click on \(name) lets you type a new name")
            if new == "Moves" { screenshot(window, "46-renaming") }
            type(new, in: window)
            pressReturn(in: window)
            wait { isShowing(new + ".foolscap") }
            check(isShowing(new + ".foolscap"), "and renames it")
        }
    }

    // MARK: Everything else that can be clicked

    func checkButtons(_ video: ProjectDocument, _ controller: EditorWindowController, _ window: NSWindow) {
        readTheWindow()
        let preferences = Preferences.shared, clips = out.appendingPathComponent("clips")
        var model: EditorModel { controller.model }
        var canvas: CanvasView { controller.canvas }
        var strokes: Int { model.activeClip.strokes.count }
        func clicking(_ label: String, _ what: String, _ done: () -> Bool) {
            guard tap(label, in: window) else { return }
            wait(1.5, until: done)
            check(done(), "“\(label)” \(what)")
        }
        // Clips of an earlier check would give these other names.
        try? FileManager.default.removeItem(at: clips)
        model.useFolder(clips)
        var shown: [String] = []
        Finder.show = { shown += $0.map(\.lastPathComponent) }

        // The tools next to the canvas.
        for (label, tool) in [("Highlighter (H)", Tool.highlighter), ("Shapes", .shape), ("Stroke eraser", .eraser), ("Select (S)", .select), ("Move around", .hand), ("Pen (P)", .pen)] {
            clicking(label, "takes the tool") { model.tool == tool }
        }
        for i in [1, 6, 0] { clicking("\(preferences.name(ofColor: i)) (\(i + 1))", "picks the ink") { model.color == preferences.palette[i] } }
        for (label, width) in [("Fine line", Float(4)), ("Bold line", 12), ("Medium line", 7)] { clicking(label, "sets the width") { model.pen.width == width } }
        if let swatch = find("Yellow (2)", in: window) {
            choose(["Put the Current Ink Here"], at: swatch.center, in: window, right: true)
            check(!preferences.usesOwnColors, "an ink that is in the set already can't be put there again")
            model.color = InkColor(hex: 0x123456)
            settle(0.1)
            choose(["Put the Current Ink Here"], at: swatch.center, in: window, right: true)
            check(preferences.palette[1] == InkColor(hex: 0x123456) && preferences.usesOwnColors, "a right click puts another ink in its place")
        }
        if let sets = find("Colour sets", in: window) {
            choose(["Chalk"], at: sets.center, in: window, right: false)
            check(preferences.colorSetID == "Chalk", "the menu of colour sets switches them")
            choose(["Keep These Colours as a New Set"], at: sets.center, in: window, right: false)
            check(preferences.usesOwnColors && preferences.ownColorSets.count == 2, "and keeps them as a new one")
            choose(["Classic"], at: sets.center, in: window, right: false)
        }
        model.pick(preferences.palette[0])

        // Writing, and what can be done with ink that is selected.
        write(canvas, "e+1", at: SIMD2(330, 260), height: 190)
        settle(0.2)
        let written = strokes
        clicking("Undo", "takes ink back") { strokes < written }
        clicking("Redo", "brings it again") { strokes == written }
        clicking("Select (S)", "is for selecting") { model.tool == .select }
        model.selectAll()
        settle(0.2)
        clicking("Duplicate", "doubles the selected ink") { strokes == written * 2 && model.selection.count == written }
        clicking("Delete", "removes it") { strokes == written && model.selection.isEmpty }
        model.select([model.activeClip.strokes[0].id])
        settle(0.2)
        let first = model.activeClip.strokes[0].id
        clicking("Draw later", "moves it back in the order") { model.activeClip.strokes[1].id == first }
        clicking("Draw earlier", "and forward") { model.activeClip.strokes[0].id == first }
        clicking("Make fixed", "makes it fixed") { model.activeClip.strokes[0].isFixed }
        clicking("Animate", "lets it draw itself") { !model.activeClip.strokes[0].isFixed }
        if let style = find("Style", in: window) {
            choose(["Dashed"], at: style.center, in: window, right: false)
            check(model.selectedStrokes.first?.lineStyle == .dashed, "the menu Style changes the line")
        } else { check(false, "there is a menu Style") }
        clicking("Copy", "copies it") { model.canPaste }
        clicking("Make clip", "moves it to a clip of its own") { model.project.clips.count == 2 && strokes == 1 }

        // Clips: the strip, its menus and the buttons above it.
        func names() -> [String] { model.project.clips.map(\.name) }
        func clip(_ name: String, _ path: String...) -> [String]? {
            guard let card = find(name, in: window) else { check(false, "“\(name)” is in the strip"); return nil }
            return choose(path, at: card.center, in: window, right: true)
        }
        check(names() == ["Clip 1", "Clip 2"], "there are two clips (\(names()))")
        clicking("Clip 1", "shows the clip") { model.activeClip.name == "Clip 1" }
        check(clip("Clip 1") == ["Rename", "Export", "Save Finished Frame as PNG…", "[Move Left]", "Move Right", "[Merge with Previous]", "Delete Clip"], "a right click on a clip opens its menu")
        _ = clip("Clip 1", "Move Right")
        check(names() == ["Clip 2", "Clip 1"], "Move Right")
        _ = clip("Clip 1", "Move Left")
        check(names() == ["Clip 1", "Clip 2"], "Move Left")
        _ = clip("Clip 2", "Rename")
        waitForField(in: window)
        type("Sum", in: window)
        pressReturn(in: window)
        check(names() == ["Clip 1", "Sum"] && window.firstResponder === canvas, "Rename")
        _ = clip("Clip 1", "Export")
        wait(10) { !model.isExporting && shown.isEmpty }
        check(FileManager.default.fileExists(atPath: clips.appendingPathComponent("Clip 1.mov").path), "Export")
        _ = clip("Clip 1", "Show in Finder")
        check(shown == ["Clip 1.mov"], "Show in Finder")
        _ = clip("Sum", "Merge with Previous")
        check(names() == ["Clip 1"] && strokes == written, "Merge with Previous")
        clicking("Clip", "adds a clip") { model.project.clips.count == 2 }
        draw(canvas, [SIMD2(300, 700), SIMD2(900, 720)])
        clicking("Board", "adds a board") { model.project.boards.count == 2 }
        check(clip(model.activeClip.name)?.last == "Delete Clip", "a blank clip can be deleted while there are others")
        _ = clip(model.activeClip.name, "Delete Clip")
        check(model.project.boards.count == 1 && model.toast?.text.contains("deleted") == true, "Delete Clip")
        clicking("Clip 1", "shows the clip") { model.activeClip.name == "Clip 1" }
        clicking("Go to the start", "goes to the start") { model.transport.time == 0 }
        clicking("Play this clip", "plays") { model.transport.isPlaying }
        clicking("Play this clip", "and stops") { !model.transport.isPlaying }
        clicking("Go to the end", "goes to the end") { model.transport.time == nil }
        clicking("Write fixed ink", "turns the pin on") { model.writesFixed }
        clicking("Write fixed ink", "and off") { !model.writesFixed }
        clicking("Export 1 clip", "exports what has changed") { model.isExporting || model.clipsToExport.isEmpty }
        wait(10) { !model.isExporting }
        shown = []
        settle(0.2)
        clicking("Show in Finder", "shows the clips") { shown == ["Clip 1.mov"] }
        if let zoom = find("Zoom, ", in: window) {
            choose(["200%"], at: zoom.center, in: window, right: false)
            check(model.viewInfo.percent == 200, "the menu Zoom zooms")
            choose(["Fit Frame"], at: zoom.center, in: window, right: false)
        }
        screenshot(window, "42-buttons-video")

        // The settings panel.
        clicking("Keep this pen", "keeps the pen") { preferences.pens.count == 1 }
        clicking("Bold line", "sets the width") { model.pen.width == 12 }
        clicking("Saved pen", "takes it again") { model.pen.width == 7 }
        if let pen = find("Saved pen", in: window) {
            choose(["Remove This Pen"], at: pen.center, in: window, right: true)
            check(preferences.pens.isEmpty, "a right click removes a saved pen")
        }
        clicking("Dotted line", "changes the line") { model.pen.lineStyle == .dotted }
        clicking("Solid line", "and back") { model.pen.lineStyle == .solid }
        clicking("Paper", "changes the backdrop") { model.project.backdrop == .paper }
        clicking("Slate", "and back") { model.project.backdrop == .slate }

        // A sketch with pages.
        clicking("New sketch", "opens a sketch") { model.isSketch }
        model.binding(\.paper, "").wrappedValue = .a4
        settle(0.3)
        write(canvas, "e+1", at: SIMD2(200, 200), height: 190)
        settle(0.5)
        let inked = strokes
        func page(_ n: Int, _ path: String...) -> [String]? {
            guard let tile = find("Page \(n)", role: .button, in: window) else { check(false, "page \(n) is in the list"); return nil }
            return choose(path, at: tile.center, in: window, right: true)
        }
        check(page(1) == ["Insert Page Before", "Insert Page After", "Duplicate Page", "[Move Page Earlier]", "[Move Page Later]", "Delete Page"], "a right click on a page opens its menu")
        _ = page(1, "Duplicate Page")
        check(model.project.pages == 2 && strokes == inked * 2, "Duplicate Page")
        _ = page(2, "Insert Page Before")
        check(model.project.pages == 3, "Insert Page Before")
        _ = page(1, "Insert Page After")
        check(model.project.pages == 4, "Insert Page After")
        func inkOn(_ page: Int) -> Int { model.activeClip.strokes.filter { model.project.page(of: $0) == page }.count }
        _ = page(4, "Move Page Earlier")
        check(inkOn(2) == inked && inkOn(3) == 0, "Move Page Earlier")
        _ = page(1, "Move Page Later")
        check(inkOn(1) == inked && inkOn(0) == 0, "Move Page Later")
        _ = page(2, "Delete Page")
        check(model.project.pages == 3 && strokes == inked, "Delete Page")
        clicking("Insert a blank page", "adds a page") { model.project.pages == 4 }
        clicking("Go to the start", "goes to the start") { canvas.currentPage == 0 }
        clicking("Next page", "leafs on") { canvas.currentPage == 1 }
        clicking("Previous page", "leafs back") { canvas.currentPage == 0 }
        clicking("One page at a time", "shows single pages") { preferences.flipsPages }
        clicking("Scroll through the pages", "shows all of them") { !preferences.flipsPages }
        clicking("Go to the end", "goes to the end") { canvas.currentPage > 0 }
        let zoomed = model.viewInfo.percent
        clicking("Zoom in", "zooms in") { model.viewInfo.percent > zoomed }
        clicking("Zoom out", "zooms out") { model.viewInfo.percent <= zoomed }
        clicking("Fit the page", "fits the page") { model.viewInfo.fit == .page }
        if let number = find("Page ", role: .menuButton, in: window) {
            choose(["Delete Page"], at: number.center, in: window, right: false)
            check(model.project.pages == 3, "the page number has the same menu")
        } else { check(false, "the page number is a menu") }
        preferences.straightens = true
        settle(0.2)
        model.tool = .pen
        settle(0.2)
        // The row, with the menu at its end.
        if let row = find("Sensitivity", role: .group, in: window)?.frame { choose(["High"], at: NSPoint(x: row.maxX - 30, y: row.midY), in: window, right: false) }
        check(preferences.sensitivity == .high, "the sensitivity of straightening can be set")
        preferences.straightens = false
        settle(0.2)
        if let place = find("Where to show this", in: window) {
            choose(["In the settings panel"], at: place.center, in: window, right: false)
            check(preferences.mapPlace == .settings, "the pages can move to the other side")
        }
        clicking("Go to the start", "goes to the start") { canvas.currentPage == 0 }
        model.addPictures([plot("plot.png")])
        wait { model.project.pictures.count == 1 && !model.selection.isEmpty }
        settle(0.3)
        clicking("Lock", "locks a picture") { model.project.pictures[0].isLocked }
        model.select([model.project.pictures[0].id])
        settle(0.2)
        clicking("Unlock", "unlocks it") { !model.project.pictures[0].isLocked }
        model.select([model.project.pictures[0].id])
        settle(0.2)
        clicking("Delete", "deletes it") { model.project.pictures.isEmpty }
        screenshot(window, "43-buttons-sketch")

        // The small toolbar, when everything else is hidden.
        model.isFocused = true
        settle(0.3)
        clicking("Eraser (E)", "takes the tool") { model.tool == .eraser }
        clicking("Pen (P)", "takes the tool") { model.tool == .pen }
        clicking("Bring everything back", "brings the panels back") { !model.isFocused }

        // Settings.
        SettingsWindowController.shared.show()
        settle(0.4)
        if let settings = SettingsWindowController.shared.window {
            for (label, done) in [("Sand theme", { preferences.theme == .sand }), ("Plum theme", { preferences.theme == .plum }), ("Slate theme", { preferences.theme == .slate }), ("Teal", { preferences.accent == .teal }),
                                  ("Amber", { preferences.accent == .amber })] as [(String, () -> Bool)] {
                guard tap(label, in: settings) else { continue }
                wait(1, until: done)
                check(done(), "“\(label)” in the settings")
            }
            screenshot(settings, "44-settings")
            tap("Colours", in: settings)
            for (label, done) in [("Vivid", { preferences.colorSetID == "Vivid" }), ("New set", { preferences.usesOwnColors }),
                                  ("Delete This Set", { preferences.colorSetID == "Classic" })] as [(String, () -> Bool)] {
                guard tap(label, in: settings) else { continue }
                wait(1, until: done)
                check(done(), "“\(label)” in the settings")
            }
            screenshot(settings, "44-settings-colours")
            settings.close()
        }
    }
}

extension Harness.Element {
    var center: NSPoint { NSPoint(x: frame.midX, y: frame.midY) }
}

extension Result where Failure == Error {
    var problem: Error? { if case .failure(let error) = self { error } else { nil } }
}
#endif
