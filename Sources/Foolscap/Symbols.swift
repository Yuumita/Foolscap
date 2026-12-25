import AppKit
import FoolscapCore
import SwiftUI

/// Something you wrote once and want to use again.
struct Symbol: Codable, Identifiable, Equatable {
    var id = UUID()
    var strokes: [Stroke]

    static func == (a: Symbol, b: Symbol) -> Bool { a.id == b.id }
    var bounds: CGRect { strokes.reduce(CGRect.null) { $0.union($1.bounds) } }
}

/// Your symbols, the same in every file. Sketches and videos have ink of their own kind, so each has a collection of its own.
final class SymbolStore: ObservableObject {
    static let shared = SymbolStore(folder: standardFolder)
    static let most = 48

    @Published private(set) var symbols: [ProjectKind: [Symbol]] = [:]
    private let folder: URL

    private static var standardFolder: URL {
        #if DEBUG
        if let folder = Harness.folder { return folder.appendingPathComponent("Symbols") }
        #endif
        return URL.applicationSupportDirectory.appendingPathComponent("Foolscap", isDirectory: true)
    }

    init(folder: URL) {
        self.folder = folder
        for kind in ProjectKind.allCases {
            let url = file(kind)
            guard let data = try? Data(contentsOf: url) else { continue }
            if let all = try? JSONDecoder().decode([Symbol].self, from: data) {
                symbols[kind] = all.filter { !$0.strokes.isEmpty }
            } else {
                // Out of the way instead of written over.
                let aside = folder.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent) \(Int(Date().timeIntervalSince1970)).damaged")
                try? FileManager.default.moveItem(at: url, to: aside)
            }
        }
    }

    static func fileName(_ kind: ProjectKind) -> String { kind == .sketch ? "Sketch symbols.json" : "Video symbols.json" }
    private func file(_ kind: ProjectKind) -> URL { folder.appendingPathComponent(Self.fileName(kind)) }

    func all(_ kind: ProjectKind) -> [Symbol] { symbols[kind] ?? [] }

    func add(_ strokes: [Stroke], _ kind: ProjectKind) throws { try save(all(kind) + [Symbol(strokes: strokes)], kind) }
    func remove(_ id: UUID, _ kind: ProjectKind) throws { try save(all(kind).filter { $0.id != id }, kind) }
    func moveToFront(_ id: UUID, _ kind: ProjectKind) throws {
        try save(all(kind).filter { $0.id == id } + all(kind).filter { $0.id != id }, kind)
    }

    /// What is on screen is always what is on the disk.
    private func save(_ all: [Symbol], _ kind: ProjectKind) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(all).write(to: file(kind), options: .atomic)
        symbols[kind] = all
    }
}

extension EditorModel {
    var symbols: [Symbol] { SymbolStore.shared.all(project.kind) }

    func keepAsSymbol() {
        let strokes = selectedStrokes
        guard !strokes.isEmpty else { return say("Select some ink first.") }
        guard symbols.count < SymbolStore.most else { return say("There is room for \(SymbolStore.most) symbols. Right-click one to remove it.") }
        if trying({ try SymbolStore.shared.add(strokes.map { $0.fixed(false) }, project.kind) }) { say("Kept. You find it under My symbols, in every \(isSketch ? "sketch" : "video").") }
    }

    func removeSymbol(_ symbol: Symbol) { trying { try SymbolStore.shared.remove(symbol.id, project.kind) } }
    func moveSymbolToFront(_ symbol: Symbol) { trying { try SymbolStore.shared.moveToFront(symbol.id, project.kind) } }

    @discardableResult
    private func trying(_ body: () throws -> Void) -> Bool {
        do { try body() } catch {
            say("Your symbols can’t be saved: \(error.localizedDescription)", problem: true)
            return false
        }
        return true
    }
}

/// The symbols of this kind of file, one click away.
struct SymbolGrid: View {
    let model: EditorModel
    let symbols: [Symbol]
    let hasSelection: Bool

    var body: some View {
        if !symbols.isEmpty {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(Array(symbols.enumerated()), id: \.element.id) { i, symbol in
                    Button { model.insert(symbol) } label: {
                        SymbolPicture(symbol: symbol, paper: model.project.backdropColor)
                            .frame(height: 40)
                            .frame(maxWidth: .infinity)
                            .background(Color(model.project.backdropColor), in: .rect(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.outline))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("Put this on the canvas. Right-click for more.")
                    .accessibilityLabel("Symbol \(i + 1)")
                    .contextMenu {
                        Button("Move to the Front") { model.moveSymbolToFront(symbol) }.disabled(i == 0)
                        Button("Remove This Symbol") { model.removeSymbol(symbol) }
                    }
                }
            }
        }
        Button { model.keepAsSymbol() } label: { Label("Keep the selection", systemImage: "plus") }
            .buttonStyle(QuietButtonStyle())
            .disabled(!hasSelection)
            .help("Select ink with the lasso (S) first. It is then one click away in every \(model.isSketch ? "sketch" : "video").")
    }
}

private struct SymbolPicture: View {
    let symbol: Symbol
    let paper: InkColor

    var body: some View {
        Canvas { context, size in
            let box = symbol.bounds
            guard !box.isNull, box.width.isFinite, box.height.isFinite else { return }
            let room = CGSize(width: size.width - 10, height: size.height - 8)
            let scale = min(room.width / max(box.width, 1), room.height / max(box.height, 1), 0.6)
            context.translateBy(x: size.width / 2 - box.midX * scale, y: size.height / 2 - box.midY * scale)
            for stroke in symbol.strokes.sorted(by: { ($0.kind == .highlighter ? 0 : 1) < ($1.kind == .highlighter ? 0 : 1) }) {
                var points = stroke.points.map { CGPoint(x: CGFloat($0.x) * scale, y: CGFloat($0.y) * scale) }
                if points.count == 1 { points.append(CGPoint(x: points[0].x + 0.01, y: points[0].y)) }
                context.stroke(Path { $0.addLines(points) }, with: .color(Color(stroke.visible(on: paper).color).opacity(Double(stroke.opacity))),
                               style: StrokeStyle(lineWidth: max(1, CGFloat(stroke.width) * scale), lineCap: .round, lineJoin: .round))
            }
        }
    }
}
