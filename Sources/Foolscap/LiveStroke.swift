import Foundation
import FoolscapCore
import simd

/// The stroke currently under the pen.
final class LiveStroke {
    let kind: StrokeKind
    let color: InkColor
    let width: Float
    let smoothing: Float
    let pressureResponse: Float
    let nib: Nib
    let lineStyle: LineStyle
    /// Drawn as a ruler-straight line from the first to the last point.
    var isLine = false

    private var points: [InkPoint]
    private let startTime: TimeInterval
    private var stillSince: TimeInterval
    private var stillAt: SIMD2<Float>

    init(kind: StrokeKind, color: InkColor, width: Float, smoothing: Float, pressureResponse: Float,
         nib: Nib = .round, lineStyle: LineStyle = .solid, start: SIMD2<Float>, pressure: Float, time: TimeInterval) {
        self.kind = kind
        self.color = color
        self.width = width
        self.smoothing = smoothing
        self.pressureResponse = pressureResponse
        self.nib = nib
        self.lineStyle = lineStyle
        points = [InkPoint(x: start.x, y: start.y, p: pressure, t: 0)]
        startTime = time
        stillSince = time
        stillAt = start
    }

    func add(_ p: SIMD2<Float>, pressure: Float?, time: TimeInterval, stillness: Float) {
        guard let last = points.last else { return }
        if simd_distance(p, stillAt) > stillness {
            stillAt = p
            stillSince = time
        }
        points.append(InkPoint(x: p.x, y: p.y, p: pressure ?? last.p, t: Float(max(0, time - startTime))))
    }

    /// Holding the pen still at the end of a nearly straight stroke snaps it into a line.
    func shouldStraighten(now: TimeInterval) -> Bool {
        guard !isLine, now - stillSince > 0.5, let a = points.first?.position, let b = points.last?.position else { return false }
        let length = simd_distance(a, b)
        guard length > 60 else { return false }
        let normal = SIMD2(-(b.y - a.y), b.x - a.x) / length
        let bulge = points.map { abs(simd_dot($0.position - a, normal)) }.max() ?? 0
        let travelled = zip(points, points.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0.position, $1.1.position) }
        return bulge < max(6, length * 0.06) && travelled < length * 1.25
    }

    func stroke() -> Stroke {
        Stroke(kind: kind, points: isLine ? line() : points, color: color, width: width,
               smoothing: isLine ? 0 : smoothing, pressureResponse: pressureResponse, nib: nib, lineStyle: lineStyle)
    }

    private func line() -> [InkPoint] {
        guard let first = points.first, let last = points.last else { return points }
        let a = first.position
        var d = last.position - a
        let length = simd_length(d)
        guard length > 1 else { return [first] }

        // Nearly level, upright or diagonal lines become exactly that.
        let angle = atan2f(d.y, d.x)
        let step = Float.pi / 4
        let snapped = (angle / step).rounded() * step
        if abs(angle - snapped) < 0.06 { d = SIMD2(cosf(snapped), sinf(snapped)) * length }

        // An even line at the pressure it was mostly drawn with, gently eased at both ends.
        let pressures = points.map(\.p).sorted()
        let p = pressures[pressures.count / 2]
        let moving = zip(points, points.dropFirst()).filter { simd_distance($0.position, $1.position) > 0.3 }
            .reduce(Float(0)) { $0 + min(0.05, $1.1.t - $1.0.t) }
        let seconds = max(0.12, min(moving, 1.5))
        let n = max(8, Int(length / 6))
        return (0...n).map { i in
            let u = Float(i) / Float(n)
            let eased = u * u * (3 - 2 * u) * 0.5 + u * 0.5
            let q = a + d * eased
            return InkPoint(x: q.x, y: q.y, p: p, t: seconds * u)
        }
    }
}
