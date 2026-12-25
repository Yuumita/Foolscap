import FoolscapCore
import SwiftUI

extension ShapeKind {
    var title: String {
        switch self {
        case .line: "Line"
        case .arrow: "Arrow"
        case .doubleArrow: "Double arrow"
        case .curvedArrow: "Curved arrow"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        case .triangle: "Triangle"
        case .rightTriangle: "Right triangle"
        case .polygon: "Polygon"
        case .angle: "Angle"
        case .graph: "Graph of a formula"
        case .axes: "Axes"
        case .numberLine: "Number line"
        case .axes3D: "Axes in 3D"
        case .grid: "Grid"
        case .brackets: "Matrix brackets"
        case .brace: "Brace"
        case .cube: "Box"
        case .cylinder: "Cylinder"
        case .sphere: "Sphere"
        }
    }

    /// What dragging does, where that isn't obvious.
    var hint: String? {
        switch self {
        case .angle: "Drag from the corner. ⇧ keeps to steps of 15°, and 90° gets a square."
        case .brace: "Drag along what it holds. The tip is on the right of the way you go."
        case .curvedArrow: "It bends to the left of the way you go."
        case .graph: "Drag a box on the canvas for it."
        case .axes3D: "Drag from the origin."
        default: nil
        }
    }

    var command: Command { Command(rawValue: rawValue)! }
}

/// The shape itself in small, drawn by the same code that draws the ink.
struct ShapeIcon: View {
    let kind: ShapeKind
    var size: CGFloat = 20

    private static var cache: [ShapeKind: [(path: Path, isDashed: Bool)]] = [:]

    private static func lines(_ kind: ShapeKind) -> [(path: Path, isDashed: Bool)] {
        if let known = cache[kind] { return known }
        // On a sheet of 240 by 240, so that arrow heads are as large as in real ink.
        var options = ShapeOptions()
        options.tickSpacing = kind == .numberLine ? 62 : 0
        let (a, b): (SIMD2<Float>, SIMD2<Float>) = switch kind {
        case .rectangle, .grid: (SIMD2(20, 40), SIMD2(220, 200))
        case .brackets: (SIMD2(40, 25), SIMD2(200, 215))
        case .numberLine: (SIMD2(5, 120), SIMD2(235, 120))
        case .brace: (SIMD2(150, 15), SIMD2(150, 225))
        case .axes3D: (SIMD2(95, 145), SIMD2(225, 145))
        case .angle: (SIMD2(25, 195), SIMD2(155, 45))
        case .curvedArrow: (SIMD2(20, 175), SIMD2(220, 175))
        case .cylinder: (SIMD2(45, 15), SIMD2(195, 225))
        case .line, .arrow, .doubleArrow: (SIMD2(30, 210), SIMD2(210, 30))
        default: (SIMD2(20, 20), SIMD2(220, 220))
        }
        var strokes = kind.strokes(from: a, to: b, regular: false, color: InkColor(hex: 0), width: 15, lineStyle: .solid, options: options)
        if kind == .graph {
            var graph = Graph()
            graph.showsTicks = false
            (graph.formulas, graph.left, graph.right, graph.bottom, graph.top) = (["1.6 sin 1.6x"], "-3", "3", "-3", "3")
            strokes = graph.strokes(graph.curves(), in: CGRect(x: 10, y: 10, width: 220, height: 220), colors: [InkColor(hex: 0)], axis: InkColor(hex: 0), width: 15, lineStyle: .solid)
        }
        let lines = strokes.map { stroke in
            (Path { path in path.addLines(stroke.points.map { CGPoint(x: CGFloat($0.x) / 240, y: CGFloat($0.y) / 240) }) }, stroke.lineStyle != .solid)
        }
        cache[kind] = lines
        return lines
    }

    var body: some View {
        ZStack {
            ForEach(Array(Self.lines(kind).enumerated()), id: \.offset) { _, line in
                line.path.applying(CGAffineTransform(scaleX: size, y: size))
                    .stroke(style: StrokeStyle(lineWidth: size / 14, lineCap: .round, lineJoin: .round, dash: line.isDashed ? [size / 14, size / 7] : []))
            }
        }
        .frame(width: size, height: size)
    }
}

/// A square button with a shape on it.
struct ShapeButton: View {
    let kind: ShapeKind
    let help: String
    var isOn = false
    var size: CGFloat = 34
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ShapeIcon(kind: kind, size: size * 0.6)
                .foregroundStyle(isOn ? Theme.onAccent : Theme.text)
                .frame(width: size, height: size)
                .background(isOn ? Theme.accent : hovering ? Theme.raised : .clear, in: .rect(cornerRadius: 7))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Every shape there is. A right click keeps one in the tool bar.
struct ShapePicker: View {
    let current: ShapeKind?
    let pinned: [ShapeKind]
    let choose: (ShapeKind) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 5), spacing: 2) {
            ForEach(ShapeKind.allCases) { kind in
                ShapeButton(kind: kind, help: kind.title + Preferences.shared.keyHint(kind.command), isOn: kind == current, size: 40) { choose(kind) }
                    .contextMenu {
                        if pinned.contains(kind) {
                            Button("Remove from the Tool Bar") { Preferences.shared.pinnedShapes.removeAll { $0 == kind } }
                        } else {
                            Button("Keep in the Tool Bar") { Preferences.shared.pin(kind) }
                        }
                    }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shapes")
    }
}

/// What can be set about the shape in hand.
struct ShapeSettings: View {
    let model: EditorModel
    let shape: ShapeKind
    let options: ShapeOptions

    private func option<T>(_ path: WritableKeyPath<ShapeOptions, T>) -> Binding<T> {
        Binding(get: { model.shapeOptions[keyPath: path] }, set: { model.shapeOptions[keyPath: path] = $0 })
    }

    var body: some View {
        switch shape {
        case .polygon: count("Sides", \.sides, ShapeOptions.sides)
        case .grid:
            count("Rows", \.rows, ShapeOptions.cells)
            count("Columns", \.columns, ShapeOptions.cells)
        case .brackets:
            Row("Brackets") {
                Picker("", selection: option(\.brackets)) {
                    Text("[ Square ]").tag(ShapeOptions.Brackets.square)
                    Text("( Round )").tag(ShapeOptions.Brackets.round)
                    Text("| Bars |").tag(ShapeOptions.Brackets.bars)
                }
            }
        case .axes:
            Toggle("Only up and to the right", isOn: option(\.isQuadrant))
            marks
        case .numberLine: marks
        default: EmptyView()
        }
        if let hint = shape.hint { Text(hint).font(Theme.small).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true) }
    }

    private var marks: some View {
        Row("Marks") {
            Picker("", selection: option(\.tickSpacing)) {
                Text("None").tag(Float(0))
                Text("Close").tag(Float(30))
                Text("Normal").tag(Float(60))
                Text("Far apart").tag(Float(120))
                if ![0, 30, 60, 120].contains(options.tickSpacing) { Text("\(Int(options.tickSpacing))").tag(options.tickSpacing) }
            }
        }
    }

    private func count(_ title: String, _ path: WritableKeyPath<ShapeOptions, Int>, _ range: ClosedRange<Int>) -> some View {
        Row(title) {
            HStack(spacing: 0) {
                IconButton(symbol: "minus", help: "Fewer \(title.lowercased())", size: 24) { model.shapeOptions[keyPath: path] -= 1 }
                    .disabled(options[keyPath: path] <= range.lowerBound)
                Text("\(options[keyPath: path])").font(Theme.digits).frame(width: 24)
                IconButton(symbol: "plus", help: "More \(title.lowercased())", size: 24) { model.shapeOptions[keyPath: path] += 1 }
                    .disabled(options[keyPath: path] >= range.upperBound)
            }
        }
    }
}

/// Formulas and what is shown around them.
struct GraphSettings: View {
    let model: EditorModel
    let graph: Graph

    private static let examples: [(String, (inout Graph) -> Void)] = [
        ("Parabola  y = x²", { $0.formulas = ["y = x^2"]; $0.setRange("-3", "3", "-1", "9") }),
        ("Waves  sin x, cos x", { $0.formulas = ["sin x", "cos x"]; $0.setRange("-2pi", "2pi", "-2", "2") }),
        ("Bell curve", { $0.formulas = ["e^(-x^2/2)"]; $0.setRange("-4", "4", "-0.2", "1.2") }),
        ("Hyperbola  y = 1/x", { $0.formulas = ["1/x"]; $0.setRange("-5", "5", "-5", "5") }),
        ("Unit circle", { $0.formulas = ["x^2 + y^2 = 1"]; $0.setRange("-1.5", "1.5", "-1.5", "1.5"); $0.isEven = true }),
        ("Elliptic curve", { $0.formulas = ["y^2 = x^3 - x + 1"]; $0.setRange("-3", "3", "-4", "4") }),
        ("Cardioid  r = 1 - sin θ", { $0.formulas = ["r = 1 - sin θ"]; $0.setRange("-2", "2", "-2.5", "1"); ($0.from, $0.to) = ("0", "2pi"); $0.isEven = true }),
        ("Loops  (cos 3t, sin 2t)", { $0.formulas = ["(cos 3t, sin 2t)"]; $0.setRange("-1.5", "1.5", "-1.5", "1.5"); ($0.from, $0.to) = ("0", "2pi"); $0.isEven = true }),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(graph.formulas.indices, id: \.self) { formula($0) }
            HStack(spacing: 6) {
                if graph.formulas.count < Graph.mostFormulas {
                    Button { model.graph.formulas.append("") } label: { Label("Formula", systemImage: "plus") }
                        .help("Draw another curve in the same graph")
                }
                Menu {
                    ForEach(Self.examples, id: \.0) { example in Button(example.0) { example.1(&model.graph) } }
                } label: { Text("Examples") }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .fixedSize()
            }
            .buttonStyle(QuietButtonStyle())
        }
        range("x", \.left, \.right, isGood: graph.x != nil)
        range("y", \.bottom, \.top, isGood: graph.y != nil)
        if graph.usesT { range("θ or t", \.from, \.to, isGood: graph.t != nil) }
        Button("Fit y to the curves") { model.graph.fitHeight() }
            .buttonStyle(QuietButtonStyle())
            .help("Choose the lowest and highest y so that everything shows")
        Toggle("Show the axes", isOn: toggle(\.showsAxes))
        if graph.showsAxes { Toggle("With marks", isOn: toggle(\.showsTicks)) }
        Toggle("Show a grid", isOn: toggle(\.showsGrid))
        Toggle("Same scale both ways", isOn: toggle(\.isEven)).help("Keeps circles round")
        if !model.isSketch, graph.showsAxes || graph.showsGrid {
            Toggle("Axes there from the start", isOn: toggle(\.fixesAxes)).help("Only the curves draw themselves")
        }
        Button("Draw it here") { model.drawGraphInTheMiddle() }
            .buttonStyle(QuietButtonStyle(prominent: true))
            .disabled(!model.canDrawGraph)
            .help("Puts the graph in the middle of what you see. Or drag a box on the canvas.")
    }

    private func toggle(_ path: WritableKeyPath<Graph, Bool>) -> Binding<Bool> {
        Binding(get: { model.graph[keyPath: path] }, set: { model.graph[keyPath: path] = $0 })
    }

    @ViewBuilder private func formula(_ i: Int) -> some View {
        HStack(spacing: 6) {
            Circle().fill(Color(model.graphColors[min(i, model.graphColors.count - 1)])).overlay(Circle().strokeBorder(Theme.outline)).frame(width: 10, height: 10)
            FormulaField(title: "Formula \(i + 1)", prompt: "sin x", text: Binding(
                get: { model.graph.formulas.indices.contains(i) ? model.graph.formulas[i] : "" },
                set: { if model.graph.formulas.indices.contains(i) { model.graph.formulas[i] = $0 } }), model: model)
            if graph.formulas.count > 1 {
                IconButton(symbol: "xmark", help: "Remove formula \(i + 1)", size: 20) {
                    if model.graph.formulas.indices.contains(i), model.graph.formulas.count > 1 { model.graph.formulas.remove(at: i) }
                }
            }
        }
        if let problem = Graph.problem(with: graph.formulas[i]) {
            Text(problem).font(Theme.small).foregroundStyle(Theme.bad).fixedSize(horizontal: false, vertical: true).padding(.leading, 16)
        }
    }

    private func range(_ name: String, _ low: WritableKeyPath<Graph, String>, _ high: WritableKeyPath<Graph, String>, isGood: Bool) -> some View {
        Row(name) {
            HStack(spacing: 6) {
                FormulaField(title: "\(name) from", prompt: "", text: text(low), model: model, isGood: isGood).frame(width: 62)
                Text("to").foregroundStyle(Theme.secondary)
                FormulaField(title: "\(name) to", prompt: "", text: text(high), model: model, isGood: isGood).frame(width: 62)
            }
        }
        .help("Numbers such as -5, 1/2 or 2pi")
    }

    private func text(_ path: WritableKeyPath<Graph, String>) -> Binding<String> {
        Binding(get: { model.graph[keyPath: path] }, set: { model.graph[keyPath: path] = $0 })
    }
}

extension Graph {
    fileprivate mutating func setRange(_ left: String, _ right: String, _ bottom: String, _ top: String) {
        (self.left, self.right, self.bottom, self.top) = (left, right, bottom, top)
        isEven = false
    }
}

private struct FormulaField: View {
    let title: String
    let prompt: String
    @Binding var text: String
    let model: EditorModel
    var isGood = true

    var body: some View {
        TextField(title, text: $text, prompt: Text(prompt))
            .textFieldStyle(.plain)
            .labelsHidden()
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(isGood ? Theme.text : Theme.bad)
            .padding(.horizontal, 7)
            .frame(height: 24)
            .background(Theme.raised, in: .rect(cornerRadius: 6))
            .onSubmit { model.focusCanvas() }
            .onExitCommand { model.focusCanvas() }
            .accessibilityLabel(title)
    }
}
