import Foundation
import simd

/// One line of maths that has a picture. Works out where its curve runs, whatever kind it is.
public struct Plot {
    public enum Kind: Equatable {
        /// y as a function of x.
        case height
        /// x as a function of y, such as `x = 2`.
        case sideways
        /// r as a function of θ.
        case polar
        /// `(cos t, sin t)`
        case parametric
        /// Anything else with an equals sign, such as `x^2 + y^2 = 1`.
        case equation
    }

    public let kind: Kind
    private let first: Formula
    private let second: Formula?

    /// Whether the range of t, or θ, matters.
    public var usesT: Bool { kind == .polar || kind == .parametric }

    public init(_ text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let (a, b) = Self.pair(trimmed) {
            let x = try Formula(a), y = try Formula(b)
            guard x.variables.isSubset(of: .t), y.variables.isSubset(of: .t) else { throw Formula.Problem(text: "Use t for both, as in (cos t, sin t).") }
            (kind, first, second) = (.parametric, x, y)
            return
        }
        let sides = trimmed.split(separator: "=", omittingEmptySubsequences: false).map(String.init)
        guard sides.count <= 2 else { throw Formula.Problem(text: "There is more than one “=”.") }
        guard sides.count == 2 else {
            let f = try Formula(trimmed)
            guard !f.variables.contains(.y) else { throw Formula.Problem(text: "Say what it equals, as in x^2 + y^2 = 1.") }
            guard f.variables != [.x, .t] else { throw Formula.Problem(text: "Use only x.") }
            (kind, first, second) = (.height, f, nil)
            return
        }
        let name = sides[0].lowercased().filter { !$0.isWhitespace }
        let right = try Formula(sides[1])
        if name == "r" || name.hasPrefix("r(") {
            guard right.variables.isSubset(of: .t) else { throw Formula.Problem(text: "Use θ or t, as in r = 1 + cos t.") }
            (kind, first, second) = (.polar, right, nil)
        } else if name == "y" || (name.count == 4 && name.first!.isLetter && ["(x)", "(t)"].contains(String(name.dropFirst()))), !right.variables.contains(.y) {
            guard right.variables != [.x, .t] else { throw Formula.Problem(text: "Use only x.") }
            (kind, first, second) = (.height, right, nil)
        } else if name == "x", right.variables.isSubset(of: .y) {
            (kind, first, second) = (.sideways, right, nil)
        } else {
            let left = try Formula(sides[0])
            guard !left.variables.union(right.variables).contains(.t) else { throw Formula.Problem(text: "An equation can only have x and y in it.") }
            guard !left.variables.union(right.variables).isEmpty else { throw Formula.Problem(text: "There is no x or y in it.") }
            (kind, first, second) = (.equation, left, right)
        }
    }

    /// The two halves of `(a, b)`. The comma has to be the outermost thing in it.
    private static func pair(_ text: String) -> (String, String)? {
        guard text.hasPrefix("("), text.hasSuffix(")") else { return nil }
        let inner = text.dropFirst().dropLast()
        var depth = 0
        for i in inner.indices {
            switch inner[i] {
            case "(": depth += 1
            case ")": depth -= 1
            case "," where depth == 0: return (String(inner[..<i]), String(inner[inner.index(after: i)...]))
            default: break
            }
            if depth < 0 { return nil }
        }
        return nil
    }

    // MARK: Curves

    /// The visible part of the curve, in pieces, from (0, 0) at the bottom left to (1, 1) at the top right.
    public func curves(x: ClosedRange<Double>, y: ClosedRange<Double>, t: ClosedRange<Double>) -> [[SIMD2<Double>]] {
        let low = SIMD2(x.lowerBound, y.lowerBound), size = SIMD2(x.upperBound, y.upperBound) - low
        guard size.x > 0, size.y > 0, size.x.isFinite, size.y.isFinite else { return [] }
        func unit(_ x: Double, _ y: Double) -> SIMD2<Double>? {
            let p = (SIMD2(x, y) - low) / size
            return p.x.isFinite && p.y.isFinite ? p : nil
        }
        let runs: [[SIMD2<Double>]] = switch kind {
        // In a formula of its own, t does for x as well.
        case .height: Self.trace(x) { unit($0, first.value(x: $0, t: $0)) }
        case .sideways: Self.trace(y) { unit(first.value(y: $0), $0) }
        case .polar:
            Self.trace(t) {
                let r = first.value(t: $0)
                return unit(r * cos($0), r * sin($0))
            }
        case .parametric: Self.trace(t) { unit(first.value(t: $0), second!.value(t: $0)) }
        case .equation: Self.contour { first.value(x: low.x + $0 * size.x, y: low.y + $1 * size.y) - second!.value(x: low.x + $0 * size.x, y: low.y + $1 * size.y) }
        }
        return runs.flatMap(Self.clip).filter { run in
            guard let a = run.first, run.count > 1 else { return false }
            return run.contains { simd_distance($0, a) > 0.001 }
        }
    }

    /// How high the curve goes for these x, leaving out the few points that shoot off to infinity.
    public func heights(x: ClosedRange<Double>, t: ClosedRange<Double>) -> ClosedRange<Double>? {
        let steps = 0...800
        let values: [Double] = switch kind {
        case .height: steps.map { x.lowerBound + (x.upperBound - x.lowerBound) * Double($0) / 800 }.map { first.value(x: $0, t: $0) }
        case .polar, .parametric:
            steps.map { t.lowerBound + (t.upperBound - t.lowerBound) * Double($0) / 800 }
                .map { kind == .polar ? first.value(t: $0) * sin($0) : second!.value(t: $0) }
        case .sideways, .equation: []
        }
        let sorted = values.filter(\.isFinite).sorted()
        guard sorted.count > 20 else { return nil }
        var low = sorted.first!, high = sorted.last!
        let inner = (sorted[sorted.count / 20], sorted[sorted.count - 1 - sorted.count / 20])
        // Only cut off what is far away from everything else.
        if high - low > 12 * max(inner.1 - inner.0, 1e-9), inner.1 > inner.0 { (low, high) = inner }
        return low...high
    }

    /// Follows a point along `range`, with more steps where it moves fast, and lets go where it jumps.
    private static func trace(_ range: ClosedRange<Double>, _ point: (Double) -> SIMD2<Double>?) -> [[SIMD2<Double>]] {
        typealias Sample = (t: Double, p: SIMD2<Double>?)
        let count = 600, span = range.upperBound - range.lowerBound
        guard span > 0, span.isFinite else { return [] }
        var runs: [[SIMD2<Double>]] = [], run: [SIMD2<Double>] = [], budget = 60_000

        func look(_ t: Double) -> Sample {
            budget -= 1
            // Next to a single missing point, as in sin(x)/x, the curve goes on.
            return (t, point(t) ?? point(t + span * 1e-8))
        }
        func lift() {
            if run.count > 1 { runs.append(run) }
            run = []
        }
        func isPast(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Bool {
            max(a.x, b.x) < 0 || min(a.x, b.x) > 1 || max(a.y, b.y) < 0 || min(a.y, b.y) > 1
        }
        func connect(_ a: Sample, _ b: Sample, _ depth: Int) {
            guard let p = a.p, let q = b.p else {
                // The curve begins or ends in between: find out where.
                if a.p == nil && b.p == nil { return lift() }
                var inside = a.p != nil ? a : b, outside = a.p != nil ? b : a
                for _ in 0..<50 {
                    let middle = look((inside.t + outside.t) / 2)
                    if middle.p != nil { inside = middle } else { outside = middle }
                }
                if a.p != nil { connect(a, inside, depth); lift() } else { lift(); connect(inside, b, depth) }
                return
            }
            if isPast(p, q) { return lift() }
            let far = simd_distance(p, q)
            if far > 0.004, depth < 16, budget > 0 {
                let middle = look((a.t + b.t) / 2)
                connect(a, middle, depth + 1)
                connect(middle, b, depth + 1)
            } else if far > 0.05 {
                lift()
            } else {
                if run.isEmpty { run.append(p) }
                run.append(q)
            }
        }
        var last = look(range.lowerBound)
        for i in 1...count {
            let next = look(range.lowerBound + span * Double(i) / Double(count))
            connect(last, next, 0)
            last = next
        }
        lift()
        return runs
    }

    /// Where `f` is 0, by looking at the corners of a fine net and joining up the places where the sign changes.
    private static func contour(_ f: (Double, Double) -> Double) -> [[SIMD2<Double>]] {
        // Not a round number, so that lines through the middle don't run exactly along the net.
        let n = 211
        let values = (0...n).map { j in (0...n).map { i in f(Double(i) / Double(n), Double(j) / Double(n)) } }
        var points: [Int: SIMD2<Double>] = [:], links: [Int: [Int]] = [:]
        // Every side of a square has a number: twice that of its lower left corner, plus one if it goes up.
        func crossing(_ i: Int, _ j: Int, up: Bool) -> Int? {
            let id = 2 * (j * (n + 1) + i) + (up ? 1 : 0)
            if points[id] != nil { return id }
            var low = SIMD2(Double(i), Double(j)) / Double(n), high = SIMD2(Double(up ? i : i + 1), Double(up ? j + 1 : j)) / Double(n)
            let a = values[j][i], b = up ? values[j + 1][i] : values[j][i + 1]
            guard (a < 0) != (b < 0) else { return nil }
            for _ in 0..<14 {
                let middle = (low + high) / 2
                if (f(middle.x, middle.y) < 0) == (a < 0) { low = middle } else { high = middle }
            }
            let middle = (low + high) / 2
            // Through infinity the sign changes as well.
            guard abs(f(middle.x, middle.y)) <= max(abs(a), abs(b)) else { return nil }
            points[id] = middle
            return id
        }
        for j in 0..<n {
            for i in 0..<n {
                let corners = [values[j][i], values[j][i + 1], values[j + 1][i + 1], values[j + 1][i]]
                guard corners.allSatisfy(\.isFinite), corners.contains(where: { $0 < 0 }), corners.contains(where: { $0 >= 0 }) else { continue }
                let sides = [crossing(i, j, up: false), crossing(i + 1, j, up: true), crossing(i, j + 1, up: false), crossing(i, j, up: true)].compactMap { $0 }
                func join(_ a: Int, _ b: Int) {
                    links[a, default: []].append(b)
                    links[b, default: []].append(a)
                }
                if sides.count == 2 {
                    join(sides[0], sides[1])
                } else if sides.count == 4 {
                    let middle = f((Double(i) + 0.5) / Double(n), (Double(j) + 0.5) / Double(n))
                    if (middle < 0) == (corners[0] < 0) { join(sides[0], sides[1]); join(sides[2], sides[3]) }
                    else { join(sides[0], sides[3]); join(sides[1], sides[2]) }
                }
            }
        }
        var runs: [[SIMD2<Double>]] = [], used: Set<Int> = []
        let order = links.keys.sorted()
        // Open ends first. What is left goes round in circles.
        for start in order.filter({ links[$0]!.count == 1 }) + order where !used.contains(start) {
            var run = [points[start]!], here = start
            used.insert(start)
            while let next = links[here]!.first(where: { !used.contains($0) }) {
                used.insert(next)
                run.append(points[next]!)
                here = next
            }
            if run.count > 2, links[here]!.contains(start), links[start]!.count == 2 { run.append(points[start]!) }
            runs.append(run)
        }
        return runs
    }

    /// Cuts off whatever is outside of the picture.
    private static func clip(_ run: [SIMD2<Double>]) -> [[SIMD2<Double>]] {
        var out: [[SIMD2<Double>]] = [], current: [SIMD2<Double>] = []
        for (a, b) in zip(run, run.dropFirst()) {
            let d = b - a
            var from = 0.0, to = 1.0
            for (p, q) in [(-d.x, a.x), (d.x, 1 - a.x), (-d.y, a.y), (d.y, 1 - a.y)] {
                if p == 0 { if q < 0 { from = 2 } } else if p < 0 { from = max(from, q / p) } else { to = min(to, q / p) }
            }
            guard from <= to else {
                if current.count > 1 { out.append(current) }
                current = []
                continue
            }
            if current.isEmpty || from > 0 {
                if current.count > 1 { out.append(current) }
                current = [a + d * from]
            }
            current.append(a + d * to)
            if to < 1 {
                out.append(current)
                current = []
            }
        }
        if current.count > 1 { out.append(current) }
        return out
    }
}
