import AppKit
import FoolscapCore
import SwiftUI

/// How the pen feels. Remembered between launches.
struct PenStyle: Codable, Equatable {
    var width: Float = 7
    var highlighterWidth: Float = 44
    var eraserRadius: Float = 12
    var pressureResponse: Float = 0.6
    var smoothing: Float = 0.018
    var nib: Nib = .round
    var lineStyle: LineStyle = .solid

    init() {}

    /// Tolerates settings saved by earlier versions, so an update never resets anyone's pen.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let standard = PenStyle()
        width = try c.decodeIfPresent(Float.self, forKey: .width) ?? standard.width
        highlighterWidth = try c.decodeIfPresent(Float.self, forKey: .highlighterWidth) ?? standard.highlighterWidth
        eraserRadius = try c.decodeIfPresent(Float.self, forKey: .eraserRadius) ?? standard.eraserRadius
        pressureResponse = try c.decodeIfPresent(Float.self, forKey: .pressureResponse) ?? standard.pressureResponse
        smoothing = try c.decodeIfPresent(Float.self, forKey: .smoothing) ?? standard.smoothing
        nib = try c.decodeIfPresent(Nib.self, forKey: .nib) ?? .round
        lineStyle = try c.decodeIfPresent(LineStyle.self, forKey: .lineStyle) ?? .solid
    }
}

/// A pen you set up once and pick again with one click.
struct SavedPen: Codable, Equatable, Identifiable {
    var id = UUID()
    var isHighlighter: Bool
    var style: PenStyle
    var color: InkColor
}

/// Nine inks. The ready-made sets never change; your own are kept until you delete them.
struct ColorSet: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var colors: [InkColor]
}

/// Where the map of a sketch, or its pages, are shown.
enum MapPlace: String, CaseIterable, Identifiable {
    case library, settings, hidden
    var id: String { rawValue }
}

enum PointerStyle: String, CaseIterable, Identifiable {
    case dot, crosshair, arrow
    var id: String { rawValue }
}

enum InterfaceTheme: String, CaseIterable, Identifiable {
    case slate, midnight, ocean, forest, plum, light, sand, rose
    var id: String { rawValue }
}

enum Accent: String, CaseIterable, Identifiable {
    case amber, coral, pink, violet, blue, teal, green, plain
    var id: String { rawValue }
}

/// Choices that belong to the person rather than to a file. Shared by every window.
final class Preferences: ObservableObject {
    static let shared = Preferences()
    private let store = UserDefaults.standard

    @Published var theme: InterfaceTheme { didSet { store.set(theme.rawValue, forKey: "theme"); colors = ThemeColors(theme, accent) } }
    @Published var accent: Accent { didSet { store.set(accent.rawValue, forKey: "accent"); colors = ThemeColors(theme, accent) } }
    @Published private(set) var colors: ThemeColors
    @Published var toolsOnRight: Bool { didSet { store.set(toolsOnRight, forKey: "toolsOnRight") } }
    @Published var pointer: PointerStyle { didSet { store.set(pointer.rawValue, forKey: "pointer") } }
    @Published var showsLibrary: Bool { didSet { store.set(showsLibrary, forKey: "showsLibrary") } }
    @Published var libraryWidth: Double { didSet { store.set(libraryWidth, forKey: "libraryWidth") } }
    static let libraryWidths = 200.0...420.0
    static let usualLibraryWidth = 240.0
    @Published var mapPlace: MapPlace { didSet { store.set(mapPlace.rawValue, forKey: "mapPlace") } }
    /// Show pages one at a time, like a notebook, instead of below one another.
    @Published var flipsPages: Bool { didSet { store.set(flipsPages, forKey: "flipsPages") } }
    /// Keep a small toolbar when everything else is hidden.
    @Published var showsFocusBar: Bool { didSet { store.set(showsFocusBar, forKey: "showsFocusBar") } }
    /// The inks in use: the colours of the current set.
    @Published private(set) var palette: [InkColor] { didSet { write(palette, "palette") } }
    @Published private(set) var ownColorSets: [ColorSet] { didSet { write(ownColorSets, "colorSets") } }
    @Published private(set) var colorSetID: String { didSet { store.set(colorSetID, forKey: "colorSet") } }
    /// Single keys that were changed, by command. An empty one was taken away.
    @Published var keys: [String: String] { didSet { store.set(keys, forKey: "keys") } }
    /// Turn lines and simple shapes drawn by hand into true ones.
    @Published var straightens: Bool { didSet { store.set(straightens, forKey: "straightens") } }
    /// How readily it does that.
    @Published var sensitivity: Straighten.Sensitivity { didSet { store.set(sensitivity.rawValue, forKey: "sensitivity") } }
    /// Shapes with a button of their own in the tool bar.
    @Published var pinnedShapes: [ShapeKind] { didSet { store.set(pinnedShapes.map(\.rawValue), forKey: "pinnedShapes") } }
    static let mostPinnedShapes = 4
    /// Parts of the settings panel that are folded up.
    @Published var folded: Set<String> { didSet { store.set(folded.sorted(), forKey: "folded") } }
    @Published var pens: [SavedPen] { didSet { write(pens, "pens") } }

    static let defaultPalette = EditorModel.palette.map(\.color)
    /// Swatches in the tool rail. Keys 1 to 9 pick them.
    static let paletteSize = 9
    static let mostPens = 10

    static let readyMadeColorSets: [ColorSet] = [
        ("Classic", defaultPalette),
        ("Chalk", [0xF4F1E8, 0xF7E39A, 0xF5BE8B, 0xEE9A9A, 0xE8AFCF, 0xC4B2E8, 0x9CC6EA, 0xA9D9AE, 0x2A2D31].map { InkColor(hex: $0) }),
        ("Vivid", [0xFFFFFF, 0xFFE600, 0xFF7A00, 0xFF2D3D, 0xFF2BD1, 0x8A4DFF, 0x1E90FF, 0x00D26A, 0x000000].map { InkColor(hex: $0) }),
        ("For paper", [0x15171A, 0x8A6400, 0xB4540A, 0xC22A2A, 0xB0288A, 0x6A3FC4, 0x1F5FBF, 0x1F7A3D, 0x6B7280].map { InkColor(hex: $0) }),
        // Wong's colours, which stay distinct with the common kinds of colour blindness.
        ("Distinct", [0xFFFFFF, 0xF0E442, 0xE69F00, 0xD55E00, 0xCC79A7, 0x0072B2, 0x56B4E9, 0x009E73, 0x15171A].map { InkColor(hex: $0) }),
    ].map { ColorSet(id: $0.0, name: $0.0, colors: $0.1) }

    private init() {
        let theme = store.string(forKey: "theme").flatMap(InterfaceTheme.init) ?? .slate
        let accent = store.string(forKey: "accent").flatMap(Accent.init) ?? .amber
        self.theme = theme
        self.accent = accent
        colors = ThemeColors(theme, accent)
        toolsOnRight = store.bool(forKey: "toolsOnRight")
        pointer = store.string(forKey: "pointer").flatMap(PointerStyle.init) ?? .dot
        showsLibrary = store.object(forKey: "showsLibrary") as? Bool ?? true
        libraryWidth = (store.object(forKey: "libraryWidth") as? Double).map { min(max($0, Self.libraryWidths.lowerBound), Self.libraryWidths.upperBound) } ?? Self.usualLibraryWidth
        mapPlace = store.string(forKey: "mapPlace").flatMap(MapPlace.init) ?? .library
        flipsPages = store.bool(forKey: "flipsPages")
        straightens = store.object(forKey: "straightens") as? Bool ?? true
        sensitivity = store.string(forKey: "sensitivity").flatMap(Straighten.Sensitivity.init) ?? .medium
        keys = store.dictionary(forKey: "keys") as? [String: String] ?? [:]
        pinnedShapes = Array((store.stringArray(forKey: "pinnedShapes") ?? []).compactMap(ShapeKind.init).prefix(Self.mostPinnedShapes))
        folded = Set(store.stringArray(forKey: "folded") ?? [])
        showsFocusBar = store.object(forKey: "showsFocusBar") as? Bool ?? true

        var own = (Self.read("colorSets") as [ColorSet]? ?? []).filter { $0.colors.count == Self.paletteSize }
        var current = store.string(forKey: "colorSet") ?? ""
        let saved: [InkColor]? = Self.read("palette")
        if current.isEmpty, let saved, saved.count == Self.paletteSize {
            // Before there were sets, only the colours themselves were remembered.
            if let same = Self.readyMadeColorSets.first(where: { $0.colors == saved }) {
                current = same.id
            } else {
                current = UUID().uuidString
                own.append(ColorSet(id: current, name: "My colours", colors: saved))
            }
        }
        let set = (Self.readyMadeColorSets + own).first { $0.id == current } ?? Self.readyMadeColorSets[0]
        ownColorSets = own
        colorSetID = set.id
        palette = set.colors
        pens = Self.read("pens") ?? []
    }

    static func write<T: Encodable>(_ value: T, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }
    private func write<T: Encodable>(_ value: T, _ key: String) { Self.write(value, key) }

    static func read<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    // MARK: Colour sets

    var colorSet: ColorSet { (Self.readyMadeColorSets + ownColorSets).first { $0.id == colorSetID } ?? Self.readyMadeColorSets[0] }
    var usesOwnColors: Bool { ownColorSets.contains { $0.id == colorSetID } }

    func useColorSet(_ id: String) {
        colorSetID = id
        colorSetID = colorSet.id
        palette = colorSet.colors
    }

    /// Keeps the colours in use as a set of your own, and carries on with that one.
    @discardableResult
    func keepColors(as name: String = "My colours") -> ColorSet {
        let taken = Set((Self.readyMadeColorSets + ownColorSets).map(\.name))
        var unique = name, n = 2
        while taken.contains(unique) {
            unique = "\(name) \(n)"
            n += 1
        }
        let set = ColorSet(id: UUID().uuidString, name: unique, colors: palette)
        ownColorSets.append(set)
        useColorSet(set.id)
        return set
    }

    /// Changing a ready-made set makes a copy of it, so nothing you choose is ever lost to a preset.
    func setColor(_ index: Int, to color: InkColor) {
        guard palette.indices.contains(index), palette[index] != color else { return }
        if !usesOwnColors { keepColors() }
        guard let i = ownColorSets.firstIndex(where: { $0.id == colorSetID }) else { return }
        ownColorSets[i].colors[index] = color
        palette = ownColorSets[i].colors
    }

    func renameColorSet(_ id: String, to name: String) {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
        guard !trimmed.isEmpty, let i = ownColorSets.firstIndex(where: { $0.id == id }) else { return }
        ownColorSets[i].name = trimmed
    }

    func deleteColorSet(_ id: String) {
        ownColorSets.removeAll { $0.id == id }
        useColorSet(colorSetID)
    }

    #if DEBUG
    func reloadColorsForTesting() -> (own: [ColorSet], current: String, palette: [InkColor]) {
        let fresh = Preferences()
        return (fresh.ownColorSets, fresh.colorSetID, fresh.palette)
    }
    #endif

    func name(ofColor index: Int) -> String {
        palette[index] == Self.defaultPalette[index] ? EditorModel.palette[index].name : "Colour \(index + 1)"
    }

    func pin(_ shape: ShapeKind) {
        guard !pinnedShapes.contains(shape) else { return }
        // The oldest makes room.
        pinnedShapes = Array((pinnedShapes + [shape]).suffix(Self.mostPinnedShapes))
    }

    // MARK: Starting point for new files

    func newProject(_ kind: ProjectKind) -> Project {
        var project = Project(kind: kind)
        if let template: Project = Self.read("template.\(kind.rawValue)") { project.adoptSettings(of: template) }
        return project
    }

    func useAsTemplate(_ project: Project) {
        var template = Project(kind: project.kind)
        template.adoptSettings(of: project)
        write(template, "template.\(project.kind.rawValue)")
    }

    // MARK: Where you were

    var lastOpened: String? {
        get { store.string(forKey: "lastOpened") }
        set { store.set(newValue, forKey: "lastOpened") }
    }

    /// Zoom and position per sketch, so that a long one reopens where you left off.
    func place(of path: String) -> [Double]? {
        (store.dictionary(forKey: "places")?[path] as? [Double]).flatMap { $0.count >= 3 ? $0 : nil }
    }

    func remember(place: [Double], of path: String) {
        var all = store.dictionary(forKey: "places") ?? [:]
        if all.count > 300 { all = [:] }
        all[path] = place
        store.set(all, forKey: "places")
    }
}
