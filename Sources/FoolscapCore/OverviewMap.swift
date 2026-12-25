import CoreGraphics

/// How a whole sketch maps onto a small picture of it. A sketch of ordinary size fits completely. A
/// very long one would shrink to a thread, so then the map shows the surroundings of where you are and
/// moves along as you scroll.
public struct OverviewMap: Equatable {
    /// Everything there is to see, in canvas units.
    public let content: CGRect
    /// The part of the canvas on screen.
    public let visible: CGRect
    /// Size of the map in points.
    public let size: CGSize
    /// Points per canvas unit.
    public let scale: CGFloat
    /// The part of the canvas that the map shows.
    public let window: CGRect

    static let largestScale: CGFloat = 0.15
    /// Height of the "you are here" frame below which the map stops shrinking.
    static let smallestView: CGFloat = 40

    /// - Parameters:
    ///   - bounds: of all ink and pictures, or null.
    ///   - sheetWidth: width of the paper, or nil if it is endless sideways.
    public static func content(of bounds: CGRect, sheetWidth: CGFloat?, visible: CGRect) -> CGRect {
        if let sheetWidth {
            let bottom = max(visible.maxY, bounds.isNull ? 0 : bounds.maxY, 1)
            return CGRect(x: 0, y: 0, width: sheetWidth, height: bottom)
        }
        let all = bounds.isNull ? visible : bounds.union(visible)
        return all.insetBy(dx: -all.width * 0.03, dy: -all.height * 0.03)
    }

    public init(content: CGRect, visible: CGRect, size: CGSize) {
        self.content = content
        self.visible = visible
        self.size = size
        let across = size.width / max(content.width, 1)
        let fits = min(across, size.height / max(content.height, 1))
        let readable = min(across, Self.smallestView / max(visible.height, 1))
        let scale = min(Self.largestScale, max(fits, readable))
        self.scale = scale

        func axis(_ from: CGFloat, _ length: CGFloat, _ view: CGFloat, _ viewLength: CGFloat, _ points: CGFloat) -> (CGFloat, CGFloat) {
            let shown = points / scale
            guard length > shown else { return (from - (shown - length) / 2, shown) }
            return (from + Self.progress(view - from, of: length - viewLength) * (length - shown), shown)
        }
        let x = axis(content.minX, content.width, visible.minX, visible.width, size.width)
        let y = axis(content.minY, content.height, visible.minY, visible.height, size.height)
        window = CGRect(x: x.0, y: y.0, width: x.1, height: y.1)
    }

    private static func progress(_ value: CGFloat, of total: CGFloat) -> CGFloat { total > 0 ? max(0, min(1, value / total)) : 0 }

    public func toMap(_ r: CGRect) -> CGRect {
        CGRect(x: (r.minX - window.minX) * scale, y: (r.minY - window.minY) * scale, width: r.width * scale, height: r.height * scale)
    }

    /// Where the screen's top left corner belongs when its frame on the map is dragged to `corner`.
    /// Takes into account that the map itself moves along.
    public func visibleCorner(forFrameAt corner: CGPoint) -> CGPoint {
        func axis(_ p: CGFloat, _ from: CGFloat, _ length: CGFloat, _ viewLength: CGFloat, _ start: CGFloat, _ shown: CGFloat) -> CGFloat {
            guard length > shown, shown > viewLength else { return start + p / scale }
            return from + Self.progress(p / scale, of: shown - viewLength) * (length - viewLength)
        }
        return CGPoint(x: axis(corner.x, content.minX, content.width, visible.width, window.minX, window.width),
                       y: axis(corner.y, content.minY, content.height, visible.height, window.minY, window.height))
    }
}
