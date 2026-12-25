import AppKit
import FoolscapCore

/// Everything that a single key does and that can be given another key.
enum Command: String, CaseIterable, Identifiable {
    case pen, highlighter, eraser, select, hand
    // Named like the shapes, see `ShapeKind.command`.
    case line, arrow, doubleArrow, curvedArrow, rectangle, ellipse, triangle, rightTriangle, polygon, angle
    case graph, axes, numberLine, axes3D, grid, brackets, brace, cube, cylinder, sphere
    case newClip, split, fixed
    case guides, snap, straighten, fit, settings, shortcuts

    var id: String { rawValue }
    var shape: ShapeKind? { ShapeKind(rawValue: rawValue) }

    var title: String {
        if let shape { return shape.title }
        return switch self {
        case .pen: "Pen"
        case .highlighter: "Highlighter"
        case .eraser: "Eraser"
        case .select: "Select"
        case .hand: "Move around"
        case .newClip: "New clip (⇧ for a board)"
        case .split: "Split at the playhead"
        case .fixed: "Fixed or animated"
        case .guides: "Next guides"
        case .snap: "Snap shapes to the guides"
        case .straighten: "Straighten what I draw"
        case .fit: "Fit to screen"
        case .settings: "Settings panel"
        case .shortcuts: "List of shortcuts"
        default: rawValue
        }
    }

    var standardKey: String {
        switch self {
        case .pen: "p"
        case .highlighter: "h"
        case .eraser: "e"
        case .select: "s"
        case .hand: "m"
        case .line: "l"
        case .arrow: "a"
        case .rectangle: "r"
        case .ellipse: "o"
        case .graph: "y"
        case .newClip: "n"
        case .split: "k"
        case .fixed: "x"
        case .guides: "g"
        case .snap: "u"
        case .fit: "f"
        case .settings: "\\"
        case .shortcuts: "?"
        default: ""
        }
    }

    /// Only a video has something for it to do.
    var isForClips: Bool { self == .newClip || self == .split || self == .fixed }

    static let groups: [(title: String, commands: [Command])] = [
        ("Tools", [.pen, .highlighter, .eraser, .select, .hand]),
        ("Shapes", ShapeKind.allCases.map(\.command)),
        ("Videos", [.newClip, .split, .fixed]),
        ("View", [.guides, .snap, .straighten, .fit, .settings, .shortcuts]),
    ]

    /// These always do the same: colours, thickness, and the order of strokes.
    static let reserved = Set("1234567890[]{},.<> ".map(String.init))
}

extension Preferences {
    func key(for command: Command) -> String { keys[command.rawValue] ?? command.standardKey }

    /// ` (P)`, to go behind the name of a button.
    func keyHint(_ command: Command) -> String {
        let key = key(for: command)
        return key.isEmpty ? "" : " (\(key.uppercased()))"
    }

    func command(for key: String) -> Command? {
        if let command = Command.allCases.first(where: { self.key(for: $0) == key }) { return command }
        // Second keys, unless they were given to something else.
        return switch key {
        case "b": .pen
        case "v": .select
        case "/": .shortcuts
        default: nil
        }
    }

    /// Gives a command another key, or none.
    /// - Returns: the command that had it before and is now without.
    @discardableResult
    func setKey(_ key: String, for command: Command) -> Command? {
        guard !Command.reserved.contains(key) else { return nil }
        let before = key.isEmpty ? nil : Command.allCases.first { $0 != command && self.key(for: $0) == key }
        var all = keys
        if let before { all[before.rawValue] = "" }
        all[command.rawValue] = key
        keys = all.filter { entry in Command(rawValue: entry.key).map { $0.standardKey != entry.value } ?? false }
        return before
    }
}

extension NSEvent {
    /// The letter on the key. With a Greek or Cyrillic keyboard, the Latin one that is on it as well.
    var plainKey: String? {
        guard let typed = charactersIgnoringModifiers?.lowercased(), !typed.isEmpty else { return nil }
        if typed.allSatisfy(\.isASCII) { return typed }
        return Self.latin[keyCode] ?? typed
    }

    private static let latin: [UInt16: String] = [
        0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v", 11: "b", 12: "q", 13: "w", 14: "e", 15: "r", 16: "y", 17: "t",
        31: "o", 32: "u", 33: "[", 34: "i", 35: "p", 37: "l", 38: "j", 40: "k", 42: "\\", 43: ",", 44: "/", 45: "n", 46: "m", 47: ".", 30: "]",
    ]
}
