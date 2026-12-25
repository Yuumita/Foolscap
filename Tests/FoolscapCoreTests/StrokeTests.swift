import Foundation
import Testing
import simd

@testable import FoolscapCore

@Suite struct StrokeTests {
    @Test func strokeStartsAndEndsWhereThePenDid() {
        let stroke = line(SIMD2(100, 100), SIMD2(400, 250)), g = stroke.geometry
        #expect(simd_distance(SIMD2(g.nodes.first!.x, g.nodes.first!.y), SIMD2(100, 100)) < 0.01)
        #expect(simd_distance(SIMD2(g.nodes.last!.x, g.nodes.last!.y), SIMD2(400, 250)) < 0.01)
        #expect(abs(stroke.clock.totalLength - simd_distance(SIMD2(100, 100), SIMD2(400, 250))) < 0.5)
    }

    @Test func smoothingRemovesJitterButKeepsShape() {
        var noisy: [InkPoint] = []
        for i in 0...200 {
            noisy.append(InkPoint(x: Float(i) * 2, y: 100 + (i % 2 == 0 ? 1.5 : -1.5), p: 0.5, t: Float(i) * 0.005))
        }
        func wobble(_ smoothing: Float) -> Float {
            StrokeGeometry(points: noisy, width: 6, smoothing: smoothing, pressureResponse: 0)
                .nodes.dropFirst(40).dropLast(40).map { abs($0.y - 100) }.max()!
        }
        #expect(wobble(0.02) < 0.15)
        #expect(wobble(0.02) < wobble(0) / 3)
    }

    @Test func pressureChangesWidthOnlyWhenAsked() {
        let points = (0...100).map { InkPoint(x: Float($0) * 3, y: 0, p: Float($0) / 100, t: Float($0) * 0.005) }
        let responsive = StrokeGeometry(points: points, width: 10, smoothing: 0.01, pressureResponse: 1)
        #expect(responsive.nodes.last!.z > responsive.nodes.first!.z * 3)
        let constant = StrokeGeometry(points: points, width: 10, smoothing: 0.01, pressureResponse: 0)
        #expect(constant.nodes.allSatisfy { abs($0.z - 5) < 0.001 })
    }

    @Test func aTapMakesADot() {
        let dot = Stroke(points: [InkPoint(x: 50, y: 60, p: 0.5, t: 0)], color: white, width: 10)
        #expect(dot.geometry.nodes.count == 2)
        #expect(dot.bounds.width > 8)
        #expect(dot.bounds.contains(CGPoint(x: 50, y: 60)))
    }

    @Test func holdingThePenStillCostsNoTime() {
        // Draw for 0.3 s, think for 5 s with the pen down, draw for another 0.3 s.
        var points: [InkPoint] = []
        for i in 0...60 { points.append(InkPoint(x: Float(i) * 3, y: 0, p: 0.5, t: Float(i) * 0.005)) }
        for i in 1...1000 { points.append(InkPoint(x: 180, y: 0, p: 0.5, t: 0.3 + Float(i) * 0.005)) }
        for i in 1...60 { points.append(InkPoint(x: 180 + Float(i) * 3, y: 0, p: 0.5, t: 5.3 + Float(i) * 0.005)) }
        let g = StrokeClock(points: points, width: 6, smoothing: 0.02, pressureResponse: 0)
        #expect(g.totalHandTime < 0.9)
        #expect(g.totalHandTime > 0.4)
    }

    @Test func eraserHitsInkNotEmptySpace() {
        let g = line(SIMD2(100, 100), SIMD2(300, 100)).geometry
        #expect(g.touches(from: SIMD2(200, 50), to: SIMD2(200, 150), radius: 2))
        #expect(!g.touches(from: SIMD2(200, 130), to: SIMD2(260, 130), radius: 5))
        // A fast swipe whose samples straddle the stroke still counts.
        #expect(g.touches(from: SIMD2(150, 0), to: SIMD2(250, 200), radius: 1))
    }

    @Test func codableRoundTripIsExact() throws {
        let stroke = line(SIMD2(1.25, 2.5), SIMD2(300.125, 9))
        let copy = try JSONDecoder().decode(Stroke.self, from: JSONEncoder().encode(stroke))
        #expect(copy.points == stroke.points)
        #expect(copy.id == stroke.id)
    }

    @Test func damagedStrokeDataIsRejected() throws {
        let json = try JSONEncoder().encode(line(.zero, SIMD2(10, 10)))
        var object = try JSONSerialization.jsonObject(with: json) as! [String: Any]
        object["samples"] = Data([1, 2, 3]).base64EncodedString()
        let damaged = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Stroke.self, from: damaged) }
    }

    /// In a sketch, a stroke forgets how it was written when the pen lifts. It must not change shape then,
    /// nor when it is saved, opened, moved or scaled.
    @Test func sketchInkHasTheShapeOfTheInkUnderThePen() throws {
        let points = (0...300).map { i in
            let t = Float(i) / 240
            return InkPoint(x: 200 + 90 * cosf(t * 9) + sinf(t * 400), y: 200 + 60 * sinf(t * 13), p: 0.5 + 0.3 * sinf(t * 20), t: t)
        }
        for smoothing: Float in [0, 0.02, 0.06] {
            for nib in [Nib.round, .calligraphy] {
                for style in LineStyle.allCases {
                    let live = Stroke(points: points, color: white, width: 8, smoothing: smoothing, nib: nib, lineStyle: style)
                    let settled = live.settled()
                    #expect(settled.id == live.id && !settled.isTimed && settled.points.allSatisfy { $0.t == 0 })
                    #expect(settled.geometry.nodes == live.geometry.nodes && settled.bounds == live.bounds)

                    let saved = try JSONEncoder().encode(settled)
                    let opened = try JSONDecoder().decode(Stroke.self, from: saved)
                    #expect(!opened.isTimed && opened.id == live.id && opened.geometry.nodes == live.geometry.nodes)
                    #expect(try saved.count < JSONEncoder().encode(live).count * 4 / 5)

                    let grown = InkTransform(scale: 1.7, offset: SIMD2(30, -12))
                    let a = opened.transformed(grown), b = live.transformed(grown)
                    #expect(!a.isTimed && a.geometry.nodes.count == b.geometry.nodes.count)
                    #expect(zip(a.geometry.nodes, b.geometry.nodes).allSatisfy { simd_distance($0, $1) < 0.01 })
                    #expect(!opened.recolored(red).isTimed && live.recolored(red).isTimed)
                }
            }
        }
        let dot = Stroke(points: [InkPoint(x: 5, y: 6, p: 0.5, t: 0)], color: white, width: 8)
        #expect(dot.settled().geometry.nodes == dot.geometry.nodes, "a dot stays a dot")
    }

    /// Clips need a clock for every node, and so does ink that never had one.
    @Test func everyStrokeCanBeTimed() {
        for style in LineStyle.allCases {
            let stroke = Stroke(points: line(SIMD2(0, 0), SIMD2(450, 0)).points, color: white, width: 8, lineStyle: style)
            for s in [stroke, stroke.settled()] {
                #expect(s.clock.handTime.count == s.geometry.nodes.count && s.clock.length.count == s.geometry.nodes.count)
                #expect(zip(s.clock.handTime, s.clock.handTime.dropFirst()).allSatisfy { $0 <= $1 })
            }
            #expect(abs(stroke.settled().clock.totalHandTime - 0.5) < 0.03)
        }
    }

    @Test func longStrokeGeometryIsFastEnoughForLiveInk() {
        let points = (0..<4000).map {
            InkPoint(x: 500 + 300 * cosf(Float($0) * 0.03), y: 500 + 300 * sinf(Float($0) * 0.041), p: 0.5, t: Float($0) * 0.005)
        }
        let time = work {
            _ = StrokeGeometry(points: points, width: 6, smoothing: 0.02, pressureResponse: 0.6)
        }
        // 20 seconds of uninterrupted scribble, unoptimised build. Generous so it never flakes.
        #expect(time < 0.4)
    }
}
