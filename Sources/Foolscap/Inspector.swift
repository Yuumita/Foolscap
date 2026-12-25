import FoolscapCore
import SwiftUI

/// Everything the settings panel shows. Comparing this instead of observing the whole model means the
/// panel isn't rebuilt after every stroke, which would cost more than all the drawing put together.
struct InspectorState: Equatable {
    var kind: ProjectKind
    var tool: Tool
    var shape: ShapeKind
    var color: InkColor
    var pens: [SavedPen]
    var pen: PenStyle
    var pacing: Pacing
    var export: ExportSettings
    var exportFolder: String?
    var backdrop: Backdrop
    var customBackdrop: InkColor?
    var guideStrength: Float
    var paper: Paper
    var hasCustomPage: Bool
    var straightens: Bool
    var sensitivity: Straighten.Sensitivity
    var stripWidth: Float
    var pdf: PDFSettings
    var guides: Guides
    var guideSpacing: Float
    var aspect: CanvasAspect
    var dimsOtherClips: Bool
    var shapeOptions: ShapeOptions
    var graph: Graph
    var snaps: Bool
    var pinned: [ShapeKind]
    var keys: [String: String]
    var folded: Set<String>
    var symbols: [Symbol]
    var hasInkSelected: Bool
    /// The colours of several curves in a graph come from the set.
    var palette: [InkColor]

    init(_ model: EditorModel) {
        kind = model.project.kind
        tool = model.tool
        shape = model.shape
        color = model.color
        pens = Preferences.shared.pens
        pen = model.pen
        pacing = model.project.pacing
        export = model.project.export
        exportFolder = model.project.exportFolder
        backdrop = model.project.backdrop
        customBackdrop = model.project.customBackdrop
        guideStrength = model.project.guideStrength
        paper = model.project.paper
        hasCustomPage = model.project.customPage != nil
        straightens = Preferences.shared.straightens
        sensitivity = Preferences.shared.sensitivity
        stripWidth = model.project.stripWidth
        pdf = model.project.pdf
        guides = model.project.guides
        guideSpacing = model.project.guideSpacing
        aspect = model.project.aspect
        dimsOtherClips = model.dimsOtherClips
        shapeOptions = model.shapeOptions
        graph = model.graph
        snaps = model.snapsToGuides
        pinned = Preferences.shared.pinnedShapes
        keys = Preferences.shared.keys
        folded = Preferences.shared.folded
        symbols = model.symbols
        hasInkSelected = !model.selection.isEmpty && !model.selectedStrokes.isEmpty
        palette = Preferences.shared.palette
    }
}

struct Inspector: View, Equatable {
    let model: EditorModel
    let state: InspectorState

    init(model: EditorModel) {
        self.model = model
        state = InspectorState(model)
    }

    static func == (a: Inspector, b: Inspector) -> Bool { a.model === b.model && a.state == b.state }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if state.tool == .shape { shape }
                pen
                pens
                Fold("My symbols", state.folded) { SymbolGrid(model: model, symbols: state.symbols, hasSelection: state.hasInkSelected) }
                if state.kind == .clips { motion }
                canvas
                if state.kind == .clips { export } else { Fold("PDF", state.folded) { PDFOptions(model: model) } }
                Button(state.kind == .clips ? "Use for new videos" : "Use for new sketches") {
                    Preferences.shared.useAsTemplate(model.project)
                    model.say(state.kind == .clips ? "New videos start with these settings" : "New sketches start with these settings")
                }
                .buttonStyle(QuietButtonStyle())
                .help(state.kind == .clips ? "New videos will start with this motion, canvas and export" : "New sketches will start with this canvas and these PDF options")
            }
            .padding(16)
        }
        .scrollIndicators(.never)
        .frame(width: 252)
        .font(Theme.label)
        .controlSize(.small)
    }

    // MARK: Shapes

    private var shape: some View {
        Fold("Shapes", state.folded) {
            ShapePicker(current: state.shape, pinned: state.pinned) { model.use($0) }
            Text(state.shape.title).font(.system(size: 12, weight: .semibold))
            if state.shape == .graph { GraphSettings(model: model, graph: state.graph) }
            else { ShapeSettings(model: model, shape: state.shape, options: state.shapeOptions) }
            Toggle("Snap to the guides", isOn: Binding(get: { model.snapsToGuides }, set: { model.snapsToGuides = $0 }))
                .help("The ends of shapes jump to the nearest guide\(Preferences.shared.keyHint(.snap)). Hold ⌘ to do the opposite. Hold ⇧ for squares, circles and lines at 45°.")
            if state.snaps && state.guides == .none {
                Text("Choose guides under Canvas for this.").font(Theme.small).foregroundStyle(Theme.secondary)
            }
        }
    }

    // MARK: Pen

    private var pen: some View {
        Fold(state.tool == .eraser ? "Eraser" : state.tool == .highlighter ? "Highlighter" : "Pen", id: "Pen", state.folded) {
            switch state.tool {
            case .highlighter:
                Slide("Width", pen(\.highlighterWidth), 16...110) { "\(Int($0))" }
            case .eraser:
                Slide("Eraser size", pen(\.eraserRadius), 3...60) { "\(Int($0))" }
            default:
                Slide("Width", pen(\.width), 1.5...30) { String(format: "%.1f", $0) }
            }
            if state.tool != .eraser && state.tool != .highlighter {
                Row("Line") {
                    HStack(spacing: 2) {
                        ForEach(LineStyle.allCases) { style in
                            LineStyleButton(style: style, isOn: state.pen.lineStyle == style) { model.pen.lineStyle = style }
                        }
                    }
                }
            }
            if state.tool != .eraser && state.tool != .shape {
                if state.tool != .highlighter {
                    Row("Nib") {
                        Picker("", selection: Binding(get: { model.pen.nib }, set: { model.pen.nib = $0 })) {
                            Text("Round").tag(Nib.round)
                            Text("Calligraphy").tag(Nib.calligraphy)
                        }
                    }
                    .help("Calligraphy is thick one way and thin the other, like a flat nib")
                    Slide("Pressure", pen(\.pressureResponse), 0...1) { "\(Int($0 * 100))%" }
                        .help("How much pressing harder thickens the line")
                }
                Slide("Smoothing", pen(\.smoothing), 0...0.06) { "\(Int($0 / 0.06 * 100))%" }
                    .help("Irons out hand tremor without lag")
                Toggle("Straighten what I draw", isOn: Binding(get: { state.straightens }, set: { Preferences.shared.straightens = $0 }))
                    .help(state.tool == .highlighter ? "Large strokes that are almost straight become straight lines."
                        : "Large lines, circles, triangles and parallelograms become true ones. ⌘Z brings back your own stroke. Handwriting stays as it is.")
                if state.straightens {
                    Row("Sensitivity") {
                        Picker("", selection: Binding(get: { state.sensitivity }, set: { Preferences.shared.sensitivity = $0 })) {
                            ForEach(Straighten.Sensitivity.allCases) { Text($0.rawValue.capitalized).tag($0) }
                        }
                    }
                    .help("Low only straightens large, clear shapes. High also takes small and careless ones, and sometimes a letter.")
                }
            }
            PenMeter(monitor: model.penMonitor)
        }
    }

    /// Pens set up earlier, one click away.
    private var pens: some View {
        Fold("My pens", state.folded) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(state.pens) { saved in
                    Button { model.use(saved) } label: {
                        PenSample(pen: saved)
                            .frame(height: 30)
                            .frame(maxWidth: .infinity)
                            .background(Color(model.project.backdropColor), in: .rect(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(model.isUsing(saved) ? Theme.accent : Theme.outline, lineWidth: model.isUsing(saved) ? 2 : 1))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("Write with this pen. Right-click to remove it.")
                    .accessibilityLabel("Saved \(saved.isHighlighter ? "highlighter" : "pen")")
                    .contextMenu {
                        Button("Remove This Pen") { Preferences.shared.pens.removeAll { $0.id == saved.id } }
                    }
                }
                if state.pens.count < Preferences.mostPens {
                    Button { model.savePen() } label: {
                        Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
                            .frame(height: 30).frame(maxWidth: .infinity)
                            .background(Theme.raised, in: .rect(cornerRadius: 6))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("Keep the pen you are using now, with its colour and settings")
                    .accessibilityLabel("Keep this pen")
                }
            }
        }
    }

    private func pen(_ path: WritableKeyPath<PenStyle, Float>) -> Binding<Double> {
        Binding(get: { Double(model.pen[keyPath: path]) }, set: { model.pen[keyPath: path] = Float($0) })
    }

    // MARK: Motion

    private var motion: some View {
        Fold("Motion", state.folded) {
            Slide("Speed", model.binding(\.pacing.speed, "Change Speed").logarithmic, log2(0.25)...log2(6)) {
                String(format: "%.2g×", pow(2, $0))
            }
            .help("How fast the ink appears compared to how fast you wrote it")
            Slide("Even pace", model.binding(\.pacing.evenness, "Change Pace"), 0...1) { "\(Int($0 * 100))%" }
                .help("0% keeps the rhythm of your hand. 100% moves the pen at one constant speed.")
            Slide("Pen lift", model.binding(\.pacing.penLift, "Change Pen Lift"), 0...0.3) { "\(Int($0 * 1000)) ms" }
                .help("Time between one stroke and the next. Your real pauses are never kept.")
        }
    }

    // MARK: Canvas

    private var canvas: some View {
        Fold("Canvas", state.folded) {
            if state.kind == .sketch {
                Row("Paper") {
                    Picker("", selection: model.binding(\.paper, "Change Paper")) {
                        Text("Endless page").tag(Paper.strip)
                        Text("Endless canvas").tag(Paper.endless)
                        Divider()
                        Text("A4 pages").tag(Paper.a4)
                        Text("Letter pages").tag(Paper.letter)
                        Text("Wide pages").tag(Paper.wide)
                        if state.hasCustomPage { Text("Pages like the PDF").tag(Paper.custom) }
                    }
                }
                .help("An endless page has a fixed width and goes on downwards. Switching only changes the paper: your ink stays where it is.")
                if state.paper == .strip {
                    Slide("Page width", model.binding(\.stripWidth, "Change Page Width").double,
                          Double(Project.stripWidths.range.lowerBound)...Double(Project.stripWidths.range.upperBound)) { "\(Int($0))" }
                        .help("An A4 page is 1240 wide")
                }
            }
            Row("Backdrop") {
                HStack(spacing: 5) {
                    ForEach(Backdrop.allCases) { backdrop in
                        backdropButton(backdrop.color, isOn: state.customBackdrop == nil && state.backdrop == backdrop, backdrop.rawValue.capitalized) {
                            model.setBackdrop(backdrop)
                        }
                    }
                    backdropButton(state.customBackdrop, isOn: state.customBackdrop != nil, "Any colour") {
                        ColourPanel.shared.open(model.project.backdropColor) { [weak model] in
                            // Not to a file that is out of sight by now.
                            if let model, model.window != nil { model.setBackdrop($0) }
                        }
                    }
                }
            }
            .help(state.kind == .clips ? "Only for writing on. Transparent exports never include it." : "The colour of the sheet")
            Row("Guides") {
                Picker("", selection: model.binding(\.guides, "Change Guides")) {
                    Text("None").tag(Guides.none)
                    Text("Dots").tag(Guides.dots)
                    Text("Lines").tag(Guides.lines)
                    Text("Grid").tag(Guides.grid)
                    Text("Graph paper").tag(Guides.graph)
                    Text("Isometric").tag(Guides.isometric)
                }
            }
            if state.guides != .none {
                Slide("Spacing", model.binding(\.guideSpacing, "Change Guide Spacing").double, 20...160) { "\(Int($0))" }
                Slide("Strength", model.binding(\.guideStrength, "Change Guide Strength").double, 0.3...3) { "\(Int($0 * 100))%" }
            }
            if state.kind == .clips { frameSettings }
        }
    }

    private func backdropButton(_ color: InkColor?, isOn: Bool, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            let shape = RoundedRectangle(cornerRadius: 5)
            Group {
                if let color { shape.fill(Color(color)) }
                else { shape.fill(LinearGradient(colors: [.red, .yellow, .green, .blue, .purple], startPoint: .leading, endPoint: .trailing)) }
            }
            .overlay(shape.strokeBorder(isOn ? Theme.accent : Theme.outline, lineWidth: isOn ? 2 : 1))
            .frame(width: 21, height: 18)
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var frameSettings: some View {
        Group {
            Row("Frame") {
                Picker("", selection: model.binding(\.aspect, "Change Frame")) {
                    ForEach(CanvasAspect.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            Toggle("Dim other clips", isOn: Binding(
                get: { model.dimsOtherClips },
                set: {
                    model.dimsOtherClips = $0
                    model.invalidateCanvas()
                }))
        }
    }

    // MARK: Export

    private var export: some View {
        Fold("Export", state.folded) {
            Row("Format") {
                Picker("", selection: model.binding(\.export.format, "Change Format")) {
                    Text("ProRes 4444").tag(ExportFormat.prores4444)
                    Text("HEVC with alpha").tag(ExportFormat.hevcAlpha)
                    Text("H.264, no alpha").tag(ExportFormat.h264)
                }
            }
            if state.export.format == .prores4444 {
                Row("Alpha") {
                    Picker("", selection: model.binding(\.export.alpha, "Change Alpha")) {
                        Text("Straight").tag(AlphaStyle.straight)
                        Text("Premultiplied").tag(AlphaStyle.premultiplied)
                    }
                }
                .help("If ink has a dark or jagged rim in your editor, switch this, or set the clip's alpha mode there to match.")
            }
            Row("Size") {
                Picker("", selection: model.binding(\.export.shortSide, "Change Size")) {
                    ForEach([1080, 1440, 2160], id: \.self) { side in
                        let size = pixels(side)
                        Text(verbatim: "\(size.width) × \(size.height)").tag(side)
                    }
                }
            }
            Row("Frame rate") {
                Picker("", selection: model.binding(\.export.frameRate, "Change Frame Rate")) {
                    ForEach(FrameRate.allCases) { Text("\($0.rawValue) fps").tag($0) }
                }
            }
            .help("Match your editor's timeline")
            Slide("Hold at end", model.binding(\.export.hold, "Change Hold"), 0...20) { String(format: "%.1f s", $0) }
                .help("How long the finished writing stays on screen. Trim it in your editor.")
            Toggle("Start with earlier clips visible", isOn: model.binding(\.export.includeEarlier, "Change Export"))
                .help("Off: each clip has only its own ink, for stacking on separate tracks. On: each clip continues from the one before, for a single track.")
            Button { model.chooseExportFolder() } label: {
                HStack {
                    Text("Folder").foregroundStyle(Theme.text)
                    Spacer()
                    Text(folderName).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(Theme.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(state.exportFolder ?? "Movies/Foolscap, in a folder named after this project")
        }
    }

    private var folderName: String {
        state.exportFolder.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Movies/Foolscap"
    }

    private func pixels(_ side: Int) -> (width: Int, height: Int) {
        var settings = state.export
        settings.shortSide = side
        return settings.pixelSize(for: state.aspect)
    }
}

/// Shows that the tablet and its pressure are getting through.
private struct PenMeter: View {
    @ObservedObject var monitor: PenMonitor

    var body: some View {
        HStack(spacing: 8) {
            Text(monitor.isTablet ? "Tablet connected" : "No pen seen yet")
                .foregroundStyle(Theme.secondary)
            Spacer()
            PressureBar(monitor: monitor, color: NSColor(Theme.accent))
                .background(Theme.raised)
                .clipShape(.capsule)
                .frame(width: 84, height: 5)
                .accessibilityLabel("Pen pressure")
        }
        .font(Theme.small)
        .help("The bar follows your pen's pressure as you write")
    }
}

/// Follows the pen without SwiftUI, which would lay out the whole panel for every step.
private struct PressureBar: NSViewRepresentable {
    let monitor: PenMonitor
    let color: NSColor

    final class Bar: NSView {
        private let fill = CALayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            fill.actions = ["bounds": NSNull(), "position": NSNull(), "backgroundColor": NSNull()]
            layer?.addSublayer(fill)
        }
        required init?(coder: NSCoder) { fatalError("Not used") }

        func show(_ pressure: Float) {
            fill.cornerRadius = bounds.height / 2
            fill.frame = CGRect(x: 0, y: 0, width: bounds.width * CGFloat(min(1, max(0, pressure))), height: bounds.height)
        }
        func paint(_ color: NSColor) { fill.backgroundColor = color.cgColor }
    }

    func makeNSView(context: Context) -> Bar { Bar() }
    func updateNSView(_ bar: Bar, context: Context) {
        bar.paint(color)
        monitor.showPressure = { [weak bar] in bar?.show($0) }
    }
}

// MARK: Building blocks

/// Shows the line itself rather than a symbol for it.
private struct LineStyleButton: View {
    let style: LineStyle
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Path { path in
                path.move(to: CGPoint(x: 7, y: 11))
                path.addLine(to: CGPoint(x: 29, y: 11))
            }
            .stroke(isOn ? Theme.onAccent : Theme.text, style: StrokeStyle(
                lineWidth: 2.5, lineCap: .round, dash: style == .solid ? [] : style == .dashed ? [4, 5] : [0.01, 5.5]))
            .frame(width: 36, height: 22)
            .background(isOn ? Theme.accent : Theme.raised, in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(style.rawValue.capitalized)
        .accessibilityLabel("\(style.rawValue.capitalized) line")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A short squiggle in a saved pen's colour, thickness and style.
private struct PenSample: View {
    let pen: SavedPen

    var body: some View {
        Canvas { context, size in
            let width = CGFloat(pen.isHighlighter ? pen.style.highlighterWidth / 5 : pen.style.width / 1.8)
            var path = Path()
            path.move(to: CGPoint(x: 8, y: size.height * 0.62))
            path.addCurve(to: CGPoint(x: size.width - 8, y: size.height * 0.4),
                          control1: CGPoint(x: size.width * 0.35, y: -size.height * 0.1),
                          control2: CGPoint(x: size.width * 0.6, y: size.height * 1.15))
            let line = min(14, max(1.2, width))
            let dash: [CGFloat] = switch pen.style.lineStyle {
            case .solid: []
            case .dashed: [line * 1.6, line * 2.4]
            case .dotted: [0.01, line * 1.9]
            }
            context.stroke(path, with: .color(Color(pen.color).opacity(pen.isHighlighter ? 0.45 : 1)),
                           style: StrokeStyle(lineWidth: line, lineCap: pen.isHighlighter ? .butt : .round, dash: pen.isHighlighter ? [] : dash))
        }
    }
}

/// A part of the settings panel that folds up with a click on its title.
struct Fold<Content: View>: View {
    let title: String
    let id: String
    let folded: Set<String>
    @ViewBuilder let content: Content
    @State private var hovering = false

    init(_ title: String, id: String? = nil, _ folded: Set<String>, @ViewBuilder content: () -> Content) {
        self.title = title
        self.id = id ?? title
        self.folded = folded
        self.content = content()
    }

    var body: some View {
        let isFolded = folded.contains(id)
        VStack(alignment: .leading, spacing: 10) {
            Button {
                if isFolded { Preferences.shared.folded.remove(id) } else { Preferences.shared.folded.insert(id) }
            } label: {
                HStack {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.secondary)
                        .rotationEffect(.degrees(isFolded ? -90 : 0))
                        .opacity(isFolded || hovering ? 1 : 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .accessibilityLabel("\(title), \(isFolded ? "folded" : "open")")
            if !isFolded { content }
        }
    }
}

struct Section<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 13, weight: .semibold))
            content
        }
    }
}

struct Row<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            content.labelsHidden().fixedSize()
        }
        .frame(minHeight: 20)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

private struct Slide: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: (Double) -> String

    init(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, format: @escaping (Double) -> String) {
        self.title = title
        _value = value
        self.range = range
        self.format = format
    }

    var body: some View {
        VStack(spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value)).font(Theme.small.monospacedDigit()).foregroundStyle(Theme.secondary)
            }
            Slider(value: $value, in: range).accessibilityLabel(title)
        }
    }
}

extension Binding where Value == Float {
    fileprivate var double: Binding<Double> {
        Binding<Double>(get: { Double(wrappedValue) }, set: { wrappedValue = Float($0) })
    }
}

extension Binding where Value == Double {
    /// Lets a slider work in octaves, so half and double speed are equally far from normal.
    fileprivate var logarithmic: Binding<Double> {
        Binding<Double>(
            get: { log2(Swift.max(0.01, wrappedValue)) },
            // Settle exactly on normal speed when close to it.
            set: { wrappedValue = abs($0) < 0.08 ? 1 : pow(2, $0) })
    }
}
