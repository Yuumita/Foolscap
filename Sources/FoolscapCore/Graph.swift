import CoreGraphics
import Foundation
import simd

/// Curves with their axes, drawn as ink into a box of any size.
public struct Graph: Codable, Equatable {
    public static let mostFormulas = 6

    public var formulas: [String] = ["sin x"]
    /// As typed, because `2pi` says more than 6.283.
    public var left = "-5", right = "5", bottom = "-3", top = "3"
    /// For curves that run along t or θ.
    public var from = "0", to = "2pi"
    public var showsAxes = true
    public var showsTicks = true
    public var showsGrid = false
    /// One unit is as long across as it is up, so that circles are round.
    public var isEven = false
    /// In a video, the axes are there from the start and only the curves draw themselves.
    public var fixesAxes = false

    public init() {}

    /// Settings saved by another version never reset the rest.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), standard = Graph()
        formulas = Array((try c.decodeIfPresent([String].self, forKey: .formulas) ?? standard.formulas).prefix(Self.mostFormulas))
        if formulas.isEmpty { formulas = standard.formulas }
        left = try c.decodeIfPresent(String.self, forKey: .left) ?? standard.left
        right = try c.decodeIfPresent(String.self, forKey: .right) ?? standard.right
        bottom = try c.decodeIfPresent(String.self, forKey: .bottom) ?? standard.bottom
        top = try c.decodeIfPresent(String.self, forKey: .top) ?? standard.top
        from = try c.decodeIfPresent(String.self, forKey: .from) ?? standard.from
        to = try c.decodeIfPresent(String.self, forKey: .to) ?? standard.to
        showsAxes = try c.decodeIfPresent(Bool.self, forKey: .showsAxes) ?? true
        showsTicks = try c.decodeIfPresent(Bool.self, forKey: .showsTicks) ?? true
        showsGrid = try c.decodeIfPresent(Bool.self, forKey: .showsGrid) ?? false
        isEven = try c.decodeIfPresent(Bool.self, forKey: .isEven) ?? false
        fixesAxes = try c.decodeIfPresent(Bool.self, forKey: .fixesAxes) ?? false
    }

    private static func range(_ a: String, _ b: String) -> ClosedRange<Double>? {
        guard let a = Formula.number(a), let b = Formula.number(b), b > a, b - a > 1e-9, max(abs(a), abs(b)) < 1e9 else { return nil }
        return a...b
    }
    public var x: ClosedRange<Double>? { Self.range(left, right) }
    public var y: ClosedRange<Double>? { Self.range(bottom, top) }
    public var t: ClosedRange<Double>? { Self.range(from, to) }

    /// What is wrong with a formula, if anything. An empty line is fine, it draws nothing.
    public static func problem(with formula: String) -> String? {
        guard !formula.allSatisfy(\.isWhitespace) else { return nil }
        do { _ = try Plot(formula) } catch { return (error as? Formula.Problem)?.text ?? "I can’t read this." }
        return nil
    }

    public var usesT: Bool { formulas.contains { (try? Plot($0))?.usesT == true } }

    /// Sets bottom and top so that all the curves fit, with some air around them.
    public mutating func fitHeight() {
        guard let x, let t = t ?? (usesT ? nil : 0...1) else { return }
        let all = formulas.compactMap { try? Plot($0) }.compactMap { $0.heights(x: x, t: t) }
        guard var low = all.map(\.lowerBound).min(), var high = all.map(\.upperBound).max() else { return }
        // The x axis belongs in the picture unless the curve is far away from it.
        if low > 0, low < (high - low) * 2 { low = 0 }
        if high < 0, -high < (high - low) * 2 { high = 0 }
        if high - low < 1e-6 { (low, high) = (low - 1, high + 1) }
        let air = (high - low) * 0.12, step = Self.step(for: (high - low) / 20)
        bottom = Self.text(((low - (low == 0 ? air / 2 : air)) / step).rounded(.down) * step)
        top = Self.text(((high + (high == 0 ? air / 2 : air)) / step).rounded(.up) * step)
    }

    static func text(_ value: Double) -> String {
        let plain = Locale(identifier: "en_US_POSIX"), text = String(format: "%.10g", locale: plain, value == 0 ? 0 : value)
        return text.contains("e") ? String(format: "%.12f", locale: plain, value) : text
    }

    /// 1, 2 or 5 times a power of ten, at least as much as `least`.
    static func step(for least: Double) -> Double {
        let power = pow(10, log10(max(least, 1e-12)).rounded(.down))
        return [1, 2, 5, 10].map { $0 * power }.first { $0 >= least * 0.999 } ?? 10 * power
    }

    // MARK: Curves

    /// The curves for these settings. The box they go into makes no difference, so they are worked out once.
    public func curves() -> [[[SIMD2<Double>]]] {
        guard let x, let y else { return formulas.map { _ in [] } }
        return formulas.map { text in
            guard let plot = try? Plot(text), let t = t ?? (plot.usesT ? nil : 0...1) else { return [] }
            return plot.curves(x: x, y: y, t: t)
        }
    }

    // MARK: Ink

    /// The box inside the one from `a` to `b` that the picture fills.
    public func box(from a: SIMD2<Float>, to b: SIMD2<Float>) -> CGRect {
        var box = CGRect(x: CGFloat(min(a.x, b.x)), y: CGFloat(min(a.y, b.y)), width: CGFloat(abs(a.x - b.x)), height: CGFloat(abs(a.y - b.y)))
        guard isEven, let x, let y, box.width > 1, box.height > 1 else { return box }
        let shape = CGFloat((x.upperBound - x.lowerBound) / (y.upperBound - y.lowerBound))
        let width = min(box.width, box.height * shape), height = width / shape
        // It stays at the corner where the pen went down.
        if b.x < a.x { box.origin.x = box.maxX - width }
        if b.y < a.y { box.origin.y = box.maxY - height }
        box.size = CGSize(width: width, height: height)
        return box
    }

    /// - Parameters:
    ///   - curves: from `curves()`.
    ///   - colors: one for each formula. The last one goes on for the rest.
    ///   - axis: the colour of everything else.
    public func strokes(_ curves: [[[SIMD2<Double>]]], in box: CGRect, colors: [InkColor], axis: InkColor, width: Float, lineStyle: LineStyle) -> [Stroke] {
        guard let x, let y, box.width > 1, box.height > 1 else { return [] }
        let low = SIMD2(Float(box.minX), Float(box.minY)), high = SIMD2(Float(box.maxX), Float(box.maxY)), size = high - low
        func across(_ v: Double) -> Float { low.x + size.x * Float((v - x.lowerBound) / (x.upperBound - x.lowerBound)) }
        func up(_ v: Double) -> Float { high.y - size.y * Float((v - y.lowerBound) / (y.upperBound - y.lowerBound)) }
        var out: [Stroke] = []
        let thin = max(1.2, width * 0.6)
        func line(_ corners: [SIMD2<Float>], _ width: Float, _ color: InkColor) {
            out.append(Stroke(points: Trace.corners(corners), color: color, width: width, smoothing: 0, pressureResponse: 0, isFixed: fixesAxes))
        }

        // Where the axes cross. Out of sight, they move to the edge.
        let zero = SIMD2(across(min(max(0, x.lowerBound), x.upperBound)), up(min(max(0, y.lowerBound), y.upperBound)))
        let columns = Self.marks(x, length: size.x, inPi: Self.isInPi(left, right)).map(across)
        let rows = Self.marks(y, length: size.y, inPi: Self.isInPi(bottom, top)).map(up)
        if showsGrid {
            let faint = InkColor(r: axis.r * 0.55 + 0.21, g: axis.g * 0.55 + 0.21, b: axis.b * 0.55 + 0.21), hair = max(1, width * 0.22)
            for c in columns where !showsAxes || abs(c - zero.x) > 1 { line([SIMD2(c, high.y), SIMD2(c, low.y)], hair, faint) }
            for r in rows where !showsAxes || abs(r - zero.y) > 1 { line([SIMD2(low.x, r), SIMD2(high.x, r)], hair, faint) }
        }
        if showsAxes {
            for (a, b) in [(SIMD2(low.x, zero.y), SIMD2(high.x, zero.y)), (SIMD2(zero.x, high.y), SIMD2(zero.x, low.y))] {
                let (left, right) = Trace.barbs(from: a, to: b, width: thin)
                line([a, b, left, b, right], thin, axis)
            }
            if showsTicks {
                let half = max(9, thin * 2.2), tip = max(16, thin * 3.6)
                for c in columns where abs(c - zero.x) > 1 && high.x - c > tip && c - low.x > 1 { line([SIMD2(c, zero.y - half), SIMD2(c, zero.y + half)], thin, axis) }
                for r in rows where abs(r - zero.y) > 1 && r - low.y > tip && high.y - r > 1 { line([SIMD2(zero.x - half, r), SIMD2(zero.x + half, r)], thin, axis) }
            }
        }
        for (i, curve) in curves.enumerated() {
            guard let color = i < colors.count ? colors[i] : colors.last else { continue }
            for run in curve {
                let path = run.map { SIMD2(low.x + size.x * Float($0.x), high.y - size.y * Float($0.y)) }
                out.append(Stroke(points: Trace.curve(path), color: color, width: width, smoothing: 0, pressureResponse: 0, lineStyle: lineStyle))
            }
        }
        return out
    }

    private static func isInPi(_ a: String, _ b: String) -> Bool { [a, b].contains { $0.lowercased().contains("pi") || $0.contains("π") } }

    /// Round numbers, or halves of π, far enough apart to be told from each other.
    static func marks(_ range: ClosedRange<Double>, length: Float, inPi: Bool) -> [Double] {
        let span = range.upperBound - range.lowerBound, least = span * 60 / Double(max(length, 60))
        var step = step(for: least)
        if inPi { step = .pi / 4 * pow(2, max(1, log2(least / (.pi / 4)).rounded(.up))) }
        let first = (range.lowerBound / step - 1e-6).rounded(.up), last = (range.upperBound / step + 1e-6).rounded(.down)
        guard last >= first, last - first < 500 else { return [] }
        return stride(from: first, through: last, by: 1).map { $0 * step }
    }
}

/// Turns lines worked out by a computer into the points of a pen.
enum Trace {
    static func seconds(_ length: Float, most: Float = 1.4) -> Float { max(0.12, min(most, length / 1500)) }

    /// Samples closer together than the tablet's own rate would be dropped, corners included.
    private static func keepApart(_ points: inout [InkPoint]) {
        for i in points.indices.dropFirst() where points[i].t - points[i - 1].t < 0.0016 { points[i].t = points[i - 1].t + 0.0016 }
    }

    /// Straight segments with crisp corners.
    static func corners(_ corners: [SIMD2<Float>]) -> [InkPoint] {
        let total = zip(corners, corners.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }
        let pace = seconds(total) / max(total, 1)
        var out: [InkPoint] = []
        var t: Float = 0
        for (i, (a, b)) in zip(corners, corners.dropFirst()).enumerated() {
            let length = simd_distance(a, b)
            let n = max(2, Int(length / 8))
            for k in (i == 0 ? 0 : 1)...n {
                let p = a + (b - a) * (Float(k) / Float(n))
                out.append(InkPoint(x: p.x, y: p.y, p: 0.5, t: t + length * pace * Float(k) / Float(n)))
            }
            t += length * pace
            if i < corners.count - 2 {
                // Repeating the corner pins the curve to it. Standing still costs no time in a clip.
                for _ in 0..<2 {
                    t += 0.002
                    out.append(InkPoint(x: b.x, y: b.y, p: 0.5, t: t))
                }
            }
        }
        keepApart(&out)
        return out
    }

    /// Any line made of many small steps, at an even pace. Sharp bends stay sharp.
    static func curve(_ path: [SIMD2<Float>]) -> [InkPoint] {
        var steps: [SIMD2<Float>] = []
        for p in path where steps.last.map({ simd_distance($0, p) > 0.01 }) ?? true { steps.append(p) }
        guard let start = steps.first, steps.count > 1 else { return path.first.map { [InkPoint(x: $0.x, y: $0.y, p: 0.5, t: 0)] } ?? [] }
        let total = zip(steps, steps.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }
        let spacing = max(4, total / 3000), pace = seconds(total, most: 2.5) / max(total, 1)
        var out = [InkPoint(x: start.x, y: start.y, p: 0.5, t: 0)], way: Float = 0, sinceLast: Float = 0
        func put(_ p: SIMD2<Float>, _ way: Float) { out.append(InkPoint(x: p.x, y: p.y, p: 0.5, t: way * pace)) }
        for i in 1..<steps.count {
            let a = steps[i - 1], b = steps[i], length = simd_distance(a, b)
            var along = spacing - sinceLast
            while along < length {
                put(a + (b - a) * (along / length), way + along)
                along += spacing
            }
            sinceLast = length - (along - spacing)
            way += length
            let isLast = i == steps.count - 1
            if isLast || simd_dot((b - a) / length, simd_normalize(steps[i + 1] - b)) < 0.8 {
                for _ in 0..<(isLast ? 1 : 3) { put(b, way) }
                sinceLast = 0
            }
        }
        keepApart(&out)
        return out
    }

    static func barbs(from a: SIMD2<Float>, to b: SIMD2<Float>, width: Float) -> (SIMD2<Float>, SIMD2<Float>) {
        let length = max(simd_distance(a, b), 0.001)
        let back = (a - b) / length
        let size = min(length * 0.45, max(16, width * 3.6))
        func barb(_ angle: Float) -> SIMD2<Float> {
            b + SIMD2(back.x * cosf(angle) - back.y * sinf(angle), back.x * sinf(angle) + back.y * cosf(angle)) * size
        }
        return (barb(0.5), barb(-0.5))
    }
}
