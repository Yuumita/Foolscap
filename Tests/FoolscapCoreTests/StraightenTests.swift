import Foundation
import Testing
import simd

@testable import FoolscapCore

/// Shapes drawn by an unsteady hand, and handwriting that must be left alone.
@Suite struct StraightenTests {
    typealias P = SIMD2<Float>

    /// The same shaky hand every time.
    struct Hand: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return (state ^ (state >> 22)) &* 2685821657736338717
        }
        mutating func off(_ range: Float) -> Float { Float.random(in: -range...range, using: &self) }
    }

    /// Follows a path with slow wobbles of about `wobble`, rounds off its corners, and misses the end by `slip`.
    static func draw(_ corners: [P], wobble: Float, slip: P = .zero, seed: UInt64, rounding: Int = 6) -> [P] {
        var hand = Hand(state: seed &* 7919 &+ 13), path: [P] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            let n = max(2, Int(simd_distance(a, b) / 4))
            for i in 0..<n { path.append(a + (b - a) * Float(i) / Float(n)) }
        }
        path.append(corners.last!)
        let phases = (0..<6).map { _ in hand.off(.pi) }, n = Float(path.count)
        path = path.enumerated().map { i, p in
            let u = Float(i) / n * 2 * .pi
            func wave(_ k: Int) -> Float { (sinf(u + phases[k]) + 0.6 * sinf(2.3 * u + phases[k + 1]) + 0.3 * sinf(5.1 * u + phases[k + 2])) / 1.3 }
            return p + P(wave(0), wave(3)) * wobble + slip * Float(i) / n + P(hand.off(0.4), hand.off(0.4))
        }
        return path.indices.map { i in
            let near = path[max(0, i - rounding)...min(path.count - 1, i + rounding)]
            let few = min(i, path.count - 1 - i, rounding)
            return few < rounding ? path[max(0, i - few)...min(path.count - 1, i + few)].reduce(.zero, +) / Float(2 * few + 1) : near.reduce(.zero, +) / Float(near.count)
        }
    }

    static func oval(_ center: P, _ radius: P, angle: Float = 0, from: Float = -1.8, turn: Float = 2 * .pi) -> [P] {
        (0...90).map { i in
            let a = from + turn * Float(i) / 90, q = P(radius.x * cosf(a), radius.y * sinf(a))
            return center + P(q.x * cosf(angle) - q.y * sinf(angle), q.x * sinf(angle) + q.y * cosf(angle))
        }
    }

    enum Kind: String { case line, circle, ellipse, triangle, square, rectangle, parallelogram, other, none }

    static func kind(_ points: [P], unit: Float = 1, _ sensitivity: Straighten.Sensitivity = .medium) -> Kind {
        switch Straighten.shape(of: points, unit: unit, sensitivity: sensitivity) {
        case nil: return .none
        case .line: return .line
        case .ellipse(_, let radius, _): return radius.x == radius.y ? .circle : .ellipse
        case .polygon(let c) where c.count == 3: return .triangle
        case .polygon(let c):
            let u = c[1] - c[0], v = c[2] - c[1]
            guard simd_distance(c[2] - c[3], u) < 0.1 else { return .other }
            guard abs(simd_dot(simd_normalize(u), simd_normalize(v))) < 0.001 else { return .parallelogram }
            return abs(simd_length(u) - simd_length(v)) < 0.1 ? .square : .rectangle
        }
    }

    /// How often each kind is recognised in many attempts, for messages that say what went wrong.
    private func counts(_ tries: Int = 60, _ make: (UInt64) -> [P]) -> [Kind: Int] {
        (0..<UInt64(tries)).reduce(into: [:]) { $0[Self.kind(make($1)), default: 0] += 1 }
    }

    @Test(arguments: [
        (Kind.line, [P(100, 100), P(500, 130)], Float(4)), (.line, [P(100, 100), P(190, 96)], 1.5), (.line, [P(300, 700), P(340, 100)], 6),
        (.circle, oval(P(300, 300), P(100, 100)), 5), (.circle, oval(P(300, 300), P(50, 50), from: 0.4, turn: -2 * .pi), 2),
        (.ellipse, oval(P(300, 300), P(180, 90)), 5), (.ellipse, oval(P(300, 300), P(200, 100), angle: 0.7), 5),
        (.triangle, [P(300, 100), P(480, 400), P(120, 400), P(300, 100)], 5), (.triangle, [P(100, 100), P(100, 400), P(500, 400), P(100, 100)], 5),
        (.square, [P(100, 100), P(400, 100), P(400, 400), P(100, 400), P(100, 100)], 4),
        (.rectangle, [P(100, 100), P(100, 300), P(500, 300), P(500, 100), P(100, 100)], 5),
        // Started in the middle of a side.
        (.rectangle, [P(300, 100), P(500, 100), P(500, 220), P(100, 220), P(100, 100), P(300, 100)], 3),
        (.parallelogram, [P(200, 100), P(600, 100), P(480, 300), P(80, 300), P(200, 100)], 5),
    ])
    func shapesAreRecognised(_ wanted: Kind, _ path: [P], _ wobble: Float) {
        let size = simd_length(path.reduce(path[0], simd_max) - path.reduce(path[0], simd_min))
        let seen = counts { seed in
            var hand = Hand(state: seed)
            return Self.draw(path, wobble: wobble, slip: path.count > 2 ? P(hand.off(size * 0.05), hand.off(size * 0.05)) : .zero, seed: seed)
        }
        #expect(seen[wanted, default: 0] >= 54, "\(wanted) seen as \(seen)")
    }

    /// A quick circle: squashed, lumpy or with flat sides, and with ends that miss each other or overlap.
    static func quickCircle(_ seed: UInt64, _ center: P = P(300, 300), radius: Float = 90, flat: Float) -> [P] {
        var hand = Hand(state: seed &* 104729 &+ 7)
        for _ in 0..<5 { _ = hand.next() }
        let squash = 0.88 + hand.off(0.12), tilt = hand.off(.pi), from = hand.off(.pi), way: Float = seed % 2 == 0 ? 1 : -1
        let turn = 2 * Float.pi * (1.015 + hand.off(0.105)), spiral = hand.off(0.14), power = 2 + flat
        let lumps = (2...5).map { (k: Float($0), size: hand.off(0.075) / Float($0 - 1), at: hand.off(.pi)) }
        return (0...100).map { i in
            let u = Float(i) / 100, a = from + way * turn * u
            var r = radius * (1 + spiral * (u - 0.5))
            for lump in lumps { r += radius * lump.size * sinf(lump.k * a + lump.at) }
            r *= powf(powf(abs(cosf(a)), power) + powf(abs(sinf(a)), power), -1 / power)
            let q = P(r * cosf(a), r * squash * sinf(a))
            return center + P(q.x * cosf(tilt) - q.y * sinf(tilt), q.x * sinf(tilt) + q.y * cosf(tilt)) + P(hand.off(0.4), hand.off(0.4))
        }
    }

    @Test(arguments: [Float(0), 0.4, 0.8]) func quickCirclesAreCircles(flat: Float) {
        for radius in [Float(48), 140] {
            let seen = counts(60) { Self.quickCircle($0, radius: radius, flat: flat) }
            #expect(seen[.circle, default: 0] >= 57, "radius \(radius) seen as \(seen)")
            #expect(seen.keys.allSatisfy { [.circle, .ellipse, .none].contains($0) }, "\(seen)")
        }
    }

    @Test func properShapesComeFirst() {
        // Up to about 15° off, it was meant to be a rectangle.
        for lean in [Float(0), 25, 50] {
            let box = [P(100 + lean, 100), P(400 + lean, 104), P(400, 300), P(100, 296), P(100 + lean, 100)]
            let seen = counts { Self.draw(box, wobble: 4, seed: $0) }
            #expect(seen[.rectangle, default: 0] >= 57, "leaning \(lean) seen as \(seen)")
        }
        let square = counts { Self.draw([P(100, 100), P(300, 100), P(300, 320), P(100, 320), P(100, 100)], wobble: 3, seed: $0) }
        #expect(square[.square, default: 0] >= 54, "\(square)")
        // Nearly equal sides become equal, and the base level.
        guard case .polygon(let c) = Straighten.shape(of: Self.draw([P(300, 100), P(425, 330), P(165, 322), P(300, 100)], wobble: 3, seed: 3), unit: 1), c.count == 3 else {
            Issue.record("not a triangle")
            return
        }
        let sides = (0..<3).map { simd_distance(c[$0], c[($0 + 1) % 3]) }
        #expect(sides.max()! - sides.min()! < 0.1 && (0..<3).contains { abs(c[$0].y - c[($0 + 1) % 3].y) < 0.1 }, "\(c)")
    }

    @Test func sensitivityIsAMatterOfSizeAndCare() {
        func circles(_ radius: Float, _ sensitivity: Straighten.Sensitivity) -> Int {
            (0..<40).filter { Self.kind(Self.quickCircle($0, radius: radius, flat: 0), sensitivity) == .circle }.count
        }
        #expect(circles(35, .low) == 0 && circles(35, .medium) == 0 && circles(35, .high) >= 36)
        #expect(circles(55, .low) == 0 && circles(55, .medium) >= 37)
        #expect(circles(100, .low) >= 35)
        // Letters stay letters even at the highest.
        for shape in [Self.oval(P(100, 100), P(16, 22)), [P(100, 60), P(98, 100)], [P(100, 70), P(120, 110), P(80, 110), P(100, 70)]] {
            #expect(Self.kind(Self.draw(shape, wobble: 0.5, seed: 4, rounding: 1), .high) == .none)
        }
    }

    @Test func recognisedShapesAreNeat() throws {
        // Level, square and right where they nearly are.
        let box = Self.draw([P(100, 104), P(500, 96), P(504, 300), P(98, 306), P(100, 104)], wobble: 3, seed: 1)
        guard case .polygon(let c) = Straighten.shape(of: box, unit: 1) else { throw Problem() }
        #expect(abs(c[0].y - c[1].y) < 0.01 && abs(c[1].x - c[2].x) < 0.01 && simd_distance(c[0], P(100, 100)) < 15, "\(c)")
        let corner = Self.draw([P(100, 100), P(104, 400), P(500, 396), P(100, 100)], wobble: 3, seed: 2)
        guard case .polygon(let t) = Straighten.shape(of: corner, unit: 1), t.count == 3 else { throw Problem() }
        #expect(abs(simd_dot(simd_normalize(t[0] - t[1]), simd_normalize(t[2] - t[1]))) < 0.001 && abs(t[1].y - t[2].y) < 0.01, "\(t)")
        // Neither moved nor resized.
        guard case .ellipse(let center, let radius, _) = Straighten.shape(of: Self.draw(Self.oval(P(300, 300), P(100, 100)), wobble: 4, seed: 3), unit: 1) else { throw Problem() }
        #expect(simd_distance(center, P(300, 300)) < 8 && abs(radius.x - 100) < 8)
    }
    struct Problem: Error {}

    @Test func otherDrawingsStayAsTheyAre() {
        func none(_ what: String, _ path: [P], wobble: Float = 2) {
            let seen = counts(30) { Self.draw(path, wobble: wobble, seed: $0) }
            #expect(seen[.none, default: 0] >= 29, "\(what) seen as \(seen)")
        }
        // Parentheses, a wave, an arc, an open box, a tick.
        none("a parenthesis", Self.oval(P(150, 100), P(30, 75), from: -2.4, turn: -1.5))
        none("an integral sign", [P(66, -12), P(52, -20), P(40, 8), P(34, 60), P(28, 115), P(16, 132), P(2, 120)].map { $0 * 1.5 })
        none("a wave", (0...80).map { P(Float($0) * 6, 40 * sinf(Float($0) / 8)) })
        none("a parabola", (0...80).map { let x = Float($0) / 40 - 1; return P(x * 200, -x * x * 300) })
        none("half a circle", Self.oval(P(200, 200), P(100, 100), turn: .pi))
        none("a C", Self.oval(P(200, 200), P(100, 100), from: -0.8, turn: -4.6))
        none("three sides of a box", [P(100, 100), P(100, 400), P(400, 400), P(400, 100)])
        none("a tick", [P(100, 200), P(160, 300), P(320, 60)])
        none("a D", [P(100, 100)] + Self.oval(P(100, 200), P(130, 100), from: -.pi / 2, turn: .pi) + [P(100, 100)])
        none("a trapezium", [P(200, 100), P(300, 100), P(500, 300), P(80, 300), P(200, 100)])
        none("a star", (0...5).map { let a = Float($0) * 4 * .pi / 5; return P(200 + 150 * sinf(a), 200 - 150 * cosf(a)) })
        none("an eight", (0...90).map { let a = Float($0) / 90 * 2 * .pi; return P(200 + 60 * sinf(2 * a), 200 + 120 * cosf(a)) })
        none("a cloud", (0...180).map { let a = Float($0) / 90 * .pi; return P(300, 300) + P(cosf(a), sinf(a)) * (140 + 30 * sinf(6 * a)) })
        none("a large zero", Self.oval(P(100, 100), P(38, 60)))
        none("a six", [P(230, 60), P(170, 130), P(140, 210)] + Self.oval(P(190, 260), P(55, 60), from: .pi, turn: -2 * .pi))
        none("a spiral", (0...120).map { let a = Float($0) / 10; return P(300, 300) + P(cosf(a), sinf(a)) * a * 12 })
        none("a drop", [P(200, 60), P(140, 180)] + Self.oval(P(200, 220), P(70, 70), from: .pi * 1.1, turn: -.pi * 1.2) + [P(200, 60)])
        none("a scribble", (0...200).map { P(Float($0), 60 * sinf(Float($0) / 3)) })
    }

    @Test func handwritingStaysAsItIs() {
        // Letters 50 points high: ovals, sticks, dashes, deltas and boxes.
        for shape in [Self.oval(P(100, 100), P(20, 26)), [P(100, 60), P(98, 112)], [P(100, 100), P(130, 101)], [P(100, 70), P(125, 115), P(75, 115), P(100, 70)],
                      [P(100, 100), P(140, 100), P(140, 140), P(100, 140), P(100, 100)]] {
            #expect(Self.kind(Self.draw(shape, wobble: 0.5, seed: 4, rounding: 1)) == .none)
            // Zooming out doesn't make them letters any less, but zooming in means that they are drawn large.
            #expect(Self.kind(Self.draw(shape.map { $0 * 4 }, wobble: 2, seed: 4), unit: 4) == .none)
        }
        #expect(Self.kind(Self.draw(Self.oval(P(100, 100), P(24, 26)), wobble: 0.5, seed: 4, rounding: 1), unit: 0.25) == .circle)
        for odd in [[], [P(1, 1)], [P](repeating: P(5, 5), count: 50), [P(0, 0), P(.nan, 5), P(300, 5), P(900, 5)]] { #expect(Self.kind(odd) == .none) }
    }

    @Test func aStraightenedStrokeKeepsItsPen() throws {
        let path = Self.draw(Self.oval(P(300, 300), P(100, 100), from: 1, turn: -2 * .pi), wobble: 3, seed: 5)
        let points = path.enumerated().map { InkPoint(x: $1.x, y: $1.y, p: 0.7, t: Float($0) * 0.02) }
        let stroke = Stroke(points: points, color: red, width: 9, smoothing: 0.03, pressureResponse: 0.4, nib: .calligraphy, lineStyle: .dashed)
        let new = try #require(Straighten.straightened(stroke, unit: 1))
        #expect(new.id != stroke.id && new.color == red && new.width == 9 && new.lineStyle == .dashed && new.isTimed)
        // As wide as the pen is set to, like anything from the shape tool.
        #expect(new.pressureResponse == 0 && new.smoothing == 0 && new.nib == .round && new.points.allSatisfy { $0.p == 0.5 } && simd_distance(new.points[0].position, path[0]) < 12)
        // The same way around, and as long as it took.
        func way(_ p: [P]) -> Float { zip(p, p.dropFirst()).reduce(Float(0)) { let a = $1.0 - P(300, 300), b = $1.1 - P(300, 300); return $0 + a.x * b.y - a.y * b.x } }
        #expect(way(new.points.map(\.position)) * way(path) > 0)
        #expect(abs(new.points.last!.t - min(3, points.last!.t)) < 0.2, "\(new.points.last!.t)")
        #expect(zip(new.points, new.points.dropFirst()).allSatisfy { $0.t <= $1.t })
        // A highlighter only makes lines.
        #expect(Straighten.straightened(Stroke(kind: .highlighter, points: points, color: red, width: 40), unit: 1) == nil)
        #expect(Straighten.straightened(line(P(0, 0), P(400, 10)), unit: 1)?.points.allSatisfy { $0.y == 0 } == true)
    }

    @Test func itTakesNoTimeToSpeakOf() {
        let circle = Self.draw(Self.oval(P(300, 300), P(200, 200)), wobble: 5, seed: 6)
        // Unoptimised, as tests are. The app itself is many times faster.
        #expect(work { for _ in 0..<5 { _ = Straighten.shape(of: circle, unit: 1) } } / 5 < 0.25)
    }
}
