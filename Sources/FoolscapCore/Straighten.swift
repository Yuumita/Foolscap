import Foundation
import simd

/// Turns a line, circle, triangle or parallelogram drawn by hand into a true one.
///
/// It looks at one finished stroke. Handwriting must stay handwriting, so it only acts on strokes well
/// larger than letters, and only if one shape fits clearly better than the others.
public enum Straighten {
    /// How readily something counts as a line or shape. The higher, the smaller and the more careless it may be.
    public enum Sensitivity: String, CaseIterable, Identifiable {
        case low, medium, high
        public var id: String { rawValue }
    }

    /// - Parameter unit: how many canvas units a point on the screen is. What counts as large is a matter of the hand, not of the zoom.
    /// - Returns: what the shape tool would have drawn, or nil if the stroke should stay as it is.
    public static func straightened(_ stroke: Stroke, unit: Float, sensitivity: Sensitivity = .medium) -> Stroke? {
        let points = stroke.points
        guard let shape = shape(of: points.map(\.position), unit: unit, sensitivity: sensitivity) else { return nil }
        var new: [InkPoint]
        switch shape {
        case .line: new = line(along: points)
        case _ where stroke.kind == .highlighter: return nil
        case .ellipse(let center, let radius, let angle): new = ellipse(center, radius, angle, like: points)
        case .polygon(let corners): new = Trace.corners(corners + [corners[0]])
        }
        if shape != .line {
            // As long as it took by hand, so that it still fits what was said.
            let seconds = min(3, movingTime(of: points)), stretch = max(1, seconds / max(new.last?.t ?? 1, 0.01))
            new = new.map { InkPoint(x: $0.x, y: $0.y, p: $0.p, t: $0.t * stretch) }
        }
        // A shape is as wide as the pen is set to, all the way.
        let isShape = stroke.kind == .pen
        if isShape { new = new.map { InkPoint(x: $0.x, y: $0.y, p: 0.5, t: $0.t) } }
        return Stroke(kind: stroke.kind, points: new, color: stroke.color, width: stroke.width, smoothing: 0, pressureResponse: isShape ? 0 : stroke.pressureResponse,
                      nib: isShape ? .round : stroke.nib, lineStyle: stroke.lineStyle, isTimed: stroke.isTimed, isFixed: stroke.isFixed)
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
        if abs(angle - snapped) < 0.06 { d = SIMD2(cosf(snapped), sinf(snapped)) * length }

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
    private static func ellipse(_ center: SIMD2<Float>, _ radius: SIMD2<Float>, _ angle: Float, like points: [InkPoint]) -> [InkPoint] {
        let along = SIMD2(cosf(angle), sinf(angle)), aside = SIMD2(-along.y, along.x)
        let from = points[0].position - center, start = atan2f(simd_dot(from, aside) / radius.y, simd_dot(from, along) / radius.x)
        let way: Float = area(of: points.map(\.position)) < 0 ? -1 : 1
        let around = .pi * (radius.x + radius.y), n = max(48, min(400, Int(around / 5))), seconds = Trace.seconds(around)
        return (0...n).map { i in
            let u = Float(i) / Float(n), a = start + way * u * 2 * .pi, q = center + along * radius.x * cosf(a) + aside * radius.y * sinf(a)
            return InkPoint(x: q.x, y: q.y, p: 0.5, t: seconds * u)
        }
    }
}
