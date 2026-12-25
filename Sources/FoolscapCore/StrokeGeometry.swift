import CoreGraphics
import Foundation
import simd

/// How a stroke draws itself: two clocks, hand time and ink length, that the timing model blends.
/// Only clips need it, so it is worked out when a clip asks. Sketches never do.
public struct StrokeClock {
    /// Cumulative hand time at each node, with hesitations inside the stroke squeezed out.
    public let handTime: [Float]
    /// Cumulative ink length at each node.
    public let length: [Float]

    public var totalHandTime: Float { handTime.last ?? 0 }
    public var totalLength: Float { length.last ?? 0 }

    /// Units per second for ink that doesn't know when it was drawn.
    private static let steadySpeed: Float = 900

    init(stroke: Stroke) {
        self.init(points: stroke.points, width: stroke.width, smoothing: stroke.smoothing,
                  pressureResponse: stroke.pressureResponse, nib: stroke.nib, lineStyle: stroke.lineStyle, isTimed: stroke.isTimed)
    }

    public init(points: [InkPoint], width: Float, smoothing: Float, pressureResponse: Float,
                nib: Nib = .round, lineStyle: LineStyle = .solid, isTimed: Bool = true) {
        let (nodes, times) = StrokeGeometry.chain(points, width: width, smoothing: smoothing, pressureResponse: pressureResponse,
                                                  nib: nib, lineStyle: lineStyle, isTimed: isTimed)
        var lengths = [Float](repeating: 0, count: nodes.count)
        for i in nodes.indices.dropFirst() {
            lengths[i] = lengths[i - 1] + simd_distance(SIMD2(nodes[i].x, nodes[i].y), SIMD2(nodes[i - 1].x, nodes[i - 1].y))
        }
        length = lengths
        handTime = isTimed ? StrokeGeometry.withoutHesitation(times: times, lengths: lengths) : lengths.map { $0 / Self.steadySpeed }
    }
}

/// The renderable form of a stroke: a chain of round-capped tapered capsules.
public struct StrokeGeometry {
    /// x, y, radius, link. link == 1 joins this node to the next one, 0 ends the chain.
    public let nodes: [SIMD4<Float>]
    public let bounds: CGRect

    init(stroke: Stroke) {
        self.init(
            points: stroke.points, width: stroke.width, smoothing: stroke.smoothing,
            pressureResponse: stroke.kind == .highlighter ? 0 : stroke.pressureResponse,
            nib: stroke.nib, lineStyle: stroke.lineStyle, isTimed: stroke.isTimed)
    }

    public init(points raw: [InkPoint], width: Float, smoothing: Float, pressureResponse: Float,
                nib: Nib = .round, lineStyle: LineStyle = .solid, isTimed: Bool = true) {
        let nodes = Self.chain(raw, width: width, smoothing: smoothing, pressureResponse: pressureResponse,
                               nib: nib, lineStyle: lineStyle, isTimed: isTimed).nodes
        var minP = SIMD2<Float>(repeating: .infinity)
        var maxP = SIMD2<Float>(repeating: -.infinity)
        for node in nodes {
            let c = SIMD2(node.x, node.y)
            minP = simd_min(minP, c - node.z)
            maxP = simd_max(maxP, c + node.z)
        }
        // Copied, because the room set aside while building it is up to twice what it needs.
        self.nodes = nodes.withUnsafeBufferPointer { Array($0) }
        bounds = CGRect(x: CGFloat(minP.x), y: CGFloat(minP.y), width: CGFloat(maxP.x - minP.x), height: CGFloat(maxP.y - minP.y))
    }

    private init(nodes: [SIMD4<Float>], bounds: CGRect) {
        self.nodes = nodes
        self.bounds = bounds
    }

    func shifted(by offset: SIMD2<Float>) -> StrokeGeometry {
        let shift = SIMD4(offset.x, offset.y, 0, 0)
        return StrokeGeometry(nodes: nodes.map { $0 + shift }, bounds: bounds.offsetBy(dx: CGFloat(offset.x), dy: CGFloat(offset.y)))
    }

    // MARK: Pipeline stages

    /// The samples that make the shape: without duplicates, and without the jitter of the hand.
    static func settle(_ raw: [InkPoint], smoothing: Float) -> [InkPoint] { smooth(clean(raw), sigma: smoothing) }

    /// The nodes, and when the pen passed each of them. Samples without times are settled already.
    static func chain(_ raw: [InkPoint], width: Float, smoothing: Float, pressureResponse: Float,
                      nib: Nib, lineStyle: LineStyle, isTimed: Bool) -> (nodes: [SIMD4<Float>], times: [Float]) {
        let samples = isTimed || raw.isEmpty ? settle(raw, smoothing: smoothing) : raw

        func radius(_ p: Float) -> Float {
            // 1.0 at medium pressure, roughly 0.2 at a feather touch, 1.6 when pressing hard.
            let response = 0.2 + 1.4 * powf(max(0, min(1, p)), 0.8)
            return max(0.2, width * 0.5 * (1 + (response - 1) * pressureResponse))
        }

        var nodes: [SIMD4<Float>] = []
        var times: [Float] = []
        nodes.reserveCapacity(samples.count * 3)
        times.reserveCapacity(samples.count * 3)

        func push(_ s: SIMD4<Float>) {  // s = x, y, pressure, t
            nodes.append(SIMD4(s.x, s.y, radius(s.z), 1))
            times.append(s.w)
        }

        let v = samples.map { SIMD4($0.x, $0.y, $0.p, $0.t) }
        if v.count == 1 {
            push(v[0])
            push(v[0])
        } else if v.count == 2 {
            subdivide(from: v[0], control: (v[0] + v[1]) / 2, to: v[1], includeStart: true, push)
        } else {
            // Quadratic B-spline: samples are control points, midpoints lie on the curve. It never
            // overshoots, and pressure and time stay monotone where the input is.
            var start = v[0]
            for i in 1..<(v.count - 1) {
                let end = i == v.count - 2 ? v[i + 1] : (v[i] + v[i + 1]) / 2
                subdivide(from: start, control: v[i], to: end, includeStart: i == 1, push)
                start = end
            }
        }
        if nib == .calligraphy { applyBroadNib(&nodes) }
        if lineStyle != .solid {
            // No more than a hundred thousand dashes, however far a line goes.
            let length = zip(nodes, nodes.dropFirst()).reduce(Float(0)) { $0 + simd_distance(SIMD2($1.0.x, $1.0.y), SIMD2($1.1.x, $1.1.y)) }
            breakUp(&nodes, &times, style: lineStyle, width: max(width, length / 200_000))
        }
        nodes[nodes.count - 1].w = 0
        return (nodes, times)
    }

    /// Forces strictly increasing time and drops samples too close together to carry information.
    static func clean(_ raw: [InkPoint]) -> [InkPoint] {
        guard var last = raw.first else { return [InkPoint(x: 0, y: 0, p: 0.5, t: 0)] }
        var out = [last]
        for (i, point) in raw.enumerated().dropFirst() {
            let isEnd = i == raw.count - 1
            if point.t - last.t < 0.0015 && !isEnd { continue }
            if isEnd && point.position == last.position { continue }
            var next = point
            next.t = max(point.t, last.t + 0.0001)
            out.append(next)
            last = next
        }
        return out
    }

    /// Time-domain Gaussian smoothing. The pen naturally slows at corners, so equal time windows
    /// iron out hand jitter while keeping corners crisp. The window shrinks to nothing at both ends,
    /// so ink starts and stops exactly where the pen did and live ink never lags behind the nib.
    static func smooth(_ s: [InkPoint], sigma: Float) -> [InkPoint] {
        guard s.count > 2, sigma > 0.0005, let first = s.first, let last = s.last else { return s }
        var out = s
        for i in s.indices {
            let t = s[i].t
            let reach = min(t - first.t, last.t - t)
            let window = min(2 * sigma, reach)
            let pressureWindow = 2 * max(sigma, 0.012)
            let k = window > 0 ? -2 / (window * window) : 0
            let kp = -2 / (pressureWindow * pressureWindow)

            var position = SIMD2<Float>.zero
            var positionWeight: Float = 0
            var pressure: Float = 0
            var pressureWeight: Float = 0

            func add(_ j: Int) -> Bool {
                let dt = s[j].t - t
                let distance = abs(dt)
                if distance > pressureWindow && distance > window { return false }
                if distance <= window {
                    let w = expf(k * dt * dt)
                    position += s[j].position * w
                    positionWeight += w
                }
                if distance <= pressureWindow {
                    let w = expf(kp * dt * dt)
                    pressure += s[j].p * w
                    pressureWeight += w
                }
                return true
            }

            _ = add(i)
            var j = i - 1
            while j >= 0, add(j) { j -= 1 }
            j = i + 1
            while j < s.count, add(j) { j += 1 }

            out[i].x = position.x / positionWeight
            out[i].y = position.y / positionWeight
            out[i].p = pressure / pressureWeight
        }
        return out
    }

    private static func subdivide(
        from a: SIMD4<Float>, control c: SIMD4<Float>, to b: SIMD4<Float>, includeStart: Bool,
        _ push: (SIMD4<Float>) -> Void
    ) {
        let hull = simd_distance(SIMD2(a.x, a.y), SIMD2(c.x, c.y)) + simd_distance(SIMD2(c.x, c.y), SIMD2(b.x, b.y))
        let steps = max(1, min(512, Int((hull / 1.5).rounded(.up))))
        if includeStart { push(a) }
        for i in 1...steps {
            let u = Float(i) / Float(steps)
            let ab = a + (c - a) * u
            let cb = c + (b - c) * u
            push(ab + (cb - ab) * u)
        }
    }

    /// Caps how slowly the pen may move relative to the stroke's typical speed. Stopping to think
    /// with the pen still down therefore costs no time in the clip.
    static func withoutHesitation(times: [Float], lengths: [Float]) -> [Float] {
        let n = times.count
        var out = [Float](repeating: 0, count: n)
        guard n > 1, let total = lengths.last, total > 0.5 else { return out }

        var segments: [(speed: Float, length: Float)] = []
        segments.reserveCapacity(n)
        for i in 1..<n {
            let ds = lengths[i] - lengths[i - 1]
            let dt = max(times[i] - times[i - 1], 1e-6)
            if ds > 0 { segments.append((ds / dt, ds)) }
        }
        segments.sort { $0.speed < $1.speed }
        var covered: Float = 0
        var typical = segments.last?.speed ?? 1
        for segment in segments {
            covered += segment.length
            if covered >= total / 2 {
                typical = segment.speed
                break
            }
        }

        let slowest = max(typical * 0.2, 1)
        for i in 1..<n {
            let ds = lengths[i] - lengths[i - 1]
            let dt = max(times[i] - times[i - 1], 0)
            out[i] = out[i - 1] + min(dt, ds / slowest)
        }
        return out
    }

    /// Varies the width with the direction of travel, like a flat nib held at 40 degrees.
    private static func applyBroadNib(_ nodes: inout [SIMD4<Float>]) {
        let n = nodes.count
        guard n > 2 else { return }
        let nibAngle: Float = -40 * .pi / 180
        var factor = [Float](repeating: 1, count: n)
        for i in 0..<n {
            // Look a little way around the node, so the direction is steady even where nodes are dense.
            let a = nodes[max(0, i - 3)], b = nodes[min(n - 1, i + 3)]
            let d = SIMD2(b.x - a.x, b.y - a.y)
            if simd_length(d) > 1e-3 { factor[i] = 0.3 + 1.0 * abs(sinf(atan2f(d.y, d.x) - nibAngle)) }
            else if i > 0 { factor[i] = factor[i - 1] }
        }
        // Running average, so the width never jumps at a corner.
        let reach = 4
        for i in 0..<n {
            let window = factor[max(0, i - reach)...min(n - 1, i + reach)]
            nodes[i].z = max(0.2, nodes[i].z * window.reduce(0, +) / Float(window.count))
        }
    }

    /// Cuts the chain into dashes or dots. Time and length still run across the gaps, so a dashed
    /// line draws itself at the same pace as a solid one.
    private static func breakUp(_ nodes: inout [SIMD4<Float>], _ times: inout [Float], style: LineStyle, width: Float) {
        let width = max(width, 0.5)
        let on: Float = style == .dashed ? width * 2.6 : 0
        let off: Float = style == .dashed ? width * 2.6 : width * 2.2
        var out: [SIMD4<Float>] = []
        var outTimes: [Float] = []
        func put(_ node: SIMD4<Float>, _ time: Float, joined: Bool) {
            out.append(SIMD4(node.x, node.y, node.z, joined ? 1 : 0))
            outTimes.append(time)
        }

        var drawing = true
        var left = on
        put(nodes[0], times[0], joined: true)
        if style == .dotted {
            put(nodes[0], times[0], joined: false)
            drawing = false
            left = off
        }
        for i in 1..<nodes.count {
            let a = nodes[i - 1], b = nodes[i]
            let span = simd_distance(SIMD2(a.x, a.y), SIMD2(b.x, b.y))
            var done: Float = 0
            while span - done > left {
                done += left
                let u = done / span
                let cut = a + (b - a) * u
                let time = times[i - 1] + (times[i] - times[i - 1]) * u
                if drawing {
                    put(cut, time, joined: false)
                    drawing = false
                    left = off
                } else {
                    put(cut, time, joined: true)
                    if style == .dotted {
                        put(cut, time, joined: false)
                        left = off
                    } else {
                        drawing = true
                        left = on
                    }
                }
            }
            left -= span - done
            if drawing { put(b, times[i], joined: true) }
        }
        nodes = out
        times = outTimes
    }

    // MARK: Hit testing

    /// True if a round brush swept from `a` to `b` touches the ink.
    public func touches(from a: SIMD2<Float>, to b: SIMD2<Float>, radius: Float) -> Bool {
        let swept = CGRect(
            x: CGFloat(min(a.x, b.x) - radius), y: CGFloat(min(a.y, b.y) - radius),
            width: CGFloat(abs(a.x - b.x) + 2 * radius), height: CGFloat(abs(a.y - b.y) + 2 * radius))
        // CGRect.intersects is false for zero-area rects, so never test one.
        guard bounds.insetBy(dx: -0.5, dy: -0.5).intersects(swept.insetBy(dx: -0.5, dy: -0.5)) else { return false }
        for i in 0..<(nodes.count - 1) {
            let p = SIMD2(nodes[i].x, nodes[i].y)
            let q = SIMD2(nodes[i + 1].x, nodes[i + 1].y)
            let reach = radius + max(nodes[i].z, nodes[i + 1].z)
            if segmentDistanceSquared(a, b, p, q) <= reach * reach { return true }
        }
        return false
    }

    public func distance(to point: SIMD2<Float>) -> Float {
        var best = Float.infinity
        for i in 0..<(nodes.count - 1) {
            let p = SIMD2(nodes[i].x, nodes[i].y)
            let q = SIMD2(nodes[i + 1].x, nodes[i + 1].y)
            let d = pointSegmentDistanceSquared(point, p, q).squareRoot() - max(nodes[i].z, nodes[i + 1].z)
            best = min(best, d)
        }
        return best
    }

    /// How much of the ink lies inside a closed polygon, 0...1.
    public func fraction(inside polygon: [SIMD2<Float>]) -> Float {
        guard polygon.count > 2 else { return 0 }
        var inside = 0
        for node in nodes where contains(polygon, SIMD2(node.x, node.y)) { inside += 1 }
        return Float(inside) / Float(nodes.count)
    }
}

func pointSegmentDistanceSquared(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
    let ab = b - a
    let l2 = simd_length_squared(ab)
    let t = l2 > 0 ? max(0, min(1, simd_dot(p - a, ab) / l2)) : 0
    return simd_distance_squared(p, a + ab * t)
}

func segmentDistanceSquared(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>, _ d: SIMD2<Float>) -> Float {
    func cross(_ o: SIMD2<Float>, _ p: SIMD2<Float>, _ q: SIMD2<Float>) -> Float {
        (p.x - o.x) * (q.y - o.y) - (p.y - o.y) * (q.x - o.x)
    }
    let d1 = cross(c, d, a), d2 = cross(c, d, b), d3 = cross(a, b, c), d4 = cross(a, b, d)
    if ((d1 > 0) != (d2 > 0)) && ((d3 > 0) != (d4 > 0)) && d1 != d2 && d3 != d4 { return 0 }
    return min(
        min(pointSegmentDistanceSquared(a, c, d), pointSegmentDistanceSquared(b, c, d)),
        min(pointSegmentDistanceSquared(c, a, b), pointSegmentDistanceSquared(d, a, b)))
}

func contains(_ polygon: [SIMD2<Float>], _ p: SIMD2<Float>) -> Bool {
    var inside = false
    var j = polygon.count - 1
    for i in polygon.indices {
        let a = polygon[i], b = polygon[j]
        if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x {
            inside.toggle()
        }
        j = i
    }
    return inside
}
