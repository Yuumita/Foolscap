import AppKit
import Combine
import FoolscapCore
import SwiftUI

/// Acts on the first click even when another app is in front, so that hopping between a video editor
/// and this window doesn't cost an extra click each time.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A window. It shows one file at a time and can switch to another without closing.
final class EditorWindowController: NSWindowController, NSWindowDelegate {
    private(set) var model: EditorModel
    private(set) var canvas: CanvasView
    private let host: FirstClickHostingView<EditorView>
    private var keyMonitor: Any?
    private var subscriptions: Set<AnyCancellable> = []
    /// Files shown here earlier. Kept open for a while, so that going back is instant and undo still works.
    /// Once closed, by this window or because they were deleted, nothing of them stays behind.
    private var recent: [Shown] = []
    private struct Shown { weak var document: ProjectDocument? }

    init(document: ProjectDocument) {
        model = document.model
        canvas = CanvasView(model: document.model)
        host = FirstClickHostingView(rootView: EditorView(model: model, canvas: canvas))
        host.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1360, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 900, height: 600)
        window.tabbingMode = .disallowed
        window.isRestorable = true
        super.init(window: window)

        window.contentView = host
        window.delegate = self
        window.center()
        shouldCascadeWindows = true
        windowFrameAutosaveName = "Editor"
        paintWindow()
        connect()

        Preferences.shared.$colors.combineLatest(Preferences.shared.$pointer).dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.paintWindow()
                self?.canvas.refreshCursor()
                self?.canvas.setNeedsFrame()
            }.store(in: &themeSubscriptions)

        Preferences.shared.$flipsPages.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.redraw() }.store(in: &themeSubscriptions)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self, event.window === self.window, self.handleKey(event) else { return event }
            return nil
        }
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    private func redraw() {
        canvas.refreshCursor()
        canvas.setNeedsFrame()
    }

    private var themeSubscriptions: Set<AnyCancellable> = []

    private func paintWindow() {
        window?.appearance = NSAppearance(named: Theme.isDark ? .darkAqua : .aqua)
        window?.backgroundColor = NSColor(Preferences.shared.colors.panel)
    }

    /// Ties the window to the file it now shows.
    private func connect() {
        model.window = self
        // Changes that alter the canvas but not the project.
        model.$tool.combineLatest(model.$pen, model.$color).dropFirst().receive(on: RunLoop.main).sink { [weak canvas] _ in
            canvas?.refreshCursor()
            canvas?.setNeedsFrame()
        }.store(in: &subscriptions)
        if let url = model.fileURL { Preferences.shared.lastOpened = url.path }
    }

    /// Switches this window to another file.
    func show(_ next: ProjectDocument) {
        guard let old = document as? ProjectDocument, next !== old else { return }
        canvas.cancelGesture()
        canvas.rememberPlace()
        model.seek(nil)
        model.window = nil
        subscriptions = []
        // On the next turn of the run loop, when an edit made just now has been counted as well.
        DispatchQueue.main.async { if old.hasUnautosavedChanges { old.autosave(withImplicitCancellability: false) { _ in } } }

        next.model.adoptTools(of: model)
        old.removeWindowController(self)
        next.addWindowController(self)
        model = next.model
        canvas = CanvasView(model: model)
        host.rootView = EditorView(model: model, canvas: canvas)
        connect()
        synchronizeWindowTitleWithDocumentName()
        model.refreshStatus()

        recent.removeAll { $0.document == nil || $0.document === next || $0.document === old }
        recent.append(Shown(document: old))
        closeUnseen(keeping: 6)
    }

    /// Files without a window are saved already. Close all but the latest few.
    private func closeUnseen(keeping count: Int) {
        let unseen = recent.compactMap(\.document).filter { $0.windowControllers.isEmpty }
        for document in unseen.filter({ !$0.model.isExporting }).dropLast(count) {
            recent.removeAll { $0.document === document }
            Self.close(document)
        }
        // With the window gone, nobody else comes back for one that is still writing its clips.
        if count == 0 {
            for document in unseen where document.model.isExporting {
                document.model.whenExported = { [weak document] in document.map(Self.close) }
            }
        }
    }

    private static func close(_ document: ProjectDocument) {
        guard document.windowControllers.isEmpty else { return }
        guard document.hasUnautosavedChanges || document.isDocumentEdited else { return document.close() }
        document.autosave(withImplicitCancellability: false) { error in
            // If it couldn't be saved, it stays open rather than losing anything.
            if error == nil, document.windowControllers.isEmpty { document.close() }
        }
    }

    override func windowTitle(forDocumentDisplayName displayName: String) -> String {
        Library.kind(of: URL(fileURLWithPath: displayName)) == nil ? displayName : (displayName as NSString).deletingPathExtension
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { (document as? NSDocument)?.undoManager }

    func windowDidBecomeKey(_ notification: Notification) {
        model.refreshStatus()
        LibraryModel.shared.refresh()
        if let url = model.fileURL { Preferences.shared.lastOpened = url.path }
    }

    func windowDidResignKey(_ notification: Notification) {
        canvas.spaceIsHeld = false
        canvas.rememberPlace()
    }

    func windowWillClose(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        canvas.rememberPlace()
        model.cancelExport()
        closeUnseen(keeping: 0)
    }

    // MARK: Single-key shortcuts
    // One hand holds the pen, so everything common is a single key. These are also easy to assign to
    // a tablet's express keys.

    private func handleKey(_ event: NSEvent) -> Bool {
        if event.type == .keyUp {
            guard event.keyCode == 49, canvas.spaceIsHeld else { return false }
            canvas.spaceIsHeld = false
            return true
        }
        // Leave typing alone.
        if window?.firstResponder is NSText { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control])
        guard modifiers.isEmpty else { return false }
        let shift = event.modifierFlags.contains(.shift)
        let hasSelection = !model.selection.isEmpty

        switch event.keyCode {
        case 48:                                                                   // tab
            model.isFocused.toggle()
            return true
        case 53:                                                                   // escape
            if model.showsShortcuts { model.showsShortcuts = false }
            else if canvas.isBusy { canvas.cancelGesture() }
            else if hasSelection { model.clearSelection() }
            else if model.transport.time != nil { model.seek(nil) }
            else if !model.gaps.isEmpty, !model.isSketch { model.dismissGaps() }
            else if model.isFocused { model.isFocused = false }
            return true
        case 51, 117:                                                              // delete
            if hasSelection { model.deleteSelection() }
            return true
        case 123...126 where hasSelection:                                         // arrows
            let step: Float = shift ? 10 : 1
            switch event.keyCode {
            case 123: canvas.nudgeSelection(dx: -step, dy: 0)
            case 124: canvas.nudgeSelection(dx: step, dy: 0)
            case 125: canvas.nudgeSelection(dx: 0, dy: step)
            default: canvas.nudgeSelection(dx: 0, dy: -step)
            }
            return true
        default: break
        }
        if model.isSketch ? handleSketchKey(event.keyCode, shift: shift) : handleClipKey(event.keyCode, shift: shift) { return true }
        guard let key = event.plainKey else { return false }
        return handleCharacter(key, shift: shift)
    }

    private func handleClipKey(_ code: UInt16, shift: Bool) -> Bool {
        switch code {
        case 49: model.togglePlay(board: shift)                                    // space
        case 36, 76: model.newClip()                                               // return, enter
        case 115: model.seek(0)                                                    // home
        case 119: model.seek(nil)                                                  // end
        case 116: model.stepClip(-1)                                               // page up
        case 121: model.stepClip(1)                                                // page down
        case 123: model.step(-1)
        case 124: model.step(1)
        case 125: model.stepClip(1)
        case 126: model.stepClip(-1)
        default: return false
        }
        return true
    }

    private func handleSketchKey(_ code: UInt16, shift: Bool) -> Bool {
        let step: CGFloat = shift ? 400 : 80
        let paged = model.isPaged
        switch code {
        case 49: canvas.spaceIsHeld = true
        case 115: canvas.goToStart()
        case 119: canvas.goToEnd()
        case 116: paged ? canvas.stepPage(-1) : canvas.scrollScreens(-0.85)
        case 121: paged ? canvas.stepPage(1) : canvas.scrollScreens(0.85)
        case 123: canvas.scrollOrFlip(by: CGPoint(x: step, y: 0))
        case 124: canvas.scrollOrFlip(by: CGPoint(x: -step, y: 0))
        case 125: canvas.scrollOrFlip(by: CGPoint(x: 0, y: -step))
        case 126: canvas.scrollOrFlip(by: CGPoint(x: 0, y: step))
        default: return false
        }
        return true
    }

    private func handleCharacter(_ key: String, shift: Bool) -> Bool {
        switch key {
        case "[", "{": model.adjustWidth(1 / 1.15)
        case "]", "}": model.adjustWidth(1.15)
        // Nobody sees the order in a sketch.
        case ",", "<": if !model.isSketch, !model.selection.isEmpty { model.reorderSelection(shift ? .first : .earlier) }
        case ".", ">": if !model.isSketch, !model.selection.isEmpty { model.reorderSelection(shift ? .last : .later) }
        default:
            let palette = Preferences.shared.palette
            if let n = Int(key), (1...palette.count).contains(n) {
                model.pick(palette[n - 1])
                return true
            }
            guard let command = Preferences.shared.command(for: key), !(command.isForClips && model.isSketch) else { return false }
            run(command, shift: shift)
        }
        return true
    }

    private func run(_ command: Command, shift: Bool) {
        if let shape = command.shape { return model.use(shape) }
        switch command {
        case .pen: model.tool = .pen
        case .highlighter: model.tool = .highlighter
        case .eraser: model.tool = .eraser
        case .select: model.tool = .select
        case .hand: model.tool = .hand
        case .newClip: shift ? model.newBoard() : model.newClip()
        case .split: model.splitAtPlayhead()
        case .fixed: model.toggleFixed()
        case .guides:
            let all = Guides.allCases
            let next = all[(all.firstIndex(of: model.project.guides)! + 1) % all.count]
            model.binding(\.guides, "Change Guides").wrappedValue = next
        case .snap: model.toggleSnapping()
        case .straighten: model.toggleStraightening()
        case .fit: canvas.zoomToFit()
        case .settings: model.showsInspector.toggle()
        case .shortcuts: model.showsShortcuts.toggle()
        default: break
        }
    }

    // MARK: Menu actions

    @objc func exportMain(_ sender: Any?) { model.isSketch ? model.exportPDF() : model.exportChanged() }
    @objc func exportPDF(_ sender: Any?) { model.exportPDF() }
    @objc func exportActiveClip(_ sender: Any?) { model.exportActive() }
    @objc func revealExports(_ sender: Any?) { model.revealExports() }
    @objc func addPicture(_ sender: Any?) { model.choosePictures() }
    @objc func newClip(_ sender: Any?) { model.newClip() }
    @objc func newBoard(_ sender: Any?) { model.newBoard() }
    @objc func splitClip(_ sender: Any?) { model.splitAtPlayhead() }
    @objc func toggleFixedInk(_ sender: Any?) { model.toggleFixed() }
    @objc func mergeClip(_ sender: Any?) { model.mergeWithPrevious(model.activeClipID) }
    @objc func deleteClip(_ sender: Any?) { model.deleteClip(model.activeClipID) }
    @objc func playClip(_ sender: Any?) { model.togglePlay() }
    @objc func playBoard(_ sender: Any?) { model.togglePlay(board: true) }
    @objc func zoomIn(_ sender: Any?) { canvas.zoomBy(1.25) }
    @objc func zoomOut(_ sender: Any?) { canvas.zoomBy(0.8) }
    @objc func zoomToFit(_ sender: Any?) { canvas.zoomToFit() }
    @objc func zoomToActualSize(_ sender: Any?) { canvas.zoomToActualSize() }
    @objc func zoomToWidth(_ sender: Any?) { canvas.zoom(to: .width) }
    @objc func zoomToEverything(_ sender: Any?) { canvas.zoom(to: .everything) }
    @objc func nextPage(_ sender: Any?) { canvas.stepPage(1) }
    @objc func previousPage(_ sender: Any?) { canvas.stepPage(-1) }
    @objc func insertPageAfter(_ sender: Any?) { model.insertPage(at: min(canvas.currentPage + 1, model.project.pages)) }
    @objc func insertPageBefore(_ sender: Any?) { model.insertPage(at: min(canvas.currentPage, model.project.pages)) }
    @objc func duplicatePage(_ sender: Any?) { model.duplicatePage(canvas.currentPage) }
    @objc func movePageEarlier(_ sender: Any?) { model.movePage(canvas.currentPage, to: canvas.currentPage - 1) }
    @objc func movePageLater(_ sender: Any?) { model.movePage(canvas.currentPage, to: canvas.currentPage + 1) }
    @objc func deletePage(_ sender: Any?) { model.deletePage(canvas.currentPage) }
    @objc func toggleFlipping(_ sender: Any?) { Preferences.shared.flipsPages.toggle() }
    @objc func toggleMap(_ sender: Any?) {
        Preferences.shared.mapPlace = Preferences.shared.mapPlace == .hidden ? .library : .hidden
    }
    @objc func toggleInspector(_ sender: Any?) { model.showsInspector.toggle() }
    @objc func toggleLibrary(_ sender: Any?) { Preferences.shared.showsLibrary.toggle() }
    @objc func toggleFocus(_ sender: Any?) { model.isFocused.toggle() }
    @objc func useShape(_ sender: NSMenuItem) { ShapeKind.allCases.indices.contains(sender.tag) ? model.use(ShapeKind.allCases[sender.tag]) : () }
    @objc func toggleSnapping(_ sender: Any?) { model.toggleSnapping() }
    @objc func toggleStraightening(_ sender: Any?) { model.toggleStraightening() }
    @objc func keepAsSymbol(_ sender: Any?) { model.keepAsSymbol() }
    @objc func toggleShortcuts(_ sender: Any?) { model.showsShortcuts.toggle() }
    @objc func trashFile(_ sender: Any?) {
        if let url = model.fileURL { LibraryModel.shared.trash(url, in: self) }
    }
}

extension EditorWindowController: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(exportMain(_:)):
            item.title = model.isSketch ? "Export as PDF…" : "Export Changed Clips"
            return true
        case #selector(exportPDF(_:)):
            item.isHidden = model.isSketch
            return true
        case #selector(exportActiveClip(_:)), #selector(revealExports(_:)), #selector(newClip(_:)), #selector(newBoard(_:)),
             #selector(splitClip(_:)):
            return !model.isSketch
        case #selector(mergeClip(_:)): return !model.isSketch && model.canMerge(model.activeClipID)
        case #selector(deleteClip(_:)): return !model.isSketch && model.canDelete(model.activeClipID)
        case #selector(playClip(_:)): return !model.isSketch && !model.activeClip.strokes.isEmpty
        case #selector(playBoard(_:)): return !model.isSketch && model.activeBoard.clips.contains { !$0.strokes.isEmpty }
        case #selector(toggleFixedInk(_:)):
            let selected = !model.selection.isEmpty
            item.title = selected ? (model.selectionIsFixed ? "Animate Selection" : "Make Selection Fixed") : "Write Fixed Ink"
            item.state = !selected && model.writesFixed ? .on : .off
            return !model.isSketch
        case #selector(addPicture(_:)), #selector(zoomToActualSize(_:)), #selector(zoomToWidth(_:)), #selector(zoomToEverything(_:)): return model.isSketch
        case #selector(toggleFlipping(_:)):
            item.state = Preferences.shared.flipsPages ? .on : .off
            return model.isPaged
        case #selector(nextPage(_:)): return model.isPaged && canvas.currentPage < model.project.pages
        case #selector(previousPage(_:)): return model.isPaged && canvas.currentPage > 0
        case #selector(insertPageAfter(_:)), #selector(insertPageBefore(_:)): return model.isPaged
        case #selector(duplicatePage(_:)), #selector(deletePage(_:)): return model.isPaged && canvas.currentPage < model.project.pages
        case #selector(movePageEarlier(_:)): return model.isPaged && canvas.currentPage > 0 && canvas.currentPage < model.project.pages
        case #selector(movePageLater(_:)): return model.isPaged && canvas.currentPage < model.project.pages - 1
        case #selector(toggleMap(_:)):
            item.title = Preferences.shared.mapPlace == .hidden ? "Show Map and Pages" : "Hide Map and Pages"
            return true
        case #selector(useShape(_:)):
            item.state = model.tool == .shape && ShapeKind.allCases.firstIndex(of: model.shape) == item.tag ? .on : .off
            return true
        case #selector(toggleSnapping(_:)):
            item.state = model.snapsToGuides ? .on : .off
            return true
        case #selector(toggleStraightening(_:)):
            item.state = Preferences.shared.straightens ? .on : .off
            return true
        case #selector(keepAsSymbol(_:)): return !model.selectedStrokes.isEmpty
        case #selector(trashFile(_:)): return model.fileURL != nil
        case #selector(toggleLibrary(_:)):
            item.title = Preferences.shared.showsLibrary ? "Hide Library" : "Show Library"
            return true
        default: return true
        }
    }
}
