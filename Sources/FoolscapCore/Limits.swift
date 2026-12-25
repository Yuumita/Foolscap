import CoreGraphics
import Foundation

/// What a file may contain. A file can be damaged, or made by another program, and one impossible number
/// in it must neither crash the app nor keep the rest from being opened. So numbers are brought back into
/// these limits when a file is read. All of them are far beyond what the app itself writes.
enum Limits {
    /// From the middle of the canvas to its edge. Beyond this, 32-bit numbers are too coarse to write with.
    static let distance = 1e8
    static let strokeWidth: ClosedRange<Float> = 0...100_000
    static let pressure: ClosedRange<Float> = 0...2
    /// Within one stroke, in seconds.
    static let strokeTime: ClosedRange<Float> = -1e6...1e6
    static let clipDuration = 0.05...86_400.0
    static let hold = 0.0...3600.0
    /// Pixels. The widest frame has to fit into what a graphics chip can draw, which is 16384.
    static let shortSide = 240...4320
    static let guideSpacing: ClosedRange<Float> = 5...2000
    static let pages = 1...100_000
    /// The longest one is still within what PDF readers accept, which is 200 inches.
    static let pageSide: ClosedRange<Float> = 100...30_000
    static let clipNumber = 1...1_000_000_000
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(range.upperBound, max(range.lowerBound, self)) }
}

extension BinaryFloatingPoint {
    /// Inside `range`, and `standard` if this isn't a number at all.
    func clamped(to range: ClosedRange<Self>, or standard: Self) -> Self { isNaN ? standard : clamped(to: range) }
}

extension String {
    /// Cut off so that it can be a file name with something added to it. The disk allows 255 UTF-16 units,
    /// and a single emoji can take more than ten.
    func shortened(to characters: Int) -> String {
        var units = 0
        return String(prefix(characters).prefix { character in
            units += character.utf16.count
            return units <= 180
        })
    }

    /// As a name for a new file. Never empty.
    public func asFileName(or standard: String) -> String {
        let cleaned = components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>").union(Library.controlCharacters))
            .joined(separator: "-").trimmingCharacters(in: .whitespaces)
        let visible = cleaned.hasPrefix(".") ? "_" + cleaned.dropFirst() : cleaned
        let short = visible.shortened(to: 80).trimmingCharacters(in: .whitespaces)
        return short.isEmpty ? standard : short
    }
}
