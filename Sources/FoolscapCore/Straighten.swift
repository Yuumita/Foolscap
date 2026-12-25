import Foundation
import simd

/// Turns a line, circle, triangle or parallelogram drawn by hand into a true one.
///
/// It looks at one finished stroke. Handwriting must stay handwriting, so it only acts on strokes well
/// larger than letters, and only if one shape fits clearly better than the others.
public enum Straighten {
    typealias P = SIMD2<Float>

    enum Shape: Equatable {
        case line
        /// `radius.x` is measured along `angle`.
        case ellipse(center: P, radius: P, angle: Float)
        /// Three or four corners in the order they were drawn.
        case polygon([P])
    }

    /// - Parameter unit: how many canvas units a point on the screen is. What counts as large is a matter of the hand, not of the zoom.
    /// - Returns: nil if the stroke should stay as it is.
    public static func straightened(_ stroke: Stroke, unit: Float) -> Stroke? {
        let points = stroke.points
        guard let shape = shape(of: points.map(\.position), unit: unit) else { return nil }
        var new: [InkPoint]
        switch shape {
        case .line: new = line(along: points)
        case _ where stroke.kind == .highlighter: return nil
        case .ellipse(let center, let radius, let angle): new = ellipse(center, radius, angle, like: points)
        case .polygon(let corners): new = Trace.corners(corners + [corners[0]])
        }
        if shape != .line {
            // As long as it took by hand, with the pressure it was mostly drawn with.
            let pressure = median(of: points), seconds = min(3, movingTime(of: points)), stretch = max(1, seconds / max(new.last?.t ?? 1, 0.01))
            new = new.map { InkPoint(x: $0.x, y: $0.y, p: pressure, t: $0.t * stretch) }
        }
        return Stroke(kind: stroke.kind, points: new, color: stroke.color, width: stroke.width, smoothing: 0, pressureResponse: stroke.pressureResponse,
                      nib: stroke.nib, lineStyle: stroke.lineStyle, isTimed: stroke.isTimed, isFixed: stroke.isFixed)
    }

    /// A ruler-straight line from the first to the last point.
    public static func line(along points: [InkPoint]) -> [InkPoint] {
        guard let first = points.first, let last = points.last else { return points }
        let a = first.position
        var d = last.position - a
        let length = simd_length(d)
        guard length > 1 else { return [first] }

        // Nearly level, upright or diagonal lines become exactly that.
        let angle = atan2f(d.y, d.x), step = Float.pi / 4, snapped = (angle / step).rounded() * step
        if abs(angle - snapped) < 0.06 { d = P(cosf(snapped), sinf(snapped)) * length }

        // Gently eased at both ends.
        let p = median(of: points), seconds = max(0.12, min(movingTime(of: points), 1.5)), n = max(8, Int(length / 6))
        return (0...n).map { i in
            let u = Float(i) / Float(n), eased = u * u * (3 - 2 * u) * 0.5 + u * 0.5, q = a + d * eased
            return InkPoint(x: q.x, y: q.y, p: p, t: seconds * u)
        }
    }

    private static func median(of points: [InkPoint]) -> Float {
        let pressures = points.map(\.p).sorted()
        return pressures[pressures.count / 2]
    }

    /// Without the time the pen stood still.
    private static func movingTime(of points: [InkPoint]) -> Float {
        zip(points, points.dropFirst()).filter { simd_distance($0.position, $1.position) > 0.3 }.reduce(Float(0)) { $0 + min(0.05, $1.1.t - $1.0.t) }
    }

    /// Starts where the pen did, and goes the same way around.
    private static func ellipse(_ center: P, _ radius: P, _ angle: Float, like points: [InkPoint]) -> [InkPoint] {
        let along = P(cosf(angle), sinf(angle)), aside = P(-along.y, along.x)
        let from = points[0].position - center, start = atan2f(simd_dot(from, aside) / radius.y, simd_dot(from, along) / radius.x)
        let way: Float = area(of: points.map(\.position)) < 0 ? -1 : 1
        let around = .pi * (radius.x + radius.y), n = max(48, min(400, Int(around / 5))), seconds = Trace.seconds(around)
        return (0...n).map { i in
            let u = Float(i) / Float(n), a = start + way * u * 2 * .pi, q = center + along * radius.x * cosf(a) + aside * radius.y * sinf(a)
            return InkPoint(x: q.x, y: q.y, p: 0.5, t: seconds * u)
        }
    }

    // MARK: Recognising

    static func shape(of raw: [P], unit: Float) -> Shape? {
        guard unit > 0, unit.isFinite, raw.count > 3, raw.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        let length = length(of: raw)
        guard length > 80 * unit else { return nil }
        if isLine(raw, length: length, unit: unit) { return .line }
        guard let loop = loop(in: evenly(raw, length: length, count: 128), length: length) else { return nil }

        let low = loop.reduce(loop[0], simd_min), size = loop.reduce(loop[0], simd_max) - low
        let longer = max(size.x, size.y) / unit, shorter = min(size.x, size.y) / unit
        guard longer >= 90, shorter >= 30, goesAroundOnce(loop) else { return nil }
        let area = abs(area(of: loop)), around = Self.length(of: loop + [loop[0]])
        guard area > 0.018 * around * around else { return nil }
        // Errors are relative to a circle of the same area.
        let scale = sqrtf(area / .pi)

        let oval = fittingEllipse(loop), triangle = fittingPolygon(loop, corners: 3), quad = fittingPolygon(loop, corners: 4)
        let ovalError = oval.map { error(of: loop, from: $0) / scale } ?? .infinity
        let triangleError = triangle.map { error(of: loop, from: $0) / scale } ?? .infinity
        let quadError = quad.map { error(of: loop, from: $0) / scale } ?? .infinity
        // Four corners fit at least as well as three, so a triangle only has to come close.
        let isTriangle = triangleError < max(quadError * 1.5, 0.03) || quad.map(hasUselessCorner) ?? true
        let (corners, polygonError) = isTriangle ? (triangle, triangleError) : (quad, quadError)

        guard min(ovalError, polygonError) < 0.075 else { return nil }
        if ovalError < polygonError * 0.75, let oval {
            // An upright zero, however large it is written.
            if size.x < size.y * 0.72, longer < 180 { return nil }
            return .ellipse(center: oval.center, radius: oval.radius, angle: oval.angle)
        }
        guard polygonError < ovalError * 0.75, let corners else { return nil }
        guard let neat = isTriangle ? neatTriangle(corners) : neatParallelogram(corners) else { return nil }
        // From the corner next to where the pen went down.
        let first = neat.indices.min { simd_distance(neat[$0], raw[0]) < simd_distance(neat[$1], raw[0]) }!
        return .polygon(Array(neat[first...] + neat[..<first]))
    }

    /// Longer lines have to be straighter in proportion: a gentle curve is often meant to be one.
    private static func isLine(_ p: [P], length: Float, unit: Float) -> Bool {
        let a = p[0], b = p[p.count - 1], span = simd_distance(a, b)
        guard span > 80 * unit, length < span * 1.1 else { return false }
        let across = P(a.y - b.y, b.x - a.x) / span, allowed = span * 0.03 + 2 * unit
        return p.allSatisfy { abs(simd_dot($0 - a, across)) <= allowed }
    }

    /// The closed part, without what sticks out where the ends cross.
    private static func loop(in p: [P], length: Float) -> [P]? {
        let most = p.count / 9, step = length / Float(p.count - 1)
        var best = (cost: Float.infinity, gap: Float.infinity, first: 0, last: 0)
        for i in 0...most {
            for j in p.count - 1 - most..<p.count {
                let gap = simd_distance(p[i], p[j]), cost = gap + Float(i + p.count - 1 - j) * step * 0.25
                if cost < best.cost { best = (cost, gap, i, j) }
            }
        }
        guard best.gap < length * 0.09 else { return nil }
        let closed = Array(p[best.first...best.last]) + [p[best.first]]
        return Array(evenly(closed, length: Self.length(of: closed), count: 49).dropLast())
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
    private static func area(of p: [P]) -> Float {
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
        // Nearly round or nearly level becomes exactly that.
        if oval.radius.y > oval.radius.x * 0.85 {
            let radius = sqrtf(oval.radius.x * oval.radius.y)
            return Oval(center: oval.center, radius: P(radius, radius), angle: 0)
        }
        let level = (oval.angle / (.pi / 2)).rounded() * .pi / 2
        if abs(oval.angle - level) < 0.2 { oval.angle = level }
        return oval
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

    /// Turned so that a nearly level or upright side is exactly that, and with a true right angle if there almost is one.
    private static func neatTriangle(_ corners: [P]) -> [P]? {
        var c = corners
        if let turn = leveling(c), abs(turn) < 0.12 { c = turned(c, by: turn) }
        for i in 0..<3 {
            let a = c[i], b = c[(i + 1) % 3], d = c[(i + 2) % 3], ab = simd_normalize(b - a), ad = d - a
            guard abs(simd_dot(ab, simd_normalize(ad))) < 0.12 else { continue }
            // Moves the shorter of its sides.
            if simd_distance(a, b) >= simd_length(ad) {
                c[(i + 2) % 3] = a + P(-ab.y, ab.x) * (simd_dot(ad, P(-ab.y, ab.x)) < 0 ? -1 : 1) * simd_length(ad)
            } else {
                let way = simd_normalize(ad), across = P(-way.y, way.x)
                c[(i + 1) % 3] = a + across * (simd_dot(b - a, across) < 0 ? -1 : 1) * simd_distance(a, b)
            }
            // The other side may be the one that was level.
            if let turn = leveling(c), abs(turn) < 0.12 { c = turned(c, by: turn) }
            break
        }
        return c
    }

    /// The nearest parallelogram, or nil for other shapes with four sides. Nearly right angles become exactly that, and so do nearly equal sides of a rectangle.
    private static func neatParallelogram(_ c: [P]) -> [P]? {
        let center = c.reduce(P.zero, +) / 4
        var u = (c[1] - c[0] + c[2] - c[3]) / 4, v = (c[2] - c[1] + c[3] - c[0]) / 4
        func corners() -> [P] { [center - u - v, center + u - v, center + u + v, center - u + v] }
        let size = simd_length(u) + simd_length(v)
        guard min(simd_length(u), simd_length(v)) > 0, zip(c, corners()).allSatisfy({ simd_distance($0, $1) < size * 0.16 }) else { return nil }

        let lean = simd_dot(simd_normalize(u), simd_normalize(v))
        guard abs(lean) < 0.94 else { return nil }
        if abs(lean) < 0.17 {
            // The longer side sets the direction.
            var a = simd_length(u), b = simd_length(v)
            if abs(a - b) < max(a, b) * 0.1 { (a, b) = ((a + b) / 2, (a + b) / 2) }
            let way = a >= b ? simd_normalize(u) : simd_normalize(P(v.y, -v.x) * (simd_dot(P(v.y, -v.x), u) < 0 ? -1 : 1))
            let across = P(-way.y, way.x)
            u = way * a
            v = across * (simd_dot(across, v) < 0 ? -b : b)
        }
        if let turn = leveling(corners()), abs(turn) < 0.14 {
            let there = turned([u, v], by: turn, about: .zero)
            (u, v) = (there[0], there[1])
        }
        return corners()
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
