import AppKit
import FoolscapCore

/// Starting, quitting, and the menus.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMenu()
        #if DEBUG
        Harness.prepare()
        #endif
        // Long sketches are written in the background, so saving often costs nothing.
        NSDocumentController.shared.autosavingDelay = 8
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate()
        #if DEBUG
        if let folder = Harness.folder {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let harness = Harness(out: folder)
            // A timer, not a dispatched block: the harness spins the run loop and still needs the main queue.
            Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { _ in MainActor.assumeIsolated { harness.run() } }
        }
        #endif
    }

    // Asked only when nothing else was opened or restored.
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { true }
    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        #if DEBUG
        if Harness.folder != nil { return true }
        #endif
        // Once the app is up, because it may have to ask something first.
        DispatchQueue.main.async {
            if LibraryFolder.isWaiting {
                LibraryFolder.welcome(standard: LibraryModel.defaultRoot) { LibraryModel.start(in: $0) }
            }
            LibraryModel.shared.openMostRecent()
        }
        return true
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        if !LibraryFolder.isWaiting { LibraryModel.shared.refresh(elsewhere: true) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        for window in NSApp.windows { (window.windowController as? EditorWindowController)?.canvas.rememberPlace() }
    }

    private var frontWindow: EditorWindowController? {
        // The settings window may be in front, or no window at all while another app is.
        NSApp.mainWindow?.windowController as? EditorWindowController
            ?? NSApp.orderedWindows.lazy.compactMap { $0.windowController as? EditorWindowController }.first
    }

    @objc func newVideo(_ sender: Any?) { LibraryModel.shared.create(.clips, in: frontWindow) }
    @objc func newSketch(_ sender: Any?) { LibraryModel.shared.create(.sketch, in: frontWindow) }
    @objc func newSketchFromPDF(_ sender: Any?) { LibraryModel.shared.chooseSketchPDF(in: frontWindow) }
    @objc func newWorkspace(_ sender: Any?) { WorkspacePrompt.create(in: frontWindow) }
    @objc func addFolder(_ sender: Any?) { WorkspacePrompt.link(in: frontWindow) }
    @objc func showSettings(_ sender: Any?) { SettingsWindowController.shared.show() }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    private func makeMenu() -> NSMenu {
        let bar = NSMenu()

        func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let holder = NSMenuItem()
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            holder.submenu = menu
            bar.addItem(holder)
            return menu
        }
        func item(_ title: String, _ action: Selector?, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            return item
        }
        let line = { NSMenuItem.separator() }

        _ = menu("Foolscap", [
            item("About Foolscap", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            line(),
            item("Settings…", #selector(showSettings(_:)), ","),
            line(),
            item("Hide Foolscap", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            line(),
            item("Quit Foolscap", #selector(NSApplication.terminate(_:)), "q"),
        ])

        let recent = item("Open Recent", nil)
        let recentMenu = NSMenu(title: "Open Recent")
        recentMenu.addItem(item("Clear Menu", #selector(NSDocumentController.clearRecentDocuments(_:))))
        // How a menu made in code tells AppKit to list recent files in it. There is no public way, so if this
        // ever goes away, only the list does.
        let setName = NSSelectorFromString("_setMenuName:")
        if recentMenu.responds(to: setName) { recentMenu.perform(setName, with: "NSRecentDocumentsMenu") }
        recent.submenu = recentMenu
        let earlier = item("Earlier Versions", nil)
        let earlierMenu = NSMenu(title: "Earlier Versions")
        EarlierVersions.shared.window = { [weak self] in self?.frontWindow }
        earlierMenu.delegate = EarlierVersions.shared
        earlier.submenu = earlierMenu
        _ = menu("File", [
            item("New Video", #selector(newVideo(_:)), "n"),
            item("New Sketch", #selector(newSketch(_:)), "n", [.command, .shift]),
            item("New Sketch from PDF…", #selector(newSketchFromPDF(_:))),
            item("New Workspace…", #selector(newWorkspace(_:)), "n", [.command, .option]),
            item("Add Folder as Workspace…", #selector(addFolder(_:))),
            line(),
            item("Open…", #selector(NSDocumentController.openDocument(_:)), "o"),
            recent,
            line(),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
            item("Save…", #selector(NSDocument.save(_:)), "s"),
            // The document's own command. macOS adds one if it finds none, and then there would be two.
            item("Duplicate", #selector(NSDocument.duplicate(_:)), "s", [.command, .shift]),
            item("Rename…", #selector(NSDocument.rename(_:))),
            item("Move To…", #selector(NSDocument.move(_:))),
            earlier,
            item("Move to Trash", #selector(EditorWindowController.trashFile(_:))),
            line(),
            item("Export Changed Clips", #selector(EditorWindowController.exportMain(_:)), "e"),
            item("Export This Clip", #selector(EditorWindowController.exportActiveClip(_:)), "e", [.command, .shift]),
            item("Export Boards as PDF…", #selector(EditorWindowController.exportPDF(_:)), "e", [.command, .option]),
            item("Show Exports in Finder", #selector(EditorWindowController.revealExports(_:)), "r", [.command, .shift]),
        ])

        _ = menu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            line(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Duplicate Ink", #selector(CanvasView.duplicateInk(_:)), "d"),
            item("Delete", #selector(NSText.delete(_:))),
            item("Select All", #selector(NSResponder.selectAll(_:)), "a"),
            line(),
            item("Keep as Symbol", #selector(EditorWindowController.keepAsSymbol(_:))),
            item("Add Picture or PDF…", #selector(EditorWindowController.addPicture(_:)), "i", [.command, .shift]),
        ])

        _ = menu("Shape", ShapeKind.allCases.enumerated().flatMap { i, shape in
            let entry = item(shape.title.capitalized.replacingOccurrences(of: " Of A ", with: " of a ").replacingOccurrences(of: " In ", with: " in "), #selector(EditorWindowController.useShape(_:)))
            entry.tag = i
            // In fives, as in the settings panel.
            return i > 0 && i % 5 == 0 ? [line(), entry] : [entry]
        } + [line(), item("Snap to Guides", #selector(EditorWindowController.toggleSnapping(_:))),
              item("Straighten What I Draw", #selector(EditorWindowController.toggleStraightening(_:)))])

        _ = menu("Clip", [
            item("New Clip", #selector(EditorWindowController.newClip(_:)), "k"),
            item("New Board", #selector(EditorWindowController.newBoard(_:)), "k", [.command, .shift]),
            line(),
            item("Write Fixed Ink", #selector(EditorWindowController.toggleFixedInk(_:))),
            item("Split at Playhead", #selector(EditorWindowController.splitClip(_:))),
            item("Merge with Previous", #selector(EditorWindowController.mergeClip(_:))),
            item("Delete Clip", #selector(EditorWindowController.deleteClip(_:))),
            line(),
            item("Play Clip", #selector(EditorWindowController.playClip(_:)), "p"),
            item("Play Board", #selector(EditorWindowController.playBoard(_:)), "p", [.command, .shift]),
        ])

        _ = menu("Page", [
            item("Previous Page (Page Up)", #selector(EditorWindowController.previousPage(_:))),
            item("Next Page (Page Down)", #selector(EditorWindowController.nextPage(_:))),
            line(),
            item("Insert Page After", #selector(EditorWindowController.insertPageAfter(_:)), "\r"),
            item("Insert Page Before", #selector(EditorWindowController.insertPageBefore(_:)), "\r", [.command, .shift]),
            item("Duplicate Page", #selector(EditorWindowController.duplicatePage(_:))),
            line(),
            item("Move Page Earlier", #selector(EditorWindowController.movePageEarlier(_:))),
            item("Move Page Later", #selector(EditorWindowController.movePageLater(_:))),
            line(),
            item("Delete Page", #selector(EditorWindowController.deletePage(_:))),
            line(),
            item("One Page at a Time", #selector(EditorWindowController.toggleFlipping(_:))),
        ])

        _ = menu("View", [
            item("Zoom In", #selector(EditorWindowController.zoomIn(_:)), "="),
            item("Zoom Out", #selector(EditorWindowController.zoomOut(_:)), "-"),
            item("Fit to Screen", #selector(EditorWindowController.zoomToFit(_:)), "0"),
            item("Actual Size", #selector(EditorWindowController.zoomToActualSize(_:)), "1"),
            item("Fit Width", #selector(EditorWindowController.zoomToWidth(_:)), "2"),
            item("Fit Everything", #selector(EditorWindowController.zoomToEverything(_:)), "3"),
            line(),
            item("Hide Library", #selector(EditorWindowController.toggleLibrary(_:)), "l"),
            item("Hide Map and Pages", #selector(EditorWindowController.toggleMap(_:))),
            item("Settings Panel", #selector(EditorWindowController.toggleInspector(_:)), "i"),
            item("Canvas Only (Tab)", #selector(EditorWindowController.toggleFocus(_:))),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])

        NSApp.windowsMenu = menu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:))),
        ])
        NSApp.helpMenu = menu("Help", [
            item("Keyboard Shortcuts", #selector(EditorWindowController.toggleShortcuts(_:)), "/")
        ])
        return bar
    }
}
