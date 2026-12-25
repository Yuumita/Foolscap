import Foundation
import simd

/// What can be set about a shape, apart from the pen it is drawn with.
public struct ShapeOptions: Codable, Equatable {
    public enum Brackets: String, Codable, CaseIterable, Identifiable {
        case square, round, bars
        public var id: String { rawValue }
    }

    public var sides = 6
    public var rows = 3
    public var columns = 3
    public var brackets = Brackets.square
    /// Axes that only go up and to the right.
    public var isQuadrant = false
    /// Between the marks on axes and number lines, in canvas units. 0 for none.
    public var tickSpacing: Float = 60

    public static let sides = 3...12
    public static let cells = 1...12

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func within(_ range: ClosedRange<Int>, _ value: Int) -> Int { min(range.upperBound, max(range.lowerBound, value)) }
        sides = within(Self.sides, try c.decodeIfPresent(Int.self, forKey: .sides) ?? 6)
        rows = within(Self.cells, try c.decodeIfPresent(Int.self, forKey: .rows) ?? 3)
        columns = within(Self.cells, try c.decodeIfPresent(Int.self, forKey: .columns) ?? 3)
        brackets = (try? c.decodeIfPresent(Brackets.self, forKey: .brackets)) ?? .square
        isQuadrant = try c.decodeIfPresent(Bool.self, forKey: .isQuadrant) ?? false
        tickSpacing = try c.decodeIfPresent(Float.self, forKey: .tickSpacing) ?? 60
    }
}

/// Ready-made shapes. They are ordinary strokes, so they draw themselves, erase and move like ink.
public enum ShapeKind: String, Codable, CaseIterable, Identifiable {
    case line, arrow, doubleArrow, curvedArrow, rectangle
    case ellipse, triangle, rightTriangle, polygon, angle
    case graph, axes, numberLine, axes3D, grid
    case brackets, brace, cube, cylinder, sphere

    public var id: String { rawValue }

    /// One movement of the pen.
    public struct Piece {
        public var points: [InkPoint]
        /// Solid whatever the pen is set to, or dashed because it is hidden behind something.
        public var style: LineStyle?
    }

    /// Whether it runs from one point to another, rather than filling a box.
    private var isLinear: Bool {
        switch self {
        case .line, .arrow, .doubleArrow, .curvedArrow, .numberLine, .angle, .brace, .axes3D: true
        default: false
        }
    }

    /// Where the drag counts as ending. `regular` makes squares, circles and lines at 45° steps.
    private func end(from a: SIMD2<Float>, to b: SIMD2<Float>, regular: Bool) -> SIMD2<Float> {
        guard regular else { return b }
        let d = b - a
        guard isLinear else {
            let side = max(abs(d.x), abs(d.y))
            return a + SIMD2(d.x < 0 ? -side : side, d.y < 0 ? -side : side)
        }
        let step: Float = self == .angle ? .pi / 12 : .pi / 4
        let angle = (atan2f(d.y, d.x) / step).rounded() * step
        return a + SIMD2(cosf(angle), sinf(angle)) * simd_length(d)
    }

    /// The first, and mostly only, piece of a shape dragged from `a` to `b`.
    public func points(from a: SIMD2<Float>, to b: SIMD2<Float>, regular: Bool, width: Float) -> [InkPoint] {
        pieces(from: a, to: b, regular: regular, width: width).first?.points ?? [InkPoint(x: a.x, y: a.y, p: 0.5, t: 0)]
    }

    /// The movements of the pen for a shape dragged from `a` to `b`. A graph has none: see `Graph`.
    public func pieces(from a: SIMD2<Float>, to end: SIMD2<Float>, regular: Bool, width: Float, options: ShapeOptions = ShapeOptions()) -> [Piece] {
        let b = self.end(from: a, to: end, regular: regular)
        guard simd_distance(a, b) > 0.5 else { return [Piece(points: [InkPoint(x: a.x, y: a.y, p: 0.5, t: 0)])] }
        typealias P = SIMD2<Float>
        func line(_ corners: P..., style: LineStyle? = nil) -> Piece { Piece(points: Trace.corners(corners), style: style) }
        func arc(_ center: P, _ radius: P, from: Float, to: Float, style: LineStyle? = nil) -> Piece {
            Piece(points: Self.arc(center, radius, from: from, to: to), style: style)
        }
        let low = simd_min(a, b), high = simd_max(a, b), size = high - low, center = (a + b) / 2
        let length = simd_distance(a, b), along = (b - a) / length, aside = P(-along.y, along.x)

        switch self {
        case .graph: return []
        case .line: return [line(a, b)]
        case .arrow:
            let (left, right) = Trace.barbs(from: a, to: b, width: width)
            return [line(a, b, left, b, right)]
        case .doubleArrow:
            let (left, right) = Trace.barbs(from: a, to: b, width: width), (l, r) = Trace.barbs(from: b, to: a, width: width)
            return [line(a, b), line(l, a, r, style: .solid), line(left, b, right, style: .solid)]
        case .curvedArrow:
            // Bends to the left of the way it goes, like the arrows people draw.
            let control = center - aside * length * 0.5
            let path = (0...80).map { i -> P in
                let u = Float(i) / 80
                return a * (1 - u) * (1 - u) + control * 2 * u * (1 - u) + b * u * u
            }
            let (left, right) = Trace.barbs(from: b + simd_normalize(control - b) * length, to: b, width: width)
            return [Piece(points: Trace.curve(path)), line(left, b, right, style: .solid)]
        case .rectangle: return [line(a, P(b.x, a.y), b, P(a.x, b.y), a)]
        case .ellipse: return [arc(center, simd_abs(b - a) / 2, from: -.pi * 0.6, to: .pi * 1.4)]
        case .triangle: return [line(P(center.x, a.y), P(b.x, b.y), P(a.x, b.y), P(center.x, a.y))]
        case .rightTriangle: return [line(a, P(a.x, b.y), b, a)]
        case .polygon:
            let n = max(3, options.sides)
            // Standing on a side, and as large as the box allows.
            let around = (0..<n).map { i -> P in
                let angle = Float.pi / 2 + .pi / Float(n) + Float(i) * 2 * .pi / Float(n)
                return P(cosf(angle), sinf(angle))
            }
            let least = around.reduce(around[0], simd_min), most = around.reduce(around[0], simd_max)
            let corners = around.map { low + size * ($0 - least) / (most - least) }
            return [Piece(points: Trace.corners(corners + [corners[0]]))]
        case .angle:
            // From the corner, where the pen went down, to the right and to where it lifts.
            let turn = atan2f(b.y - a.y, b.x - a.x), radius = min(70, length * 0.3)
            let rays = Piece(points: Trace.corners([a + P(length, 0), a, b]))
            if abs(abs(turn) - .pi / 2) < 0.02 {
                let up: Float = turn < 0 ? -1 : 1, side = radius * 0.62
                return [rays, line(a + P(side, 0), a + P(side, up * side), a + P(0, up * side), style: .solid)]
            }
            return [rays, arc(a, P(radius, radius), from: 0, to: turn, style: .solid)]
        case .brace:
            // Its tip points to the right of the way the pen went: down below a line, and left beside a column drawn downwards.
            let depth = min(34, length * 0.2), reach = min(depth * 1.3, length / 4)
            let path = (0...160).map { i -> P in
                let s = length * Float(i) / 160, end = min(s, length - s), middle = abs(s - length / 2)
                var h: Float = 0.5
                if end < reach { h = 0.5 * sqrtf(max(0, 1 - powf(1 - end / reach, 2))) }
                else if middle < reach { h = 1 - 0.5 * sqrtf(max(0, 1 - powf(1 - middle / reach, 2))) }
                return a + along * s + aside * depth * h
            }
            return [Piece(points: Trace.curve(path))]
        case .brackets:
            let hook = min(size.x * 0.2, max(12, size.y * 0.1))
            switch options.brackets {
            case .square:
                return [line(P(low.x + hook, low.y), low, P(low.x, high.y), P(low.x + hook, high.y)),
                        line(P(high.x - hook, low.y), P(high.x, low.y), high, P(high.x - hook, high.y))]
            case .bars: return [line(low, P(low.x, high.y)), line(P(high.x, low.y), high)]
            case .round:
                let bow = min(size.x * 0.3, size.y * 0.14)
                return [arc(P(low.x + bow, center.y), P(bow, size.y / 2), from: -.pi / 2, to: -.pi * 1.5),
                        arc(P(high.x - bow, center.y), P(bow, size.y / 2), from: -.pi / 2, to: .pi / 2)]
            }
        case .grid:
            let rows = max(1, options.rows), columns = max(1, options.columns)
            return [line(low, P(high.x, low.y), high, P(low.x, high.y), low)]
                + (1..<columns + 1).dropLast().map { i in
                    let x = low.x + size.x * Float(i) / Float(columns)
                    return line(P(x, low.y), P(x, high.y))
                }
                + (1..<rows + 1).dropLast().map { i in
                    let y = low.y + size.y * Float(i) / Float(rows)
                    return line(P(low.x, y), P(high.x, y))
                }
        case .axes:
            let origin = options.isQuadrant ? P(low.x, high.y) : center
            let both = axis(from: P(low.x, origin.y), to: P(high.x, origin.y), zero: origin, width, options)
                + axis(from: P(origin.x, high.y), to: P(origin.x, low.y), zero: origin, width, options)
            return both.isEmpty ? [line(a, b)] : both
        case .numberLine:
            let (left, right) = Trace.barbs(from: a, to: b, width: width), (l, r) = Trace.barbs(from: b, to: a, width: width)
            return [line(l, a, r, style: .solid)] + [line(a, b), line(left, b, right, style: .solid)] + ticks(from: a, to: b, zero: center, width, options)
        case .axes3D:
            // The way it is drawn on blackboards: x comes towards you.
            return [P(-0.62, 0.5), P(1, 0), P(0, -1)].map { way in
                let tip = a + way * length, (left, right) = Trace.barbs(from: a, to: tip, width: width)
                return line(a, tip, left, tip, right)
            }
        case .cube:
            let depth = min(size.x, size.y) * 0.3, back = P(depth, -depth)
            let front = (P(low.x, low.y + depth), P(high.x - depth, high.y)), f1 = front.0, f3 = front.1
            let f2 = P(f3.x, f1.y), f4 = P(f1.x, f3.y)
            return [line(f1, f2, f3, f4, f1), line(f1, f1 + back, f2 + back, f3 + back, f3), line(f2, f2 + back),
                    line(f4, f4 + back, f1 + back, style: .dashed), line(f4 + back, f3 + back, style: .dashed)]
        case .cylinder:
            let rim = P(size.x / 2, min(size.y * 0.16, size.x * 0.2)), top = P(center.x, low.y + rim.y), bottom = P(center.x, high.y - rim.y)
            return [arc(top, rim, from: -.pi, to: .pi), line(P(low.x, top.y), P(low.x, bottom.y)), arc(bottom, rim, from: .pi, to: 0),
                    line(P(high.x, bottom.y), P(high.x, top.y)), arc(bottom, rim, from: .pi, to: .pi * 2, style: .dashed)]
        case .sphere:
            let radius = size / 2, belt = P(radius.x, radius.y * 0.3)
            return [arc(center, radius, from: -.pi * 0.6, to: .pi * 1.4), arc(center, belt, from: .pi, to: 0), arc(center, belt, from: .pi, to: .pi * 2, style: .dashed)]
        }
    }

    private func axis(from a: SIMD2<Float>, to b: SIMD2<Float>, zero: SIMD2<Float>, _ width: Float, _ options: ShapeOptions) -> [Piece] {
        guard simd_distance(a, b) > 1 else { return [] }
        let (left, right) = Trace.barbs(from: a, to: b, width: width)
        return [Piece(points: Trace.corners([a, b, left, b, right]))] + ticks(from: a, to: b, zero: zero, width, options)
    }

    /// Short marks across a line, counted from `zero`.
    private func ticks(from a: SIMD2<Float>, to b: SIMD2<Float>, zero: SIMD2<Float>, _ width: Float, _ options: ShapeOptions) -> [Piece] {
        guard options.tickSpacing >= 8 else { return [] }
        let length = simd_distance(a, b), along = (b - a) / length, across = SIMD2(-along.y, along.x) * max(7, width * 1.4)
        let start = simd_dot(zero - a, along), room = max(16, width * 3.6) + 4
        let first = -(start / options.tickSpacing).rounded(.down), last = ((length - start) / options.tickSpacing).rounded(.down)
        guard last - first < 400 else { return [] }
        let hasTailArrow = self == .numberLine
        return stride(from: first, through: last, by: 1).compactMap { k in
            let s = start + k * options.tickSpacing
            guard s < length - room, s > (hasTailArrow ? room : 2), hasTailArrow || k != 0 else { return nil }
            let p = a + along * s
            return Piece(points: Trace.corners([p - across, p + across]), style: .solid)
        }
    }

    /// The finished ink. A dashed arrow gets a separate solid head, which would be unreadable in dashes.
    public func strokes(from a: SIMD2<Float>, to b: SIMD2<Float>, regular: Bool, color: InkColor, width: Float,
                        lineStyle: LineStyle, options: ShapeOptions = ShapeOptions()) -> [Stroke] {
        func stroke(_ points: [InkPoint], _ style: LineStyle) -> Stroke {
            Stroke(points: points, color: color, width: width, smoothing: 0, pressureResponse: 0, lineStyle: style)
        }
        if self == .arrow, lineStyle != .solid, let shaft = ShapeKind.line.pieces(from: a, to: b, regular: regular, width: width).first,
            shaft.points.count > 1, let tip = shaft.points.last?.position {
            let (left, right) = Trace.barbs(from: a, to: tip, width: width)
            return [stroke(shaft.points, lineStyle), stroke(Trace.corners([left, tip, right]), .solid)]
        }
        return pieces(from: a, to: b, regular: regular, width: width, options: options).map { stroke($0.points, $0.style ?? lineStyle) }
    }

    private static func arc(_ center: SIMD2<Float>, _ radius: SIMD2<Float>, from: Float, to: Float) -> [InkPoint] {
        let around = abs(to - from) * (radius.x + radius.y) / 2
        let n = max(24, min(400, Int(around / 5)))
        let seconds = Trace.seconds(around)
        return (0...n).map { i in
            let u = Float(i) / Float(n), angle = from + u * (to - from)
            return InkPoint(x: center.x + radius.x * cosf(angle), y: center.y + radius.y * sinf(angle), p: 0.5, t: seconds * u)
        }
    }
}

extension Project {
    /// The nearest place where guides cross, or the nearest line where they only run across.
    public func snapped(_ p: SIMD2<Float>) -> SIMD2<Float> {
        guard guides != .none, p.x.isFinite, p.y.isFinite else { return p }
        // The same starting points as in the shader that draws them.
        var start = SIMD2<Float>.zero
        if kind == .clips { start = aspect.size / 2 }
        else if let page = paper.pageSize { start.y = (p.y / page.y).rounded(.down) * page.y }
        let spacing = max(4, guideSpacing) * (guides == .graph ? 0.2 : 1), q = (p - start) / spacing
        switch guides {
        case .none: return p
        case .lines: return SIMD2(p.x, q.y.rounded() * spacing + start.y)
        case .dots, .grid, .graph: return q.rounded(.toNearestOrAwayFromZero) * spacing + start
        case .isometric:
            let column = (q.x / 0.8660254).rounded(), shift = column / 2
            return SIMD2(column * 0.8660254, (q.y - shift).rounded() + shift) * spacing + start
        }
    }
}
