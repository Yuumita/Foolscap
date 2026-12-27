import FoolscapCore
import SwiftUI

/// Everything in the window: the library, the tools, the canvas, the settings, and the bar below.
struct EditorView: View {
    @ObservedObject var model: EditorModel
    @ObservedObject private var preferences = Preferences.shared
    // The settings panel shows them.
    @ObservedObject private var symbols = SymbolStore.shared
    let canvas: CanvasView
    /// How wide the library can be in this window. The rest needs its space, too.
    @State private var mostForLibrary = Preferences.libraryWidths.upperBound

    init(model: EditorModel, canvas: CanvasView) {
        self.model = model
        self.canvas = canvas
    }

    var body: some View {
        // Panels are rebuilt when the colours change. The canvas isn't: it carries on where it is.
        let look = preferences.colors
        let id = ObjectIdentifier(model)
        let bar = AnyHashable([AnyHashable(id), AnyHashable(look)])
        let libraryWidth = min(preferences.libraryWidth, mostForLibrary)
        HStack(spacing: 0) {
            if preferences.showsLibrary && !model.isFocused {
                VStack(spacing: 0) {
                    LibrarySidebar(model: model).equatable().id(look)
                    if model.isSketch && preferences.mapPlace == .library {
                        divider
                        OverviewPanel(model: model, width: libraryWidth).equatable().id(bar)
                    }
                }
                .frame(width: libraryWidth)
                .overlay(alignment: .trailing) { LibraryEdge(width: libraryWidth, most: mostForLibrary).frame(width: 6) }
                divider
            }
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if !preferences.toolsOnRight && !model.isFocused {
                        ToolRail(model: model).equatable().id(look)
                        divider
                    }
                    // By canvas, not by file: going to another file and straight back makes a new one.
                    CanvasHost(canvas: canvas).id(ObjectIdentifier(canvas))
                        .overlay(alignment: .bottom) { SelectionBar(model: model).padding(.bottom, 14) }
                        .overlay(alignment: .top) {
                            VStack(spacing: 8) {
                                if model.isFocused && preferences.showsFocusBar { FocusBar(model: model).id(bar) }
                                SavingTroubleView(model: model)
                                ToastView(model: model)
                            }
                            .padding(.top, model.isFocused && preferences.showsFocusBar ? 8 : 14)
                            .padding(.horizontal, 8)
                        }
                        .overlay { if model.renderer == nil { NoGraphicsView() } }
                    if preferences.toolsOnRight && !model.isFocused {
                        divider
                        ToolRail(model: model).equatable().id(look)
                    }
                    if model.showsInspector && !model.isFocused {
                        divider
                        VStack(spacing: 0) {
                            if model.isSketch && preferences.mapPlace == .settings {
                                OverviewPanel(model: model, width: 252).equatable().id(bar)
                                divider
                            }
                            Inspector(model: model).equatable().id(look)
                        }
                        .frame(width: 252)
                    }
                }
                if !model.isFocused {
                    Divider().overlay(Theme.hairline)
                    if model.isSketch { SketchBar(model: model).id(bar) } else { TimelinePanel(model: model).id(bar) }
                }
            }
        }
        .onGeometryChange(for: Double.self) { min(Preferences.libraryWidths.upperBound, max(216, $0.size.width - 684)) } action: { mostForLibrary = $0 }
        .background(Theme.panel)
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        .overlay { if model.showsShortcuts { ShortcutSheet(model: model) } }
        .environment(\.colorScheme, look.isDark ? .dark : .light)
    }

    private var divider: some View { Divider().overlay(Theme.hairline) }
}

/// The edge of the library, to make it wider or narrower.
private struct LibraryEdge: NSViewRepresentable {
    let width: Double
    let most: Double
    func makeNSView(context: Context) -> EdgeView { EdgeView() }
    func updateNSView(_ view: EdgeView, context: Context) { view.edge = self }

    final class EdgeView: NSView {
        var edge: LibraryEdge?
        /// How far the pointer is from where the panel ends.
        private var offset: Double?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

        override func mouseDown(with event: NSEvent) {
            guard let edge else { return }
            if event.clickCount == 2 { Preferences.shared.libraryWidth = Preferences.usualLibraryWidth }
            offset = event.clickCount == 2 ? nil : edge.width - event.locationInWindow.x
        }

        override func mouseDragged(with event: NSEvent) {
            guard let edge, let offset else { return }
            let width = min(edge.most, max(Preferences.libraryWidths.lowerBound, (event.locationInWindow.x + offset).rounded()))
            if width != Preferences.shared.libraryWidth { Preferences.shared.libraryWidth = width }
        }
    }
}

private struct CanvasHost: NSViewRepresentable {
    let canvas: CanvasView
    func makeNSView(context: Context) -> CanvasView { canvas }
    func updateNSView(_ view: CanvasView, context: Context) { view.refreshCursor() }
}

private struct NoGraphicsView: View {
    var body: some View {
        Text("Foolscap needs a Mac with Apple silicon to draw.")
            .padding()
            .background(Theme.panel, in: .rect(cornerRadius: 8))
    }
}

// MARK: Tool rail

private struct ToolRail: View, Equatable {
    let model: EditorModel
    let tool: Tool
    let shape: ShapeKind
    let color: InkColor
    let pen: PenStyle
    let palette: [InkColor]
    let colorSet: String
    let pinned: [ShapeKind]
    let keys: [String: String]
    @State private var picksShape = false

    init(model: EditorModel) {
        self.model = model
        pinned = Preferences.shared.pinnedShapes
        keys = Preferences.shared.keys
        tool = model.tool
        shape = model.shape
        color = model.color
        pen = model.pen
        palette = Preferences.shared.palette
        colorSet = Preferences.shared.colorSetID
    }

    // Not rebuilt after every stroke, only when one of these changes.
    static func == (a: ToolRail, b: ToolRail) -> Bool {
        a.model === b.model && a.tool == b.tool && a.shape == b.shape && a.color == b.color && a.pen == b.pen && a.palette == b.palette
            && a.colorSet == b.colorSet && a.pinned == b.pinned && a.keys == b.keys
    }

    private let widths: [(name: String, width: Float, highlighter: Float)] = [
        ("Fine", 4, 28), ("Medium", 7, 44), ("Bold", 12, 64),
    ]

    var body: some View {
        VStack(spacing: 4) {
            // Everything fits in a normal window. In a very low one, this part scrolls.
            ScrollView(.vertical) {
                VStack(spacing: 4) {
                    tools
                    rule
                    colours
                    rule
                    thickness
                }
                .padding(.top, 8)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            IconButton(symbol: "arrow.uturn.backward", help: "Undo (⌘Z)") { model.undoManager?.undo() }
            IconButton(symbol: "arrow.uturn.forward", help: "Redo (⇧⌘Z)") { model.undoManager?.redo() }
        }
        .padding(.bottom, 8)
        .frame(width: 58)
    }

    private func hint(_ command: Command) -> String { Preferences.shared.keyHint(command) }

    @ViewBuilder private var tools: some View {
        IconButton(symbol: "pencil.tip", help: "Pen" + hint(.pen), isOn: tool == .pen) { model.tool = .pen }
        IconButton(symbol: "highlighter", help: "Highlighter" + hint(.highlighter), isOn: tool == .highlighter) { model.tool = .highlighter }
        ShapeButton(kind: shape, help: "Shapes and graphs. Click again to choose another.", isOn: tool == .shape && !pinned.contains(shape)) {
            // The settings panel has them all as well.
            if tool == .shape || !model.showsInspector { picksShape = true }
            model.use(shape)
        }
        .popover(isPresented: $picksShape, arrowEdge: Preferences.shared.toolsOnRight ? .leading : .trailing) {
            ShapePicker(current: tool == .shape ? shape : nil, pinned: pinned) {
                model.use($0)
                picksShape = false
            }
            .frame(width: 220)
            .padding(10)
            .background(Theme.panel)
            .foregroundStyle(Theme.text)
            .environment(\.colorScheme, Theme.isDark ? .dark : .light)
        }
        ForEach(pinned) { kind in
            ShapeButton(kind: kind, help: kind.title + hint(kind.command), isOn: tool == .shape && shape == kind) { model.use(kind) }
                .contextMenu { Button("Remove from the Tool Bar") { Preferences.shared.pinnedShapes.removeAll { $0 == kind } } }
        }
        IconButton(symbol: "eraser", help: "Stroke eraser\(hint(.eraser)), or hold the pen's side button", isOn: tool == .eraser) { model.tool = .eraser }
        IconButton(symbol: "lasso", help: "Select" + hint(.select), isOn: tool == .select) { model.tool = .select }
        IconButton(symbol: "hand.raised", help: (model.isSketch ? "Move around" : "Move around when zoomed in") + hint(.hand) + (model.isSketch ? ", or hold Space" : ""), isOn: tool == .hand) { model.tool = .hand }
    }

    private var colours: some View {
        LazyVGrid(columns: [GridItem(.fixed(25), spacing: 0), GridItem(.fixed(25), spacing: 0)], spacing: 1) {
            ForEach(Array(palette.enumerated()), id: \.offset) { i, entry in
                Swatch(color: entry, isOn: color == entry, help: "\(Preferences.shared.name(ofColor: i)) (\(i + 1)). Right-click to change it.") {
                    model.pick(entry)
                }
                .contextMenu {
                    Button("Change This Colour…") { change(i) }
                    Button("Put the Current Ink Here") { Self.set(i, to: color, model) }.disabled(palette.contains(color))
                }
            }
            AnyColourWell(color: color, isOn: !palette.contains(color), model: model)
            ColorSetMenu(model: model)
        }
    }

    private func change(_ index: Int) {
        model.pick(palette[index])
        ColourPanel.shared.open(palette[index]) { [weak window = model.window] in
            Self.set(index, to: $0, window?.model)
            window?.model.pick($0, coalescing: "colour")
        }
    }

    private static func set(_ index: Int, to color: InkColor, _ model: EditorModel?) {
        let hadOwn = Preferences.shared.usesOwnColors
        Preferences.shared.setColor(index, to: color)
        if !hadOwn, Preferences.shared.usesOwnColors { model?.say("Saved as your own set, “\(Preferences.shared.colorSet.name)”") }
    }

    private var thickness: some View {
        ForEach(widths, id: \.name) { entry in
            let marker = tool == .highlighter
            let isOn = marker ? pen.highlighterWidth == entry.highlighter : pen.width == entry.width
            Button {
                if marker { model.pen.highlighterWidth = entry.highlighter } else { model.pen.width = entry.width }
            } label: {
                Circle()
                    .fill(isOn ? Theme.accent : Theme.secondary)
                    .frame(width: CGFloat(entry.width) + 1, height: CGFloat(entry.width) + 1)
                    .frame(width: 34, height: 20)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("\(entry.name) line ([ and ] adjust)")
            .accessibilityLabel("\(entry.name) line")
        }
    }

    private var rule: some View {
        Rectangle().fill(Theme.hairline).frame(width: 26, height: 1).padding(.vertical, 5)
    }
}

private struct Swatch: View {
    let color: InkColor
    let isOn: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Color(color))
                .overlay(Circle().strokeBorder(Theme.outline, lineWidth: 1))
                .frame(width: 16, height: 16)
                .padding(3)
                .overlay(Circle().strokeBorder(isOn ? Theme.accent : .clear, lineWidth: 2))
                .frame(width: 25, height: 25)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Switches between the ready-made colours and your own.
private struct ColorSetMenu: View {
    let model: EditorModel
    @ObservedObject private var preferences = Preferences.shared

    var body: some View {
        Menu {
            if !preferences.ownColorSets.isEmpty {
                ForEach(preferences.ownColorSets) { entry($0) }
                Divider()
            }
            ForEach(Preferences.readyMadeColorSets) { entry($0) }
            Divider()
            Button("Keep These Colours as a New Set") {
                model.say("Saved as “\(preferences.keepColors().name)”. Rename it in Settings.")
            }
            Button("Edit Colours…") { SettingsWindowController.shared.show() }
        } label: {
            Image(systemName: "swatchpalette").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                .frame(width: 25, height: 25).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Colour sets: \(preferences.colorSet.name)")
        .accessibilityLabel("Colour sets")
    }

    private func entry(_ set: ColorSet) -> some View {
        Toggle(set.name, isOn: Binding(get: { preferences.colorSetID == set.id }, set: { _ in preferences.useColorSet(set.id) }))
    }
}

/// Opens the system colour picker for a colour outside the palette.
private struct AnyColourWell: View {
    let color: InkColor
    let isOn: Bool
    let model: EditorModel

    var body: some View {
        Button {
            // The panel can stay open while the window goes on to another file.
            ColourPanel.shared.open(color) { [weak window = model.window] in window?.model.pick($0, coalescing: "colour") }
        } label: {
            Circle()
                .fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                .overlay { if isOn { Circle().fill(Color(color)).padding(3.5) } }
                .frame(width: 16, height: 16)
                .padding(3)
                .overlay(Circle().strokeBorder(isOn ? Theme.accent : .clear, lineWidth: 2))
                .frame(width: 25, height: 25)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Any other colour")
        .accessibilityLabel("Any other colour")
    }
}

/// The system colour panel, reporting to whoever opened it last.
final class ColourPanel: NSObject {
    static let shared = ColourPanel()
    private var choose: (InkColor) -> Void = { _ in }

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(closed(_:)), name: NSWindow.willCloseNotification, object: NSColorPanel.shared)
    }
    @objc private func closed(_ note: Notification) { choose = { _ in } }

    func open(_ color: InkColor, _ choose: @escaping (InkColor) -> Void) {
        let panel = NSColorPanel.shared
        // Setting the colour reports it back, so only listen from here on.
        panel.setTarget(nil)
        panel.showsAlpha = false
        panel.color = NSColor(color)
        self.choose = choose
        panel.setTarget(self)
        panel.setAction(#selector(changed(_:)))
        panel.orderFront(nil)
    }

    @objc private func changed(_ panel: NSColorPanel) { choose(InkColor(Color(nsColor: panel.color))) }
}

// MARK: Floating pieces

private struct SelectionBar: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        if !model.selection.isEmpty {
            // In a small window, the rarer actions move into a menu.
            ViewThatFits(in: .horizontal) {
                bar(compact: false)
                bar(compact: true)
            }
            .buttonStyle(QuietButtonStyle())
            .padding(.horizontal, 8)
        }
    }

    private var count: String {
        func some(_ n: Int, _ thing: String) -> String? { n == 0 ? nil : n == 1 ? "1 \(thing)" : "\(n) \(thing)s" }
        let pictures = model.selectedPictures, pages = pictures.filter { $0.file.kind == .pdf && $0.isOpaque }.count
        return [some(model.selection.count - pictures.count, "stroke"), some(pages, "PDF page"), some(pictures.count - pages, "picture")]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private func bar(compact: Bool) -> some View {
        HStack(spacing: 6) {
            Text(count)
                .font(Theme.digits)
                .foregroundStyle(Theme.secondary)
                .padding(.horizontal, 6)
                .fixedSize()
            if !model.isSketch {
                let isFixed = model.selectionIsFixed
                Button(isFixed ? "Animate" : "Make fixed") { model.fixSelection(!isFixed) }
                    .help((isFixed ? "Let this ink draw itself, in its old place in the order" : "Show this ink from the start of the clip, instead of drawing it")
                        + Preferences.shared.keyHint(.fixed))
            }
            if !compact && !model.isSketch { order }
            // Pictures have no line to style.
            if model.selectedPictures.count < model.selection.count {
                BarMenu(title: "Style") {
                    Button("Solid") { model.restyleSelection(.solid) }
                    Button("Dashed") { model.restyleSelection(.dashed) }
                    Button("Dotted") { model.restyleSelection(.dotted) }
                    Divider()
                    Button("Thicker  ]") { model.adjustWidth(1.25) }
                    Button("Thinner  [") { model.adjustWidth(0.8) }
                }
            }
            if !model.selectedPictures.isEmpty {
                let isLocked = model.selectionIsLocked
                Button { model.lockSelection(!isLocked) } label: { Label(isLocked ? "Unlock" : "Lock", systemImage: isLocked ? "lock.open" : "lock") }
                    .help(isLocked ? "Let this be moved, resized and deleted" : "Make this part of the paper, so that it stays put while you work on top of it")
            }
            if compact {
                BarMenu(title: "More") {
                    if !model.isSketch { order }
                    common
                }
            } else {
                common
            }
        }
        .padding(6)
        .background(Theme.panel, in: .rect(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.hairline))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
    }

    @ViewBuilder private var order: some View {
        Button("Draw earlier") { model.reorderSelection(.earlier) }
            .help("Move one step earlier in the drawing order (,). ⇧, makes it first.")
        Button("Draw later") { model.reorderSelection(.later) }
            .help("Move one step later in the drawing order (.). ⇧. makes it last.")
        Button("Make clip") { model.moveSelectionToNewClip() }
            .help("Move these strokes into a clip of their own")
    }

    @ViewBuilder private var common: some View {
        Button("Copy") {
            model.copySelection()
            model.say(model.isSketch ? "Copied. Paste it into any sketch." : "Copied. Paste it into any clip or video.")
        }
        .help("Copy (⌘C). Also pastes into other apps, as a picture without background.")
        Button("Duplicate") { model.duplicateSelection() }
        if model.selectedPictures.isEmpty {
            Button("Keep") { model.keepAsSymbol() }.help("Keep this as a symbol, to use it again anywhere")
        }
        if !model.selectionIsLocked { Button("Delete") { model.deleteSelection() } }
    }
}

private struct BarMenu<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        Menu { content } label: {
            HStack(spacing: 5) {
                Text(title)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(QuietButtonStyle())
        .fixedSize()
    }
}

private struct ToastView: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        ZStack {
            if let toast = model.toast {
                Text(toast.text)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(toast.isProblem ? Theme.bad : Theme.text)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Theme.panel, in: .rect(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.hairline))
                    .transition(.opacity)
                    .task(id: toast.id) {
                        try? await Task.sleep(for: .seconds(toast.isProblem ? 6 : 2.2))
                        if !Task.isCancelled, model.toast?.id == toast.id { model.toast = nil }
                    }
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.toast)
        .allowsHitTesting(false)
    }
}

private struct ShortcutSheet: View {
    @ObservedObject var model: EditorModel

    private func key(_ commands: Command...) -> String {
        commands.map { Preferences.shared.key(for: $0).uppercased() }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private var write: [(String, String)] {
        [(key(.pen), "Pen"), (key(.highlighter), "Highlighter"), (key(.eraser), "Eraser"), (key(.select), "Select"), (key(.hand), "Move around"),
         (key(.line, .arrow, .rectangle, .ellipse), "Line, arrow, box, ellipse"), (key(.graph), "Graph of a formula"), (key(.snap), "Snap shapes to guides"),
         ("1 – 9", "Colour"), ("[  ]", "Thinner, thicker"),
         ("⇧ drag", "Straight line"), ("Hold still", "Straighten the line"), (key(.straighten), "Straighten shapes, on or off"), ("Side button", "Erase while held")]
    }
    private var selection: [(String, String)] {
        [("Arrows", "Nudge (⇧ for more)")] + (model.isSketch ? [] : [(key(.fixed), "Fixed or animated"), (",  .", "Draw earlier, later")])
            + [("Delete", "Remove"), ("⌘C ⌘V ⌘D", "Copy, paste, duplicate")]
    }
    private var view: [(String, String)] {
        [(key(.guides), "Guides"), (key(.fit), model.isSketch ? "Fit to screen" : "Fit the frame"), ("Pinch", "Zoom"), (key(.settings), "Settings panel"),
         ("⌘L", "Library"), ("Tab", "Canvas only"), ("⌘,", "Change looks and shortcuts")]
    }

    private var groups: [(String, [(String, String)])] {
        if model.isSketch {
            return [
                ("Write", write),
                ("Get around", [
                    ("Space drag", "Move the sheet"), ("Arrows", "Scroll (⇧ for more)"),
                    ("Page Up / Down", model.isPaged ? "Previous, next page" : "Scroll a screen"),
                    ("Home / End", "Start, end of the ink"), ("⌘0  ⌘1", "Fit, actual size"), ("⌘2  ⌘3", "Fit width, everything"),
                ] + (model.isPaged ? [("⌘Return", "Insert a page")] : [])),
                ("Selection", selection), ("View", view), ("Files", [("⇧⌘N  ⌘N", "New sketch, new video"), ("⇧⌘I", "Add a picture or PDF"), ("⌘E", "Export as PDF")]),
            ]
        }
        return [
            ("Write", write),
            ("Clips", [
                (key(.newClip).isEmpty ? "Return" : key(.newClip) + " or Return", "New clip"), (key(.newClip).isEmpty ? "" : "⇧" + key(.newClip), "New board"), (key(.fixed), "Write fixed ink"),
                ("Page Up / Down", "Previous, next clip"), (key(.split), "Split at playhead"),
                ("⌘E", "Export changed clips"), ("⇧⌘E", "Export this clip"),
            ]),
            ("Play", [
                ("Space", "Play clip"), ("⇧Space", "Play whole board"),
                ("←  →", "Step stroke by stroke"), ("Home / End", "Start, end"), ("Esc", "Back to the end"),
            ]),
            ("Selection", selection), ("View", view),
        ]
    }

    var body: some View {
        let groups = groups
        ZStack {
            Color.black.opacity(0.5).onTapGesture { model.showsShortcuts = false }
            HStack(alignment: .top, spacing: 34) {
                column(groups[0..<2])
                column(groups[2..<5])
            }
            .padding(26)
            .background(Theme.panel, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.hairline))
        }
    }

    private func column(_ slice: ArraySlice<(String, [(String, String)])>) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(Array(slice), id: \.0) { title, rows in
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    // Without the ones that have no key any more.
                    ForEach(rows.filter { !$0.0.isEmpty }, id: \.1) { key, what in
                        HStack(spacing: 12) {
                            Text(key).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accent)
                                .frame(width: 104, alignment: .leading)
                            Text(what).font(Theme.label).foregroundStyle(Theme.secondary)
                                .frame(width: 150, alignment: .leading)
                        }
                    }
                }
            }
        }
    }
}
