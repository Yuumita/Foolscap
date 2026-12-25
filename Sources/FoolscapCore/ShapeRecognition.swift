import Foundation
import simd

/// Which shape somebody meant to draw.
extension Straighten {
    typealias P = SIMD2<Float>

    enum Shape: Equatable {
        case line
        /// `radius.x` is measured along `angle`.
        case ellipse(center: P, radius: P, angle: Float)
        /// Three or four corners in the order they were drawn.
        case polygon([P])
    }

    /// How sure it has to be. Sizes are in points on the screen, errors relative to a circle of the same area.
    private struct Limits {
        /// The longer side of a closed shape, or the length of a line. Anything smaller is handwriting.
        var smallest: Float
        /// An upright oval up to this size is a zero.
        var tallestZero: Float
        var bend: Float
        var ovalError: Float
        var cornerError: Float
        /// How much better corners have to fit than an oval. A quick circle often has four flat sides, so this is what keeps it round.
        var boxOverOval: Float
        /// Slanted ones are drawn on purpose less often than by accident.
        var slantOverOval: Float
    }

    private static func limits(_ sensitivity: Sensitivity) -> Limits {
        switch sensitivity {
        case .low: Limits(smallest: 130, tallestZero: 240, bend: 0.022, ovalError: 0.08, cornerError: 0.035, boxOverOval: 0.35, slantOverOval: 0.22)
        case .medium: Limits(smallest: 80, tallestZero: 150, bend: 0.03, ovalError: 0.115, cornerError: 0.05, boxOverOval: 0.45, slantOverOval: 0.3)
        case .high: Limits(smallest: 50, tallestZero: 90, bend: 0.045, ovalError: 0.15, cornerError: 0.065, boxOverOval: 0.6, slantOverOval: 0.42)
        }
    }

    /// Ovals at least this round are circles. Few people get closer by hand.
    private static let roundEnough: Float = 0.68

    static func shape(of raw: [P], unit: Float, sensitivity: Sensitivity = .medium) -> Shape? {
        guard unit > 0, unit.isFinite, raw.count > 3, raw.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        let limits = limits(sensitivity), length = length(of: raw)
        guard length > limits.smallest * unit else { return nil }
        if isLine(raw, length: length, unit: unit, limits) { return .line }
        guard let (loop, gap) = loop(in: evenly(raw, length: length, count: 128), length: length) else { return nil }

        let low = loop.reduce(loop[0], simd_min), size = loop.reduce(loop[0], simd_max) - low
        guard max(size.x, size.y) >= limits.smallest * unit, min(size.x, size.y) >= limits.smallest * unit / 3, goesAroundOnce(loop) else { return nil }
        let area = abs(area(of: loop)), around = Self.length(of: loop + [loop[0]])
        guard area > 0.018 * around * around, let oval = fittingEllipse(loop) else { return nil }
        let scale = sqrtf(area / .pi), ovalError = error(of: loop, from: oval) / scale

        // Corners have to be drawn, not only fit. The ends of a circle may miss each other by more than those of a box.
        if gap < 0.09 {
            let triangle = fittingPolygon(loop, corners: 3), quad = fittingPolygon(loop, corners: 4)
            let triangleError = triangle.map { error(of: loop, from: $0) / scale } ?? .infinity
            let quadError = quad.map { error(of: loop, from: $0) / scale } ?? .infinity
            // Four corners fit at least as well as three, so a triangle only has to come close.
            let isTriangle = triangleError < max(quadError * 1.5, 0.03) || quad.map(hasUselessCorner) ?? true
            let (corners, cornerError) = isTriangle ? (triangle, triangleError) : (quad, quadError)
            if let corners, cornerError < min(limits.cornerError, ovalError * limits.boxOverOval) {
                guard let (neat, isSlanted) = isTriangle ? (neatTriangle(corners), false) : neatParallelogram(corners),
                      !isSlanted || cornerError < min(limits.cornerError * 0.75, ovalError * limits.slantOverOval) else { return nil }
                // From the corner next to where the pen went down.
                let first = neat.indices.min { simd_distance(neat[$0], raw[0]) < simd_distance(neat[$1], raw[0]) }!
                return .polygon(Array(neat[first...] + neat[..<first]))
            }
        }

        guard ovalError < limits.ovalError, !hasCorners(loop, on: oval) else { return nil }
        if oval.radius.y >= oval.radius.x * roundEnough {
            let drawn = loop.dropLast(Int((gap * Float(loop.count)).rounded(.up)))
            guard let (center, radius) = fittingCircle(Array(drawn)) else { return nil }
            return .ellipse(center: center, radius: P(radius, radius), angle: 0)
        }
        if size.x < size.y * 0.72, size.y < limits.tallestZero * unit { return nil }
        return .ellipse(center: oval.center, radius: oval.radius, angle: oval.angle)
    }

    /// Longer lines have to be straighter in proportion: a gentle curve is often meant to be one.
    private static func isLine(_ p: [P], length: Float, unit: Float, _ limits: Limits) -> Bool {
        let a = p[0], b = p[p.count - 1], span = simd_distance(a, b)
        guard span > limits.smallest * unit, length < span * 1.1 else { return false }
        let across = P(a.y - b.y, b.x - a.x) / span, allowed = span * limits.bend + 2 * unit
        return p.allSatisfy { abs(simd_dot($0 - a, across)) <= allowed }
    }

    /// The closed part, without what sticks out where the ends cross or overlap, and how much of it wasn't drawn.
    private static func loop(in p: [P], length: Float) -> (points: [P], gap: Float)? {
        let most = p.count / 7, step = length / Float(p.count - 1)
        var best = (cost: Float.infinity, gap: Float.infinity, first: 0, last: 0)
        for i in 0...most {
            for j in p.count - 1 - most..<p.count {
                let gap = simd_distance(p[i], p[j]), cost = gap + Float(i + p.count - 1 - j) * step * 0.25
                if cost < best.cost { best = (cost, gap, i, j) }
            }
        }
        guard best.gap < length * 0.15 else { return nil }
        let closed = Array(p[best.first...best.last]) + [p[best.first]]
        let around = Self.length(of: closed)
        guard around > 0 else { return nil }
        return (Array(evenly(closed, length: around, count: 49).dropLast()), best.gap / around)
    }

    private static func length(of p: [P]) -> Float { zip(p, p.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) } }

    private static func evenly(_ p: [P], length: Float, count: Int) -> [P] {
        var out: [P] = [], i = 1, before: Float = 0
        for k in 0..<count {
            let wanted = length * Float(k) / Float(count - 1)
            while i < p.count - 1, before + simd_distance(p[i - 1], p[i]) < wanted {
                before += simd_distance(p[i - 1], p[i])
                i += 1
            }
            let step = simd_distance(p[i - 1], p[i])
            out.append(step > 0 ? p[i - 1] + (p[i] - p[i - 1]) * min(1, (wanted - before) / step) : p[i])
        }
        return out
    }

    /// Positive if it goes from x towards y.
    static func area(of p: [P]) -> Float {
        let o = p[0]
        return p.indices.reduce(Float(0)) { sum, i in
            let a = p[i] - o, b = p[(i + 1) % p.count] - o
            return sum + (a.x * b.y - b.x * a.y) / 2
        }
    }

    private static func goesAroundOnce(_ p: [P]) -> Bool {
        let center = p.reduce(P.zero, +) / Float(p.count)
        var turned: Float = 0, wandered: Float = 0
        for i in p.indices {
            let a = p[i] - center, b = p[(i + 1) % p.count] - center
            let turn = atan2f(a.x * b.y - a.y * b.x, simd_dot(a, b))
            turned += turn
            wandered += abs(turn)
        }
        return abs(abs(turned) - 2 * .pi) < 0.1 && wandered < 2 * .pi * 1.15
    }

    // MARK: Ellipses

    private struct Oval {
        var center: P
        var radius: P
        var angle: Float
    }

    /// The ellipse whose area is spread out in the same way.
    private static func fittingEllipse(_ p: [P]) -> Oval? {
        let o = p.reduce(P.zero, +) / Float(p.count)
        var area: Float = 0, first = P.zero, xx: Float = 0, yy: Float = 0, xy: Float = 0
        for i in p.indices {
            let a = p[i] - o, b = p[(i + 1) % p.count] - o, cross = a.x * b.y - b.x * a.y
            area += cross / 2
            first += (a + b) * cross / 6
            xx += (a.x * a.x + a.x * b.x + b.x * b.x) * cross / 12
            yy += (a.y * a.y + a.y * b.y + b.y * b.y) * cross / 12
            xy += (a.x * b.y + 2 * a.x * a.y + 2 * b.x * b.y + b.x * a.y) * cross / 24
        }
        guard abs(area) > 1 else { return nil }
        let c = first / area
        xx = xx / area - c.x * c.x
        yy = yy / area - c.y * c.y
        xy = xy / area - c.x * c.y
        let middle = (xx + yy) / 2, spread = sqrtf((xx - yy) * (xx - yy) / 4 + xy * xy)
        guard middle - spread > 0 else { return nil }
        var oval = Oval(center: o + c, radius: P(2 * sqrtf(middle + spread), 2 * sqrtf(middle - spread)), angle: atan2f(2 * xy, xx - yy) / 2)
        // Nearly level becomes exactly that.
        let level = (oval.angle / (.pi / 2)).rounded() * .pi / 2
        if abs(oval.angle - level) < 0.26 { oval.angle = level }
        return oval
    }

    /// The circle nearest to the points, which don't have to go all the way around.
    private static func fittingCircle(_ p: [P]) -> (center: P, radius: Float)? {
        guard p.count > 2 else { return nil }
        let o = p.reduce(P.zero, +) / Float(p.count)
        var xx: Float = 0, yy: Float = 0, xy: Float = 0, x: Float = 0, y: Float = 0, square: Float = 0
        for q in p {
            let d = q - o, l = simd_length_squared(d)
            xx += d.x * d.x
            yy += d.y * d.y
            xy += d.x * d.y
            x += d.x * l
            y += d.y * l
            square += l
        }
        let divisor = 2 * (xx * yy - xy * xy)
        guard abs(divisor) > 1e-3 else { return nil }
        let c = P(x * yy - y * xy, y * xx - x * xy) / divisor
        return (o + c, sqrtf(simd_length_squared(c) + square / Float(p.count)))
    }

    /// Whether the pen turned sharply somewhere, other than where the ends meet.
    private static func hasCorners(_ p: [P], on oval: Oval) -> Bool {
        // Seen as if the oval was round, or its narrow ends would count.
        let along = P(cosf(oval.angle), sinf(oval.angle)), aside = P(-along.y, along.x)
        let q = p.map { P(simd_dot($0 - oval.center, along), simd_dot($0 - oval.center, aside)) / oval.radius }
        return (5..<q.count - 5).contains { i in
            let a = q[i - 1] - q[i - 4], b = q[i + 4 < q.count ? i + 4 : i + 4 - q.count] - q[i + 1]
            // 90° at the corner of a box, about 40° on a circle.
            return abs(atan2f(a.x * b.y - a.y * b.x, simd_dot(a, b))) > 1.45
        }
    }

    private static func error(of p: [P], from oval: Oval) -> Float {
        let along = P(cosf(oval.angle), sinf(oval.angle)), aside = P(-along.y, along.x)
        return rootMean(p.map { point in
            let q = P(simd_dot(point - oval.center, along), simd_dot(point - oval.center, aside)) / oval.radius
            let r = max(simd_length(q), 0.001)
            return (r - 1) * r / max(simd_length(q / oval.radius), 1e-9)
        })
    }

    private static func rootMean(_ d: [Float]) -> Float { sqrtf(d.reduce(0) { $0 + $1 * $1 } / Float(d.count)) }

    // MARK: Triangles and parallelograms

    /// The corners that leave the least between the sides and the ink.
    private static func fittingPolygon(_ p: [P], corners k: Int) -> [P]? {
        let n = p.count, shortest = n / 12
        // How far the ink strays from a side that starts at one point and is so many points long.
        var stray = [Float](repeating: .infinity, count: n * n)
        for i in 0..<n {
            let a = p[i]
            var xx: Float = 0, yy: Float = 0, xy: Float = 0
            for span in 1..<(n - shortest) {
                let d = p[(i + span) % n] - a, length = simd_length_squared(d)
                if span >= shortest, length > 0 { stray[i * n + span] = max(0, d.y * d.y * xx - 2 * d.x * d.y * xy + d.x * d.x * yy) / length }
                xx += d.x * d.x
                yy += d.y * d.y
                xy += d.x * d.y
            }
        }
        var best = Float.infinity, chosen: [Int] = []
        // One corner is in the first half: no side takes up more than that.
        for start in 0..<(n / 2) {
            var cost = [Float](repeating: .infinity, count: n + 1), from = [[Int]](repeating: [], count: k + 1)
            cost[0] = 0
            for side in 1...k {
                var next = [Float](repeating: .infinity, count: n + 1), came = [Int](repeating: 0, count: n + 1)
                for end in (side == k ? n : side * shortest)...(side == k ? n : n - shortest) {
                    for begin in 0..<max(1, end - shortest + 1) where cost[begin] < .infinity && end - begin < n - shortest {
                        let total = cost[begin] + stray[(start + begin) % n * n + end - begin]
                        if total < next[end] { (next[end], came[end]) = (total, begin) }
                    }
                }
                cost = next
                from[side] = came
            }
            guard cost[n] < best else { continue }
            best = cost[n]
            var at = n
            chosen = (1...k).reversed().map { side in
                at = from[side][at]
                return (start + at) % n
            }.reversed()
        }
        guard chosen.count == k else { return nil }

        // Hands round off corners. The straight parts between them tell where they were meant to be.
        let sides = (0..<k).map { i -> (point: P, way: P) in
            let first = chosen[i], span = (chosen[(i + 1) % k] - first + n) % n, skip = max(1, span / 6)
            let middle = (skip...max(skip, span - skip)).map { p[(first + $0) % n] }
            let center = middle.reduce(P.zero, +) / Float(middle.count), d = p[(first + span) % n] - p[first]
            var xx: Float = 0, yy: Float = 0, xy: Float = 0
            for q in middle {
                let o = q - center
                xx += o.x * o.x
                yy += o.y * o.y
                xy += o.x * o.y
            }
            let angle = atan2f(2 * xy, xx - yy) / 2
            return (center, middle.count > 2 ? P(cosf(angle), sinf(angle)) : simd_normalize(d))
        }
        let size = sqrtf(abs(area(of: p)))
        var corners: [P] = []
        for i in 0..<k {
            let a = sides[(i + k - 1) % k], b = sides[i], cross = a.way.x * b.way.y - a.way.y * b.way.x
            guard abs(cross) > 0.2 else { return nil }
            let d = b.point - a.point, corner = a.point + a.way * ((d.x * b.way.y - d.y * b.way.x) / cross)
            guard simd_distance(corner, p[chosen[i]]) < size * 0.4 else { return nil }
            corners.append(corner)
        }
        return corners
    }

    private static func error(of p: [P], from corners: [P]) -> Float {
        rootMean(p.map { point in
            corners.indices.map { i -> Float in
                let a = corners[i], d = corners[(i + 1) % corners.count] - a
                return simd_distance(point, a + d * max(0, min(1, simd_dot(point - a, d) / max(simd_length_squared(d), 0.001))))
            }.min()!
        })
    }

    /// Whether four corners are really three: one of them hardly turns, or two are next to each other.
    private static func hasUselessCorner(_ c: [P]) -> Bool {
        let around = length(of: c + [c[0]])
        return c.indices.contains { i in
            let a = c[i] - c[(i + c.count - 1) % c.count], b = c[(i + 1) % c.count] - c[i]
            return simd_length(b) < around * 0.05 || simd_dot(simd_normalize(a), simd_normalize(b)) > 0.92
        }
    }

    /// With a right angle, equal sides and a level side where it nearly has them.
    private static func neatTriangle(_ corners: [P]) -> [P] {
        var c = corners
        let sides = (0..<3).map { simd_distance(c[$0], c[($0 + 1) % 3]) }, mean = (sides[0] + sides[1] + sides[2]) / 3
        func way(_ i: Int, _ j: Int) -> P { simd_normalize(c[j] - c[i]) }
        // 0 for a right angle.
        let leans = (0..<3).map { i -> Float in abs(simd_dot(way(i, (i + 1) % 3), way(i, (i + 2) % 3))) }
        if let i = leans.indices.min(by: { leans[$0] < leans[$1] }), leans[i] < 0.2 {
            // The longer side at the right angle sets the direction.
            let j = (i + 1) % 3, k = (i + 2) % 3
            var a = simd_distance(c[i], c[j]), b = simd_distance(c[i], c[k])
            let (long, short) = a >= b ? (j, k) : (k, j), along = way(i, long), across = P(-along.y, along.x)
            let up: Float = simd_dot(c[short] - c[i], across) < 0 ? -1 : 1
            if abs(a - b) < max(a, b) * 0.1 { (a, b) = ((a + b) / 2, (a + b) / 2) }
            c[long] = c[i] + along * max(a, b)
            c[short] = c[i] + across * up * min(a, b)
        } else if sides.allSatisfy({ abs($0 - mean) < mean * 0.1 }) {
            // All sides equal, around the same middle.
            let center = (c[0] + c[1] + c[2]) / 3, turn: Float = area(of: c) < 0 ? -1 : 1
            let start = (0..<3).map { i -> P in
                let d = simd_normalize(c[i] - center), a: Float = -turn * Float(i) * (2 * .pi / 3)
                return P(d.x * cosf(a) - d.y * sinf(a), d.x * sinf(a) + d.y * cosf(a))
            }.reduce(P.zero, +)
            let first = atan2f(start.y, start.x), radius = mean / sqrtf(3)
            c = (0..<3).map { i -> P in
                let a: Float = first + turn * Float(i) * (2 * .pi / 3)
                return center + P(cosf(a), sinf(a)) * radius
            }
        } else if let i = (0..<3).first(where: { i -> Bool in
            let a = sides[i], b = sides[(i + 2) % 3]
            return abs(a - b) < max(a, b) * 0.1
        }) {
            // The tip above the middle of the third side.
            let j = (i + 1) % 3, k = (i + 2) % 3, middle = (c[j] + c[k]) / 2, along = way(j, k)
            c[i] -= along * simd_dot(c[i] - middle, along)
        }
        if let turn = leveling(c), abs(turn) < 0.17 { c = turned(c, by: turn) }
        return c
    }

    /// The nearest parallelogram, or nil for other shapes with four sides. A proper rectangle or square if it is anywhere near one.
    private static func neatParallelogram(_ c: [P]) -> (corners: [P], isSlanted: Bool)? {
        let center = c.reduce(P.zero, +) / 4
        var u = (c[1] - c[0] + c[2] - c[3]) / 4, v = (c[2] - c[1] + c[3] - c[0]) / 4
        func corners() -> [P] { [center - u - v, center + u - v, center + u + v, center - u + v] }
        let size = simd_length(u) + simd_length(v)
        guard min(simd_length(u), simd_length(v)) > 0, zip(c, corners()).allSatisfy({ simd_distance($0, $1) < size * 0.16 }) else { return nil }

        let lean = abs(simd_dot(simd_normalize(u), simd_normalize(v))), isSlanted = lean >= 0.34
        guard lean < 0.94 else { return nil }
        if !isSlanted {
            // Both sides turn by the same amount until they are square to each other.
            var a = simd_length(u), b = simd_length(v)
            if abs(a - b) < max(a, b) * 0.16 { (a, b) = ((a + b) / 2, (a + b) / 2) }
            let way = simd_normalize(u), side = simd_normalize(v), up: Float = way.x * side.y - way.y * side.x < 0 ? -1 : 1
            let along = simd_normalize(way + P(side.y, -side.x) * up)
            u = along * a
            v = P(-along.y, along.x) * up * b
        }
        if let turn = leveling(corners()), abs(turn) < (isSlanted ? 0.15 : 0.21) {
            let there = turned([u, v], by: turn, about: .zero)
            (u, v) = (there[0], there[1])
        }
        return (corners(), isSlanted)
    }

    /// The smallest turn that makes one of the sides level or upright.
    private static func leveling(_ c: [P]) -> Float? {
        c.indices.map { i -> Float in
            let d = c[(i + 1) % c.count] - c[i], angle = atan2f(d.y, d.x), step = Float.pi / 2
            return (angle / step).rounded() * step - angle
        }.min { abs($0) < abs($1) }
    }

    private static func turned(_ c: [P], by angle: Float, about point: P? = nil) -> [P] {
        let center = point ?? c.reduce(P.zero, +) / Float(c.count), s = sinf(angle), k = cosf(angle)
        return c.map { center + P(($0.x - center.x) * k - ($0.y - center.y) * s, ($0.x - center.x) * s + ($0.y - center.y) * k) }
    }
}
