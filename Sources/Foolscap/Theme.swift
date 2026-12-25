import FoolscapCore
import SwiftUI

/// Everything the interface is painted with, worked out once per theme and accent.
struct ThemeColors: Hashable {
    let isDark: Bool
    let panel: InkColor
    /// Around the video frame or the pages.
    let surround: InkColor
    let text: InkColor
    let accent: InkColor
    let onAccent: InkColor

    init(_ theme: InterfaceTheme, _ accent: Accent) {
        let (panel, surround, text): (UInt32, UInt32, UInt32) = switch theme {
        case .slate: (0x1E2125, 0x121417, 0xFFFFFF)
        case .midnight: (0x0D0D0F, 0x1A1A1E, 0xFFFFFF)
        case .ocean: (0x14243B, 0x0B1626, 0xF2F7FF)
        case .forest: (0x18261F, 0x0E1813, 0xF1F7F1)
        case .plum: (0x271D2E, 0x18111D, 0xFAF4FF)
        case .rose: (0xF9ECEC, 0xDEC8C9, 0x33191D)
        case .light: (0xF6F6F4, 0xD5D7DA, 0x15171A)
        case .sand: (0xF1E9DA, 0xD2C6B0, 0x2B2418)
        }
        self.panel = InkColor(hex: panel)
        self.surround = InkColor(hex: surround)
        self.text = InkColor(hex: text)
        isDark = self.panel.brightness < 0.5
        // Light themes get deeper accents, so that accent-coloured text stays readable.
        let (bright, deep): (UInt32, UInt32) = switch accent {
        case .amber: (0xFFBD5C, 0x9A5B00)
        case .coral: (0xFF8A73, 0xB83A22)
        case .pink: (0xF592CF, 0xA82D7D)
        case .violet: (0xB9A2FF, 0x6440C8)
        case .blue: (0x74BCFF, 0x1C62B8)
        case .teal: (0x5FD9D0, 0x0B6E68)
        case .green: (0x86DE8F, 0x23702F)
        case .plain: (0xE4E6EA, 0x3A3E45)
        }
        self.accent = InkColor(hex: isDark ? bright : deep)
        onAccent = InkColor(hex: isDark ? 0x1A1408 : 0xFFFFFF)
    }
}

/// Current interface colours. Panels are rebuilt when the theme changes, see EditorView.
enum Theme {
    private static var c: ThemeColors { Preferences.shared.colors }
    private static var ink: Color { Color(c.text) }

    static var isDark: Bool { c.isDark }
    static var panel: Color { Color(c.panel) }
    static var raised: Color { ink.opacity(0.07) }
    static var hairline: Color { ink.opacity(c.isDark ? 0.09 : 0.13) }
    static var outline: Color { ink.opacity(0.25) }
    static var text: Color { ink.opacity(0.9) }
    static var secondary: Color { ink.opacity(c.isDark ? 0.58 : 0.64) }
    /// Marks what is current: the active clip, the playhead, the main action.
    static var accent: Color { Color(c.accent) }
    static var onAccent: Color { Color(c.onAccent) }
    static var good: Color { c.isDark ? Color(red: 0.46, green: 0.85, blue: 0.58) : Color(red: 0.1, green: 0.5, blue: 0.24) }
    static var bad: Color { c.isDark ? Color(red: 1, green: 0.47, blue: 0.45) : Color(red: 0.76, green: 0.15, blue: 0.14) }
    /// Behind the coloured stroke blocks. Always dark, because ink is mostly light.
    static var lane: Color { c.isDark ? .black.opacity(0.28) : Color(red: 0.24, green: 0.26, blue: 0.29) }

    static let label = Font.system(size: 12)
    static let small = Font.system(size: 11)
    static let digits = Font.system(size: 12, weight: .medium).monospacedDigit()

    /// Tag colours for workspaces.
    static let tints: [(name: String, color: InkColor)] = [
        ("Blue", InkColor(hex: 0x4F9DF7)), ("Orange", InkColor(hex: 0xF59042)), ("Green", InkColor(hex: 0x4DBB6B)),
        ("Violet", InkColor(hex: 0x9B7BF0)), ("Red", InkColor(hex: 0xEB5E5E)), ("Teal", InkColor(hex: 0x35B5AC)),
        ("Pink", InkColor(hex: 0xE56DB1)), ("Grey", InkColor(hex: 0x8D949E)),
    ]
    static func tint(_ index: Int) -> Color { Color(tints[((index % tints.count) + tints.count) % tints.count].color) }
}

extension Color {
    init(_ ink: InkColor) {
        self.init(.sRGB, red: Double(ink.r), green: Double(ink.g), blue: Double(ink.b), opacity: 1)
    }
}

extension NSColor {
    convenience init(_ ink: InkColor) {
        self.init(srgbRed: CGFloat(ink.r), green: CGFloat(ink.g), blue: CGFloat(ink.b), alpha: 1)
    }
}

extension InkColor {
    init(_ color: Color) {
        let c = NSColor(color).usingColorSpace(.sRGB) ?? .white
        func unit(_ v: CGFloat) -> Float { Float(max(0, min(1, v))) }
        self.init(r: unit(c.redComponent), g: unit(c.greenComponent), b: unit(c.blueComponent))
    }
}

/// Square icon button used throughout the panels.
struct IconButton: View {
    let symbol: String
    let help: String
    var isOn = false
    var size: CGFloat = 34
    var action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.44, weight: .medium))
                .foregroundStyle(isOn ? Theme.onAccent : Theme.text.opacity(isEnabled ? 1 : 0.3))
                .frame(width: size, height: size)
                .background(isOn ? Theme.accent : hovering && isEnabled ? Theme.raised : .clear, in: .rect(cornerRadius: 7))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Text button with a quiet fill.
struct QuietButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(prominent ? Theme.onAccent : Theme.text)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(prominent ? Theme.accent : Theme.raised, in: .rect(cornerRadius: 7))
            .brightness(configuration.isPressed ? 0.12 : 0)
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(.rect)
    }
}

/// A row of icons where one is chosen.
struct IconChoice<Value: Hashable>: View {
    let title: String
    let options: [(value: Value, symbol: String, help: String)]
    let current: Value
    let choose: (Value) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                IconButton(symbol: option.symbol, help: option.help, isOn: option.value == current, size: 26) { choose(option.value) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

func seconds(_ value: Double) -> String { String(format: "%.2f", value) }
