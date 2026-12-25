import AppKit
import CryptoKit
import FoolscapCore
import SwiftUI
import UniformTypeIdentifiers

enum Tool: String, CaseIterable {
    case pen, highlighter, shape, eraser, select, hand
}

/// Where the canvas is looking. Only the bar under a sketch shows it, so only that redraws.
final class ViewInfo: ObservableObject {
    @Published var percent = 100
    @Published var fit: CanvasView.Fit?
    @Published var page: Int?
    @Published var pageCount = 1
    /// There is ink, but none of it is on screen.
    @Published var isLost = false
}

/// Live feedback that the tablet and its pressure are getting through. Separate from the model so
/// that it never makes the rest of the window redraw while you write.
final class PenMonitor: ObservableObject {
    @Published var isTablet = false
    /// Moves the bar that shows the pressure. Not published: laying out the settings panel again for
    /// every sample took longer than drawing the ink.
    var showPressure: (Float) -> Void = { _ in }
    private var shown: (pressure: Float, time: TimeInterval) = (0, 0)

    /// Ten times a second is plenty. Without a time it shows at once.
    func feel(_ pressure: Float, at time: TimeInterval?) {
        if let time, abs(time - shown.time) < 0.1 || abs(pressure - shown.pressure) < 0.04 { return }
        guard pressure != shown.pressure else { return }
        shown = (pressure, time ?? 0)
        showPressure(pressure)
    }
}

/// The playhead. Kept apart from the project so that only the views showing time redraw during playback.
final class Transport: ObservableObject {
    /// nil = not looking at a moment in time: the whole clip is visible and new ink goes to its end.
    @Published var time: Double?
    @Published var isPlaying = false
    /// Carry on into the following clips on the board.
    var playsBoard = false
}

struct Toast: Equatable {
    var id = UUID()
    var text: String
    var isProblem = false
}

enum ClipStatus: Equatable {
    case empty
    case changed
    case waiting
    case rendering(Double)
    case ready(URL)
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .waiting, .rendering: true
        default: false
        }
    }
}

final class EditorModel: ObservableObject {
    // MARK: State

    /// The panels around a sketch show nothing of its ink, so they aren't told when only that has changed.
    /// Working them out again after every stroke took ten times as long as drawing it.
    private(set) var project = Project() {
        willSet { if !isSketch || !newValue.differsOnlyInInk(from: project) { objectWillChange.send() } }
    }
    @Published private(set) var activeClipID: UUID
    @Published private(set) var selection: Set<UUID> = []
    /// Nothing outside the canvas shows them.
    private(set) var gaps: [Gap] = []
    @Published private(set) var status: [UUID: ClipStatus] = [:]
    @Published private(set) var thumbnails: [UUID: CGImage] = [:]
    @Published var tool: Tool = .pen { didSet { if tool != .select { clearSelection() } } }
    @Published var shape: ShapeKind { didSet { UserDefaults.standard.set(shape.rawValue, forKey: "shape") } }
    @Published var shapeOptions: ShapeOptions { didSet { Preferences.write(shapeOptions, "shapeOptions") } }
    @Published var graph: Graph { didSet { Preferences.write(graph, "graph") } }
    /// The ends of shapes jump to the guides. ⌘ does the opposite while you drag.
    @Published var snapsToGuides: Bool { didSet { UserDefaults.standard.set(snapsToGuides, forKey: "snaps") } }
    @Published var color: InkColor { didSet { Preferences.write(hiddenInk ?? color, "color") } }
    /// The ink you picked, while it can't be seen on this file's backdrop and another stands in for it.
    private var hiddenInk: InkColor?
    @Published var pen: PenStyle { didSet { Preferences.write(pen, "pen") } }
    @Published var dimsOtherClips: Bool { didSet { UserDefaults.standard.set(dimsOtherClips, forKey: "dims") } }
    @Published var showsInspector: Bool { didSet { UserDefaults.standard.set(showsInspector, forKey: "inspector") } }
    @Published var showsShortcuts = false
    /// New ink is there from the clip's first frame, instead of drawing itself.
    @Published var writesFixed = false { didSet { if writesFixed != oldValue { invalidateCanvas() } } }
    /// Only the canvas, nothing around it.
    @Published var isFocused = false
    @Published var fileURL: URL?
    @Published var renamingClip: UUID?
    @Published var toast: Toast?

    let transport = Transport()
    let penMonitor = PenMonitor()
    let viewInfo = ViewInfo()
    let overview = Overview()
    let renderer: InkRenderer?

    /// Goes up whenever the canvas might look different.
    private(set) var revision = 0
    /// Where ink came or went, if nothing else happened between two revisions. The canvas forgets it once it has drawn that.
    var touched: (from: Int, to: Int, area: CGRect, gone: Set<UUID>)?
    /// Tells the canvas to redraw.
    var canvasNeedsDisplay: () -> Void = {}
    var focusCanvas: () -> Void = {}
    /// Tells the map that something it shows has changed.
    var mapNeedsUpdate: () -> Void = {}
    /// The part of the canvas on screen.
    var visibleArea: () -> CGRect = { .null }
    /// The window showing this file, if any.
    weak var window: EditorWindowController?

    weak var undoManager: UndoManager?
    var documentName: () -> String = { "Untitled" }
    var markEdited: () -> Void = {}

    static let palette: [(name: String, color: InkColor)] = [
        ("White", InkColor(hex: 0xFFFFFF)), ("Yellow", InkColor(hex: 0xFFD65C)),
        ("Orange", InkColor(hex: 0xFF9D4D)), ("Red", InkColor(hex: 0xFF6666)),
        ("Pink", InkColor(hex: 0xF492D9)), ("Violet", InkColor(hex: 0xB49BFF)),
        ("Blue", InkColor(hex: 0x66B8FF)), ("Green", InkColor(hex: 0x74DD8F)),
        ("Black", InkColor(hex: 0x15171A)),
    ]

    init() {
        let project = Project()
        self.project = project
        activeClipID = project.clips[0].id
        color = Preferences.read("color") ?? Self.palette[0].color
        pen = Preferences.read("pen") ?? PenStyle()
        let defaults = UserDefaults.standard
        shape = defaults.string(forKey: "shape").flatMap(ShapeKind.init) ?? .arrow
        shapeOptions = Preferences.read("shapeOptions") ?? ShapeOptions()
        graph = Preferences.read("graph") ?? Graph()
        snapsToGuides = defaults.bool(forKey: "snaps")
        dimsOtherClips = defaults.object(forKey: "dims") as? Bool ?? true
        showsInspector = defaults.object(forKey: "inspector") as? Bool ?? true
        renderer = Self.sharedRenderer
        refreshStatus()
    }

    /// One GPU pipeline for every window.
    static let sharedRenderer: InkRenderer? = try? InkRenderer.make()

    var isSketch: Bool { project.kind == .sketch }

    /// Carries on with the same pen when another file takes over the window.
    func adoptTools(of other: EditorModel) {
        tool = other.tool
        shape = other.shape
        shapeOptions = other.shapeOptions
        graph = other.graph
        snapsToGuides = other.snapsToGuides
        hiddenInk = other.hiddenInk
        color = other.color
        keepInkVisible()
        pen = other.pen
        showsInspector = other.showsInspector
        dimsOtherClips = other.dimsOtherClips
        isFocused = other.isFocused
        penMonitor.isTablet = other.penMonitor.isTablet
    }

    func load(_ project: Project) {
        self.project = project
        activeClipID = project.clips.last!.id
        selection = []
        gaps = []
        transport.isPlaying = false
        transport.time = nil
        thumbnails = [:]
        projectChanged()
        refreshAllThumbnails()
        keepInkVisible()
    }

    var activeClip: Clip { project.clip(activeClipID) ?? project.clips[0] }
    var activeBoard: Board { project.board(containing: activeClipID) ?? project.boards[0] }

    // MARK: Undoable changes

    private struct Snapshot {
        var project: Project
        var activeClipID: UUID
        var gaps: [Gap]
    }

    private var lastCoalescingKey: String?
    private var lastCoalescingTime = Date.distantPast

    /// Every edit goes through here. Strokes are immutable and shared, so a whole-project snapshot
    /// costs almost nothing and undo can't get out of step.
    /// Changes with the same `coalescing` key in quick succession (a slider drag) undo as one.
    func change(_ name: String, coalescing key: String? = nil, _ body: (inout Project, inout [Gap]) -> Void) {
        let before = Snapshot(project: project, activeClipID: activeClipID, gaps: gaps)
        var after = before
        body(&after.project, &after.gaps)
        let isRepaged = after.project.pageSize != before.project.pageSize
        if isPaged || isRepaged {
            if isRepaged { after.project.pageCount = 1 }
            // A page you have written on stays, even if you rub it all out again.
            after.project.pageCount = after.project.pages
        }
        guard after.project != before.project || after.gaps != before.gaps else { return }

        let continues = key != nil && key == lastCoalescingKey && Date().timeIntervalSince(lastCoalescingTime) < 1
        lastCoalescingKey = key
        lastCoalescingTime = Date()
        if !continues { registerUndo(before, name) }
        // The undo manager marks the file as changed too, but only once the current event is over. Saying
        // so right away means that nothing can slip through between an edit and a save or a quit.
        markEdited()
        project = after.project
        gaps = after.gaps
        projectChanged()
    }

    private func registerUndo(_ snapshot: Snapshot, _ name: String) {
        limitUndo()
        undoManager?.registerUndo(withTarget: self) { model in
            let current = Snapshot(project: model.project, activeClipID: model.activeClipID, gaps: model.gaps)
            model.registerUndo(current, name)
            model.restore(snapshot)
        }
        undoManager?.setActionName(name)
    }

    /// Every step holds on to a list of all strokes. In a short project that is nothing, but thousands of
    /// steps in a sketch with thousands of strokes would add up to more than the ink itself.
    private func limitUndo() {
        guard let undoManager, !undoManager.isUndoing, !undoManager.isRedoing else { return }
        let strokes = project.boards.reduce(0) { $0 + $1.clips.reduce(0) { $0 + $1.strokes.count } }
        let steps = min(2000, max(200, Self.mostUndoBytes / (8 * max(1, strokes))))
        if undoManager.levelsOfUndo != steps { undoManager.levelsOfUndo = steps }
    }
    private static let mostUndoBytes = 48 << 20

    private func restore(_ snapshot: Snapshot) {
        var restored = snapshot.project
        // Files on disk aren't undone, so neither is what we know about them.
        restored.exports = project.exports
        restored.exportFolder = project.exportFolder
        project = restored
        gaps = snapshot.gaps
        selection = []
        lastCoalescingKey = nil
        transport.isPlaying = false
        transport.time = nil
        activeClipID = project.clip(snapshot.activeClipID) != nil ? snapshot.activeClipID : project.clips[0].id
        markEdited()
        projectChanged()
    }

    private func projectChanged() {
        if project.clip(activeClipID) == nil { activeClipID = project.clips[0].id }
        refreshStatus()
        scheduleThumbnails()
        invalidateCanvas()
    }

    func invalidateCanvas() {
        revision += 1
        canvasNeedsDisplay()
    }

    /// Makes a change that only adds or removes the ink in one area, and says so.
    private func touching(_ area: CGRect, gone: Set<UUID> = [], _ change: () -> Void) {
        let before = revision
        change()
        guard revision == before + 1 else { return }
        if let last = touched, last.to == before {
            touched = (last.from, revision, last.area.union(area), last.gone.union(gone))
        } else {
            touched = (before, revision, area, gone)
        }
    }

    func say(_ text: String, problem: Bool = false) {
        toast = Toast(text: text, isProblem: problem)
    }

    // MARK: Timing

    private var timingCache: (strokes: [UUID], pacing: Pacing, fixed: Double?, timing: ClipTiming)?

    /// The active clip's timing, recomputed only when something that affects it changed.
    var activeTiming: ClipTiming {
        let clip = activeClip
        let ids = clip.strokes.map(\.id)
        if let c = timingCache, c.strokes == ids, c.pacing == project.pacing, c.fixed == clip.fixedDuration {
            return c.timing
        }
        let timing = ClipTiming(strokes: clip.strokes, pacing: project.pacing, fixedDuration: clip.fixedDuration)
        timingCache = (ids, project.pacing, clip.fixedDuration, timing)
        return timing
    }

    private var performanceCache: (revision: Int, performance: ClipPerformance)?

    /// The active clip as it plays, and as it will be exported.
    var activePerformance: ClipPerformance {
        if let c = performanceCache, c.revision == revision { return c.performance }
        let includeEarlier = project.export.includeEarlier || transport.playsBoard
        let performance = ClipPerformance(project: project, clipID: activeClipID, includeEarlier: includeEarlier)
            ?? ClipPerformance(before: [], strokes: [], timing: activeTiming)
        performanceCache = (revision, performance)
        return performance
    }

    private var durationCache: [UUID: (clip: Clip, pacing: Pacing, duration: Double)] = [:]

    func duration(of clip: Clip) -> Double {
        if let c = durationCache[clip.id], c.clip == clip, c.pacing == project.pacing { return c.duration }
        let d = ClipTiming(strokes: clip.strokes, pacing: project.pacing, fixedDuration: clip.fixedDuration).duration
        durationCache[clip.id] = (clip, project.pacing, d)
        return d
    }

    // MARK: Transport

    func togglePlay(board: Bool = false) {
        guard !isSketch else { return }
        if transport.isPlaying {
            transport.isPlaying = false
            invalidateCanvas()
            return
        }
        if board, let first = activeBoard.clips.first(where: { !$0.strokes.isEmpty }) {
            activate(first.id)
            transport.time = 0
        }
        guard !activeClip.strokes.isEmpty else { return }
        clearSelection()
        transport.playsBoard = board
        if transport.time == nil || transport.time! >= activeTiming.duration - 0.01 { transport.time = 0 }
        transport.isPlaying = true
        invalidateCanvas()
    }

    func seek(_ time: Double?) {
        guard !isSketch else { return }
        transport.isPlaying = false
        let duration = activeTiming.duration
        transport.time = time.flatMap { $0 >= duration - 0.0005 ? nil : max(0, $0) }
        invalidateCanvas()
    }

    /// Jumps between stroke boundaries.
    func step(_ direction: Int) {
        guard !isSketch else { return }
        let timing = activeTiming
        guard !timing.entries.isEmpty else { return }
        let now = transport.time ?? timing.duration
        let stops = [0] + timing.entries.map(\.end)
        let next = direction > 0 ? stops.first { $0 > now + 0.0005 } : stops.last { $0 < now - 0.0005 }
        seek(next ?? (direction > 0 ? nil : 0))
    }

    /// Called once per display frame while playing.
    func advance(by seconds: Double) {
        guard transport.isPlaying, let time = transport.time else { return }
        let next = time + seconds
        if next < activeTiming.duration {
            transport.time = next
            return
        }
        if transport.playsBoard {
            let clips = activeBoard.clips
            if let i = clips.firstIndex(where: { $0.id == activeClipID }),
                let following = clips[(i + 1)...].first(where: { !$0.strokes.isEmpty })
            {
                activeClipID = following.id
                transport.time = 0
                invalidateCanvas()
                return
            }
        }
        transport.isPlaying = false
        transport.time = nil
        invalidateCanvas()
    }

    /// Where new ink goes in the drawing order: right at the playhead, or nil for the end of the clip.
    var insertionIndex: Int? {
        guard let time = transport.time, !transport.isPlaying else { return nil }
        let begun = activeTiming.entries.filter { $0.start < time - 0.0005 }.count
        return begun >= activeClip.strokes.count ? nil : begun
    }

    // MARK: Ink

    func commit(_ stroke: Stroke) { commit([stroke]) }

    /// Puts down what was written, and then straightens it if it was meant to be a line or a simple shape.
    /// That is a step of its own, so that undoing once brings back the stroke as it was drawn.
    /// - Parameter unit: how many canvas units a point on the screen is.
    func write(_ stroke: Stroke, unit: Float) {
        let neat = Preferences.shared.straightens ? Straighten.straightened(stroke, unit: unit, sensitivity: Preferences.shared.sensitivity) : nil
        let landed = commit([stroke])
        guard let neat, let landed, let drawn = project.clip(landed.clipID)?.strokes[landed.index] else { return }
        // Everything that happens in one event would be undone together. macOS closes the new group, as it would have the first.
        if let undoManager, undoManager.groupsByEvent, undoManager.groupingLevel == 1 {
            undoManager.endUndoGrouping()
            undoManager.beginUndoGrouping()
        }
        let new = landing(neat)
        touching(drawn.bounds.union(new.bounds)) {
            change("Straighten") { project, gaps in
                project.updateClip(landed.clipID) { $0.strokes[landed.index] = new }
                gaps.rename([drawn.id: new.id])
            }
        }
        if transport.time != nil { follow(landed.index) }
        let shown = UserDefaults.standard.integer(forKey: Self.straightenHints)
        if shown < 3 {
            UserDefaults.standard.set(shown + 1, forKey: Self.straightenHints)
            say("Straightened. ⌘Z brings back your own stroke. Sensitivity and off switch are under Pen.")
        }
    }
    static let straightenHints = "straightenHints"

    /// A stroke the way this file keeps it.
    private func landing(_ stroke: Stroke) -> Stroke { isSketch ? stroke.settled() : writesFixed ? stroke.fixed(true) : stroke }

    /// Keeps the playhead behind a new stroke so the next one follows it.
    private func follow(_ index: Int) {
        guard index < activeTiming.entries.count else { return }
        let end = activeTiming.entries[index].end
        transport.time = end + min(0.001, max(0, activeTiming.duration - end) / 2)
        invalidateCanvas()
    }

    /// Several strokes at once make one undo step, like the shaft and head of an arrow.
    /// - Returns: where the last one ended up.
    @discardableResult
    func commit(_ strokes: [Stroke], name: String = "Write") -> (clipID: UUID, index: Int, filledGap: Bool)? {
        let strokes = strokes.map(landing)
        // Fixed ink has no place in time.
        let index = writesFixed ? nil : insertionIndex
        var landed: (clipID: UUID, index: Int, filledGap: Bool)?
        touching(strokes.reduce(CGRect.null) { $0.union($1.bounds) }) {
            change(name) {
                for stroke in strokes {
                    if let last = landed, index != nil || last.filledGap {
                        landed = $0.insertStroke(stroke, into: last.clipID, at: last.index + 1, gaps: &$1)
                    } else {
                        landed = $0.insertStroke(stroke, into: activeClipID, at: index, gaps: &$1)
                    }
                }
            }
        }
        if index != nil, let landed { follow(landed.index) }
        return landed
    }

    func erase(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let area = activeBoard.clips.reduce(CGRect.null) { $1.strokes.reduce($0) { ids.contains($1.id) ? $0.union($1.bounds) : $0 } }
        touching(area, gone: ids) { change("Erase") { $0.eraseStrokes(ids, gaps: &$1) } }
        if !selection.isDisjoint(with: ids) { selection.subtract(ids) }
        if let time = transport.time, time >= activeTiming.duration { transport.time = nil }
    }

    func dismissGaps() {
        guard !gaps.isEmpty else { return }
        gaps = []
        invalidateCanvas()
    }

    // MARK: Selection

    func select(_ ids: Set<UUID>, adding: Bool = false) {
        selection = adding ? selection.symmetricDifference(ids) : ids
        invalidateCanvas()
    }

    func clearSelection() {
        guard !selection.isEmpty else { return }
        selection = []
        invalidateCanvas()
    }

    /// Locked pictures are part of the paper.
    func selectAll(where isIncluded: (Stroke) -> Bool = { _ in true }, pictures: [PlacedPicture] = []) {
        tool = .select
        select(Set(activeClip.strokes.filter(isIncluded).map(\.id) + pictures.filter { !$0.isLocked }.map(\.id)))
    }

    var selectedStrokes: [Stroke] {
        selection.isEmpty ? [] : activeBoard.clips.flatMap(\.strokes).filter { selection.contains($0.id) }
    }

    var selectedPictures: [PlacedPicture] { selection.isEmpty ? [] : project.pictures.filter { selection.contains($0.id) } }

    private func editSelection(_ name: String, coalescing key: String? = nil, _ edit: (Stroke) -> Stroke) {
        guard !selection.isEmpty else { return }
        var renamed: [UUID: UUID] = [:]
        change(name, coalescing: key) {
            renamed = $0.replaceStrokes(selection, edit)
            $1.rename(renamed)
        }
        selection = Set(selection.map { renamed[$0] ?? $0 })
        invalidateCanvas()
    }

    func transformSelection(_ transform: InkTransform, coalescing key: String? = nil) {
        guard transform != .identity, !selection.isEmpty else { return }
        guard !selectionIsLocked else { return say("This is locked. Unlock it to move it.") }
        var renamed: [UUID: UUID] = [:]
        change(transform.scale == 1 ? "Move" : "Resize", coalescing: key) { project, gaps in
            renamed = project.replaceStrokes(selection) { stroke in stroke.transformed(transform) }
            gaps.rename(renamed)
            for i in project.pictures.indices where selection.contains(project.pictures[i].id) {
                project.pictures[i] = project.pictures[i].transformed(transform)
            }
        }
        selection = Set(selection.map { renamed[$0] ?? $0 })
        invalidateCanvas()
    }

    /// Picks an ink colour, and applies it to the selection if there is one.
    func pick(_ color: InkColor, coalescing key: String? = nil) {
        hiddenInk = nil
        self.color = color
        if !selection.isEmpty { editSelection("Change Colour", coalescing: key) { $0.recolored(color) } }
        if tool == .eraser || tool == .hand { tool = .pen }
    }

    func restyleSelection(_ style: LineStyle) { editSelection("Change Line") { $0.restyled(style) } }

    /// Thinner or thicker, for the selection or else for the tool in hand.
    func adjustWidth(_ factor: Float) {
        if !selection.isEmpty {
            editSelection("Change Thickness", coalescing: "thickness") { $0.resized(width: max(1, min(160, $0.width * factor))) }
            return
        }
        switch tool {
        case .highlighter: pen.highlighterWidth = max(16, min(110, pen.highlighterWidth * factor))
        case .eraser: pen.eraserRadius = max(3, min(60, pen.eraserRadius * factor))
        default: pen.width = max(1.5, min(30, pen.width * factor))
        }
    }

    // MARK: Saved pens

    func savePen() {
        let preferences = Preferences.shared
        guard preferences.pens.count < Preferences.mostPens else {
            say("There is room for \(Preferences.mostPens) pens. Right-click one to remove it.")
            return
        }
        preferences.pens.append(SavedPen(isHighlighter: tool == .highlighter, style: pen, color: color))
    }

    func use(_ saved: SavedPen) {
        let eraser = pen.eraserRadius
        pen = saved.style
        pen.eraserRadius = eraser
        clearSelection()
        hiddenInk = nil
        color = saved.color
        tool = saved.isHighlighter ? .highlighter : .pen
    }

    func isUsing(_ saved: SavedPen) -> Bool {
        var style = saved.style
        style.eraserRadius = pen.eraserRadius
        // Only the width that this pen writes with matters.
        if saved.isHighlighter { style.width = pen.width } else { style.highlighterWidth = pen.highlighterWidth }
        return style == pen && saved.color == color && tool == (saved.isHighlighter ? .highlighter : .pen)
    }

    // MARK: Canvas appearance

    func setBackdrop(_ backdrop: Backdrop) {
        change("Change Backdrop") { project, _ in
            project.setBackdrop(backdrop, custom: nil, colors: Preferences.shared.palette)
        }
        keepInkVisible()
    }

    func setBackdrop(_ color: InkColor) {
        change("Change Backdrop", coalescing: "backdrop") { project, _ in
            project.setBackdrop(project.backdrop, custom: color, colors: Preferences.shared.palette)
        }
        keepInkVisible()
    }

    /// White ink on white paper, or black on black, would look as if the pen had stopped working. The ink
    /// you picked comes back as soon as it can be seen again.
    func keepInkVisible() {
        let paper = project.backdropColor, wanted = hiddenInk ?? color
        hiddenInk = wanted.isLost(on: paper) ? wanted : nil
        let next = hiddenInk == nil ? wanted : .neutral(on: paper, from: Preferences.shared.palette)
        if next != color { color = next }
    }

    // MARK: Pages

    var isPaged: Bool { isSketch && project.pageSize != nil }

    private func changePages(_ name: String, show page: Int, _ body: (inout Project) -> Void) {
        guard isPaged else { return }
        clearSelection()
        change(name) { project, gaps in
            body(&project)
            gaps = []
        }
        window?.canvas.goToPage(page)
    }

    func insertPage(at index: Int) { changePages("Insert Page", show: index) { $0.insertPage(at: index) } }
    func duplicatePage(_ index: Int) { changePages("Duplicate Page", show: index + 1) { $0.duplicatePage(index) } }
    func movePage(_ index: Int, to target: Int) {
        let target = max(0, min(project.pages - 1, target))
        changePages("Move Page", show: target) { $0.movePage(index, to: target) }
    }

    func deletePage(_ index: Int) {
        let count = project.pages
        guard isPaged, index < count else { return }
        changePages("Delete Page", show: min(index, max(0, count - 2))) { $0.removePage(index) }
        say(count == 1 ? "Page cleared. ⌘Z brings it back." : "Page \(index + 1) deleted. ⌘Z brings it back.")
    }

    func deleteSelection() {
        guard isSketch, !selectedPictures.isEmpty else { return erase(selection) }
        guard !selectionIsLocked else { return say("This is locked. Unlock it to delete it.") }
        change("Delete") { project, gaps in
            project.eraseStrokes(selection, gaps: &gaps)
            project.pictures.removeAll { selection.contains($0.id) }
        }
        selection = []
    }

    /// Fixed ink is there from the first frame. The rest draws itself, in its old place in the order.
    var selectionIsFixed: Bool { !selection.isEmpty && selectedStrokes.allSatisfy(\.isFixed) }

    func fixSelection(_ isFixed: Bool) {
        guard !isSketch else { return }
        editSelection(isFixed ? "Make Fixed" : "Animate") { $0.fixed(isFixed) }
        let isOne = selection.count == 1
        say(isFixed ? (isOne ? "This stroke is there from the start now" : "These strokes are there from the start now")
            : (isOne ? "This stroke draws itself again" : "These strokes draw themselves again"))
    }

    /// For the selection, or else for the ink you write next.
    func toggleFixed() {
        guard !isSketch else { return }
        if !selection.isEmpty { return fixSelection(!selectionIsFixed) }
        writesFixed.toggle()
        if writesFixed, tool == .eraser || tool == .hand || tool == .select { tool = .pen }
        say(writesFixed ? "New ink is fixed: there from the start" : "New ink draws itself")
    }

    func reorderSelection(_ move: Project.OrderMove) {
        guard !selectionIsFixed else { return say("Fixed ink is there from the start. Animate it to give it a turn.") }
        change("Change Drawing Order") { project, _ in project.reorderStrokes(selection, move) }
        let order: String = switch move {
        case .first: "Draws first"
        case .earlier: "Draws earlier"
        case .later: "Draws later"
        case .last: "Draws last"
        }
        say(order)
    }

    func moveSelectionToNewClip() {
        guard !selection.isEmpty else { return }
        let ids = selection
        var made: UUID?
        change("New Clip from Selection") { project, _ in
            let taken = project.extractStrokes(ids)
            made = project.addClip(after: activeClipID, strokes: taken)
        }
        if let made { activate(made, keepingSelection: true) }
    }

    /// Sketches and videos are separate worlds. Each has ink of its own kind.
    private static func strokesType(isSketch: Bool) -> NSPasteboard.PasteboardType {
        .init(isSketch ? "local.foolscap.sketch-strokes" : "local.foolscap.strokes")
    }
    /// Pictures, with any ink that was selected along with them, as a small sketch.
    private static let picturesType = NSPasteboard.PasteboardType("local.foolscap.sketch-pictures")
    /// Tests use one of their own, to leave yours alone.
    static var pasteboard = NSPasteboard.general

    func copySelection() {
        let strokes = selectedStrokes, pictures = selectedPictures
        guard !strokes.isEmpty || !pictures.isEmpty else { return }
        let board = Self.pasteboard
        board.clearContents()
        if !strokes.isEmpty, let data = try? JSONEncoder().encode(strokes) { board.setData(data, forType: Self.strokesType(isSketch: isSketch)) }
        if !pictures.isEmpty {
            var piece = Project(kind: .sketch)
            piece.updateClip(piece.clips[0].id) { $0.strokes = strokes }
            piece.pictures = pictures
            if let data = try? ProjectFile.data(for: piece) { board.setData(data, forType: Self.picturesType) }
        }
        // Other apps get a sharp picture with a transparent background.
        if let picture = PDFExporter.snippet(of: strokes, pictures: pictures) { board.setData(picture, forType: .pdf) }
    }

    /// Also with things from the other world, to be able to say why they stay there.
    private var hasOwnThings: Bool {
        Self.pasteboard.availableType(from: [Self.picturesType, Self.strokesType(isSketch: true), Self.strokesType(isSketch: false)]) != nil
    }
    var canPaste: Bool { hasOwnThings || Self.hasPictures(Self.pasteboard) }

    func paste() {
        let board = Self.pasteboard
        if isSketch, let piece = board.data(forType: Self.picturesType).flatMap({ try? ProjectFile.read($0) }) {
            return add(copiesOf: piece.clips.flatMap(\.strokes), piece.pictures, name: "Paste")
        }
        if let strokes = board.data(forType: Self.strokesType(isSketch: isSketch)).flatMap({ try? JSONDecoder().decode([Stroke].self, from: $0) }) {
            return add(copiesOf: strokes, name: "Paste")
        }
        if hasOwnThings {
            say(isSketch ? "Ink from a video can only be pasted into videos." : "Ink from a sketch can only be pasted into sketches.")
        } else if !Self.hasPictures(board) {
            say(isSketch ? "There is nothing to paste." : "There is no ink to paste.")
        } else if !addPictures(from: board) {
            say("Pictures and PDFs can only be added to sketches.")
        }
    }

    /// In the middle of what you see, ready to be moved to its place.
    func insert(_ symbol: Symbol) {
        let box = symbol.bounds, area = placingArea
        guard !box.isNull else { return }
        let scale = min(1, area.width * 0.9 / max(box.width, 1), area.height * 0.9 / max(box.height, 1))
        let middle = InkTransform(scale: Float(scale), offset: SIMD2(Float(area.midX - box.midX * scale), Float(area.midY - box.midY * scale)))
        add(copiesOf: symbol.strokes.map { $0.transformed(middle) }, name: "Add Symbol")
    }

    /// The part of the paper that is on screen.
    private var placingArea: CGRect {
        let visible = visibleArea()
        let paper: CGRect? = project.frame.map { CGRect(x: 0, y: 0, width: CGFloat($0.x), height: CGFloat($0.y)) }
            ?? project.sheetWidth.map { CGRect(x: 0, y: visible.minY, width: CGFloat($0), height: visible.height) }
        guard let paper else { return visible.isEmpty ? CGRect(x: 0, y: 0, width: 1200, height: 700) : visible }
        let both = paper.intersection(visible)
        return both.isNull || both.width < 40 || both.height < 40 ? paper : both
    }

    // MARK: Graphs

    private var curvesCache: (graph: Graph, curves: [[[SIMD2<Double>]]])?

    /// Your ink for the first formula, and other colours of your set for the rest.
    var graphColors: [InkColor] {
        let paper = project.backdropColor
        let others = Preferences.shared.palette.filter { $0 != color && !$0.isNeutral && !$0.isLost(on: paper) }
        // Every second one first, because neighbours look alike.
        return [color] + others.enumerated().filter { $0.offset % 2 == 1 }.map(\.element) + others.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
    }

    var canDrawGraph: Bool {
        graph.x != nil && graph.y != nil && graph.formulas.allSatisfy { Graph.problem(with: $0) == nil } && (!graph.usesT || graph.t != nil)
    }

    func graphStrokes(from a: SIMD2<Float>, to b: SIMD2<Float>) -> [Stroke] {
        if curvesCache?.graph != graph { curvesCache = (graph, graph.curves()) }
        var strokes = graph.strokes(curvesCache?.curves ?? [], in: graph.box(from: a, to: b), colors: graphColors,
                                    axis: .neutral(on: project.backdropColor, from: Preferences.shared.palette), width: pen.width, lineStyle: pen.lineStyle)
        // Nothing is animated in a sketch.
        if isSketch, graph.fixesAxes { strokes = strokes.map { $0.fixed(false) } }
        return strokes
    }

    func commitGraph(from a: SIMD2<Float>, to b: SIMD2<Float>) {
        guard canDrawGraph else { return say("This graph isn’t ready: look at the red parts of its settings.") }
        let strokes = graphStrokes(from: a, to: b)
        guard !strokes.isEmpty else { return say("There is nothing to draw.") }
        let hasCurves = curvesCache?.curves.contains { !$0.isEmpty } ?? false
        commit(strokes, name: "Draw Graph")
        if !hasCurves, graph.formulas.contains(where: { !$0.allSatisfy(\.isWhitespace) }) { say("The curve is outside of this range. Try “Fit y to the curves”.") }
    }

    func drawGraphInTheMiddle() {
        let area = placingArea, box = area.insetBy(dx: area.width * 0.14, dy: area.height * 0.14)
        guard let x = graph.x, let y = graph.y else { return }
        var size = box.size
        if graph.isEven {
            let shape = CGFloat((x.upperBound - x.lowerBound) / (y.upperBound - y.lowerBound))
            size.width = min(size.width, size.height * shape)
            size.height = size.width / shape
        } else {
            size.height = min(size.height, size.width * 0.75)
            size.width = min(size.width, size.height * 1.8)
        }
        commitGraph(from: SIMD2(Float(box.midX - size.width / 2), Float(box.midY - size.height / 2)), to: SIMD2(Float(box.midX + size.width / 2), Float(box.midY + size.height / 2)))
    }

    func use(_ shape: ShapeKind) {
        self.shape = shape
        tool = .shape
        // Its formula has to be typed somewhere.
        if shape == .graph { showsInspector = true }
    }

    func toggleStraightening() {
        Preferences.shared.straightens.toggle()
        say(Preferences.shared.straightens ? "Lines and simple shapes are straightened" : "Everything stays as you draw it")
    }

    func toggleSnapping() {
        snapsToGuides.toggle()
        say(!snapsToGuides ? "Shapes go anywhere" : project.guides == .none ? "Shapes snap to the guides, once you turn some on (G)" : "Shapes snap to the guides")
    }

    func duplicateSelection() { add(copiesOf: selectedStrokes, selectedPictures, name: "Duplicate", inPlace: true) }

    private func add(copiesOf strokes: [Stroke], _ pictures: [PlacedPicture] = [], name: String, inPlace: Bool = false) {
        let boxes = strokes.map(\.bounds) + pictures.map(\.frame)
        guard let first = boxes.first else { return }
        let box = boxes.reduce(CGRect.null) { $0.union($1) }
        let frame = project.frame.map { CGRect(x: 0, y: 0, width: CGFloat($0.x), height: CGFloat($0.y)) }
        let placement = inPlace ? .identity : Placement.transform(for: box, visible: visibleArea(), frame: frame)
        let start = placement.apply(first)
        // Step aside only if the copy would exactly cover something that is already there.
        let taken = Set((activeBoard.clips.flatMap(\.strokes).map(\.bounds) + project.pictures.map(\.frame)).map { [$0.minX.rounded(), $0.minY.rounded()] })
        var shift: Float = 0
        while taken.contains([(start.minX + CGFloat(shift)).rounded(), (start.minY + CGFloat(shift)).rounded()]), shift < 600 { shift += 30 }
        let paper = project.backdropColor, aside = InkTransform(offset: SIMD2(shift, shift))
        let copies = strokes.map { (placement == .identity ? $0 : $0.transformed(placement)).transformed(aside) }.map { inPlace ? $0 : $0.visible(on: paper) }
        let copiedPictures = pictures.map { picture in
            var copy = picture.copy().sharingFile(with: project.pictures).transformed(placement).transformed(aside)
            copy.isLocked = false
            return copy
        }
        change(name) { project, _ in
            project.updateClip(activeClipID) { $0.strokes += copies }
            if !copiedPictures.isEmpty { project.pictures += copiedPictures }
        }
        transport.time = nil
        tool = .select
        select(Set(copies.map(\.id) + copiedPictures.map(\.id)))
    }

    // MARK: Clips and boards

    func activate(_ id: UUID, keepingSelection: Bool = false) {
        guard project.clip(id) != nil else { return }
        if !keepingSelection { selection = [] }
        if id != activeClipID {
            activeClipID = id
            writesFixed = false
            transport.isPlaying = false
            transport.time = nil
        }
        invalidateCanvas()
    }

    func newClip() {
        guard !isSketch else { return }
        guard !activeClip.strokes.isEmpty else {
            say("\(activeClip.name) is still empty. Write in it first.")
            return
        }
        // If the next clip on this board is already empty, use it instead of piling up blanks.
        let clips = activeBoard.clips
        if let i = clips.firstIndex(where: { $0.id == activeClipID }), i + 1 < clips.count, clips[i + 1].strokes.isEmpty {
            activate(clips[i + 1].id)
            return
        }
        var made: UUID?
        change("New Clip") { project, _ in made = project.addClip(after: activeClipID) }
        if let made { activate(made) }
        say(activeClip.name)
    }

    func newBoard() {
        guard !isSketch else { return }
        var made: UUID?
        change("New Board") { project, _ in made = project.addBoard(after: activeClipID) }
        if let made { activate(made) }
        say("New board")
    }

    func stepClip(_ direction: Int) {
        guard !isSketch else { return }
        let ids = project.clips.map(\.id)
        guard let i = ids.firstIndex(of: activeClipID), ids.indices.contains(i + direction) else { return }
        activate(ids[i + direction])
    }

    func splitAtPlayhead() {
        guard !isSketch else { return }
        guard let index = insertionIndex, index > 0 else {
            say("Move the playhead to where the clip should be cut.")
            return
        }
        var made: UUID?
        change("Split Clip") { project, _ in made = project.splitClip(activeClipID, at: index) }
        if let made { activate(made) }
    }

    func mergeWithPrevious(_ id: UUID) {
        var merged: UUID?
        change("Merge Clips") { project, gaps in
            merged = project.mergeWithPrevious(id)
            if let merged { for i in gaps.indices where gaps[i].clipID == id { gaps[i].clipID = merged } }
        }
        if let merged { activate(merged) }
    }

    /// The first clip of a board has none before it.
    func canMerge(_ id: UUID) -> Bool { project.path(of: id).map { $0.clip > 0 } ?? false }
    /// There is always a clip. Deleting the only one while it is blank would just make another.
    func canDelete(_ id: UUID) -> Bool { project.clips.count > 1 || project.clip(id)?.strokes.isEmpty == false }

    func deleteClip(_ id: UUID) {
        guard canDelete(id), let name = project.clip(id)?.name else { return }
        var next: UUID?
        change("Delete Clip") { project, gaps in
            next = project.removeClip(id)
            gaps.removeAll { $0.clipID == id }
        }
        if id == activeClipID || project.clip(activeClipID) == nil, let next { activate(next) }
        say("\(name) deleted. ⌘Z brings it back.")
    }

    func moveClip(_ id: UUID, by delta: Int) {
        change("Reorder Clips") { project, _ in project.moveClip(id, by: delta) }
    }

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { change("Rename Clip") { project, _ in project.updateClip(id) { $0.name = trimmed } } }
    }

    func setFixedDuration(_ seconds: Double?) {
        change("Change Clip Length") { project, _ in
            project.updateClip(activeClipID) { $0.fixedDuration = seconds.map { min(600, max(0.1, $0)) } }
        }
        if transport.time != nil { transport.time = nil }
        invalidateCanvas()
    }

    /// Two-way access to a project setting for SwiftUI controls, with undo.
    func binding<Value>(_ path: WritableKeyPath<Project, Value>, _ name: String) -> Binding<Value> {
        Binding(
            get: { self.project[keyPath: path] },
            set: { value in
                self.change(name, coalescing: "\(path)") { project, _ in project[keyPath: path] = value }
            })
    }

    // MARK: Thumbnails

    let thumbnailQueue = DispatchQueue(label: "thumbnails", qos: .utility, autoreleaseFrequency: .workItem)
    private var thumbnailContent: [UUID: [UUID]] = [:]
    private var thumbnailWork: DispatchWorkItem?

    private func scheduleThumbnails() {
        thumbnailWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refreshAllThumbnails() }
        thumbnailWork = work
        PenActivity.whenResting(after: 0.2, work)
    }

    private func refreshAllThumbnails() {
        guard let renderer else { return }
        #if DEBUG
        PenActivity.onWork?("page pictures")
        #endif
        if isSketch {
            overview.refresh(project, renderer: renderer, on: thumbnailQueue)
            return
        }
        forgetMissingClips()
        let size = project.aspect.size
        let scale = 216 / size.y
        for clip in project.clips {
            let content = clip.strokes.map(\.id)
            if thumbnailContent[clip.id] == content, thumbnails[clip.id] != nil || content.isEmpty { continue }
            thumbnailContent[clip.id] = content
            if content.isEmpty {
                thumbnails[clip.id] = nil
                continue
            }
            thumbnailQueue.async { [weak self] in
                // Thin ink would vanish at this size, so draw it a little bolder.
                let items = clip.strokes.map { InkItem($0.resized(width: $0.width * 1.7)) }
                let image = try? renderer.image(
                    of: items, width: Int(size.x * scale), height: Int(size.y * scale), viewport: Viewport(scale: scale))
                DispatchQueue.main.async {
                    guard let self, self.thumbnailContent[clip.id] == content else { return }
                    self.thumbnails[clip.id] = image
                }
            }
        }
    }

    /// Undoing a deletion brings back the clip but not its picture, so that is made again then.
    private func forgetMissingClips() {
        let ids = Set(project.clips.map(\.id))
        if thumbnailContent.contains(where: { !ids.contains($0.key) }) { thumbnailContent = thumbnailContent.filter { ids.contains($0.key) } }
        if thumbnails.contains(where: { !ids.contains($0.key) }) { thumbnails = thumbnails.filter { ids.contains($0.key) } }
        if durationCache.contains(where: { !ids.contains($0.key) }) { durationCache = durationCache.filter { ids.contains($0.key) } }
    }

    // MARK: Export

    private static let exportQueue = DispatchQueue(label: "export", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private var exportBatch: ExportBatch?
    /// Called once, when nothing is being exported any more.
    var whenExported: (() -> Void)?

    private final class ExportBatch {
        /// Usually the window of the video editor covers this one by now, and macOS would slow the
        /// export down, or send the Mac to sleep in the middle of it.
        private let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Exporting clips")
        deinit { ProcessInfo.processInfo.endActivity(activity) }

        private let lock = NSLock()
        private var cancelled = false
        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }
        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }
    }

    /// A digest of everything that affects the exported picture. If it matches the last export, the
    /// file on disk is still right.
    private func fingerprint(of clip: Clip) -> String {
        var hasher = SHA256()
        func add(_ text: String) { hasher.update(data: Data((text + "|").utf8)) }
        let e = project.export
        add("v1 \(clip.name) \(clip.fixedDuration ?? -1) \(project.aspect.rawValue)")
        add("\(project.pacing.speed) \(project.pacing.evenness) \(project.pacing.penLift)")
        add("\(e.format.rawValue) \(e.shortSide) \(e.frameRate.rawValue) \(e.hold)")
        if e.format == .prores4444 { add(e.alpha.rawValue) }
        if !e.format.isTransparent {
            add(project.backdrop.rawValue)
            if let c = project.customBackdrop { add("\(c.r) \(c.g) \(c.b)") }
        }
        if e.includeEarlier { for stroke in project.strokesBefore(clip.id) { add(stroke.id.uuidString) } }
        add("ink")
        for stroke in clip.strokes { add(stroke.id.uuidString) }
        return hasher.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    func refreshStatus() {
        guard !isSketch else {
            if !status.isEmpty { status = [:] }
            return
        }
        var next: [UUID: ClipStatus] = [:]
        for clip in project.clips {
            if let current = status[clip.id], current.isBusy {
                next[clip.id] = current
            } else if clip.strokes.isEmpty {
                next[clip.id] = .empty
            } else if let record = project.exports[clip.id], let folder = project.exportFolder,
                record.fingerprint == fingerprint(of: clip),
                case let url = URL(fileURLWithPath: folder).appendingPathComponent(record.fileName),
                FileManager.default.fileExists(atPath: url.path)
            {
                next[clip.id] = .ready(url)
            } else {
                next[clip.id] = .changed
            }
        }
        if next != status { status = next }
    }

    var isExporting: Bool { status.values.contains { $0.isBusy } }

    var clipsToExport: [Clip] {
        project.clips.filter {
            switch status[$0.id] {
            case .changed, .failed: true
            default: false
            }
        }
    }

    var exportProgress: Double {
        let busy = status.values.compactMap { value -> Double? in
            if case .rendering(let p) = value { return p }
            return value == .waiting ? 0 : nil
        }
        return busy.isEmpty ? 0 : busy.reduce(0, +) / Double(busy.count)
    }

    func exportChanged() { export(clipsToExport) }

    func exportActive() {
        guard !activeClip.strokes.isEmpty else {
            say("\(activeClip.name) is empty.")
            return
        }
        export([activeClip])
    }

    func cancelExport() { exportBatch?.cancel() }

    func export(_ clips: [Clip]) {
        guard !isSketch else { return }
        guard let renderer else {
            say("Exporting needs an Apple silicon graphics processor.", problem: true)
            return
        }
        let clips = clips.filter { !$0.strokes.isEmpty && status[$0.id]?.isBusy != true }
        guard !clips.isEmpty else {
            if !isExporting { say("Everything is already exported.") }
            return
        }
        prepareFolder()
        guard let folder = project.exportFolder else { return }

        let batch = exportBatch.flatMap { isExporting && !$0.isCancelled ? $0 : nil } ?? ExportBatch()
        exportBatch = batch
        var claimed = Set(project.exports.filter { entry in !clips.contains { $0.id == entry.key } }.values.map(\.fileName))
        for clip in clips {
            guard let performance = ClipPerformance(project: project, clipID: clip.id) else { continue }
            let fileName = fileName(for: clip, folder: folder, claimed: claimed)
            claimed.insert(fileName)
            let job = ClipExporter.Job(
                performance: performance, settings: project.export, aspect: project.aspect,
                background: project.backdropColor,
                destination: URL(fileURLWithPath: folder).appendingPathComponent(fileName))
            let record = ExportRecord(fingerprint: fingerprint(of: clip), fileName: fileName)
            status[clip.id] = .waiting

            Self.exportQueue.async { [weak self] in
                var lastReport = Date.distantPast
                let result = Result {
                    try ClipExporter.run(job, renderer: renderer, progress: { value in
                        guard Date().timeIntervalSince(lastReport) > 0.06 else { return }
                        lastReport = Date()
                        DispatchQueue.main.async { self?.status[clip.id] = .rendering(value) }
                    }, isCancelled: { batch.isCancelled })
                }
                DispatchQueue.main.async { self?.finishExport(of: clip.id, record: record, result: result) }
            }
        }
    }

    private func finishExport(of id: UUID, record: ExportRecord, result: Result<Void, Error>) {
        status[id] = .changed
        switch result {
        case .success:
            project.exports[id] = record
            markEdited()
            refreshStatus()
        case .failure(ExportError.cancelled):
            refreshStatus()
        case .failure(let error):
            refreshStatus()
            status[id] = .failed(error.localizedDescription)
            say("Export failed: \(error.localizedDescription)", problem: true)
        }
        guard !isExporting else { return }
        if exportBatch?.isCancelled == true {
            say("Export cancelled")
        } else if !status.values.contains(where: { if case .failed = $0 { true } else { false } }) {
            say("Exported. Drag clips from the strip into your editor.")
        }
        exportBatch = nil
        let done = whenExported
        whenExported = nil
        done?()
    }

    private func prepareFolder() {
        project.forgetForeignFolder()
        guard project.exportFolder == nil else { return }
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Foolscap")
        let name = documentName().asFileName(or: "Clip")
        // Never share a folder with another project: "Untitled" would soon overwrite "Untitled".
        var folder = movies.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: folder.path) {
            folder = movies.appendingPathComponent("\(name) \(n)")
            n += 1
        }
        project.exportFolder = folder.path
    }

    /// Re-exports keep their file name so that the editor just picks up the new version. A file this
    /// project didn't write is never overwritten.
    private func fileName(for clip: Clip, folder: String, claimed: Set<String>) -> String {
        let base = clip.name.asFileName(or: "Clip")
        let ext = project.export.format.fileExtension
        if let old = project.exports[clip.id]?.fileName, !claimed.contains(old), old.hasSuffix(".\(ext)") {
            let stem = String(old.dropLast(ext.count + 1))
            if stem == base || (stem.hasPrefix(base + " ") && Int(stem.dropFirst(base.count + 1)) != nil) { return old }
        }
        var candidate = "\(base).\(ext)"
        var n = 2
        while claimed.contains(candidate) || FileManager.default.fileExists(atPath: "\(folder)/\(candidate)") {
            candidate = "\(base) \(n).\(ext)"
            n += 1
        }
        return candidate
    }

    /// A duplicated project must not overwrite the original's clips.
    func forgetExports() {
        project.exportFolder = nil
        project.exports = [:]
        refreshStatus()
    }

    func chooseExportFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        panel.message = "Choose where this project's clips are saved."
        if let folder = project.exportFolder { panel.directoryURL = URL(fileURLWithPath: folder) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        useFolder(url)
    }

    func useFolder(_ url: URL) {
        project.exportFolder = url.path
        project.exports = [:]
        markEdited()
        refreshStatus()
    }

    func revealExports() {
        let files = project.clips.compactMap { clip -> URL? in
            if case .ready(let url) = status[clip.id] { return url }
            return nil
        }
        if !files.isEmpty {
            Finder.show(files)
        } else if let folder = project.exportFolder, FileManager.default.fileExists(atPath: folder) {
            Finder.open(URL(fileURLWithPath: folder))
        } else {
            say("Nothing has been exported yet.")
        }
    }

    // MARK: PDF

    var isBlank: Bool { project.pictures.isEmpty && project.clips.allSatisfy { $0.strokes.isEmpty } }

    func exportPDF() {
        guard !isBlank else {
            say("There is nothing to export yet.")
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = documentName().asFileName(or: "Clip") + ".pdf"
        panel.allowedContentTypes = [.pdf]
        let options = NSHostingView(rootView: PDFOptions(model: self).padding(14).frame(width: 330))
        options.setFrameSize(options.fittingSize)
        panel.accessoryView = options
        let finish = { [weak self] (response: NSApplication.ModalResponse) in
            guard response == .OK, let url = panel.url else { return }
            self?.writePDF(to: url)
        }
        if let window = window?.window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
    }

    func writePDF(to url: URL, then: ((Bool) -> Void)? = nil) {
        let project = project
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try PDFExporter.write(project, to: url) }
            DispatchQueue.main.async { [weak self] in
                switch result {
                case .success(let pages):
                    self?.say("Saved \(url.lastPathComponent)\(pages > 1 ? ", \(pages) pages" : "")")
                    then?(true)
                case .failure(let error):
                    self?.say("Couldn't save the PDF: \(error.localizedDescription)", problem: true)
                    then?(false)
                }
            }
        }
    }

    /// Saves the finished clip as a transparent PNG, handy for holding it on screen indefinitely.
    func exportStill(_ id: UUID) {
        guard let renderer, let performance = ClipPerformance(project: project, clipID: id),
            !performance.isEmpty, let clip = project.clip(id)
        else { return }
        let size = project.export.pixelSize(for: project.aspect)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = clip.name.asFileName(or: "Clip") + ".png"
        panel.allowedContentTypes = [.png]
        if let folder = project.exportFolder { panel.directoryURL = URL(fileURLWithPath: folder) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let image = try renderer.image(
                of: (performance.before + performance.strokes).map { InkItem($0) }, width: size.width, height: size.height,
                viewport: Viewport(scale: Float(project.export.shortSide) / 1080))
            guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: url, options: .atomic)
            say("Saved \(url.lastPathComponent)")
        } catch {
            say("Couldn't save the picture: \(error.localizedDescription)", problem: true)
        }
    }
}
