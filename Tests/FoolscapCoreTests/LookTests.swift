import CoreGraphics
import Foundation
import ImageIO
import Testing
import simd

@testable import FoolscapCore

@Suite(.needsGPU) struct LookTests {
    let renderer = try! InkRenderer.make()

    func render(_ stroke: Stroke, _ size: Int = 400) throws -> Pixels {
        Pixels(try renderer.image(of: [InkItem(stroke)], width: size, height: size, viewport: Viewport(scale: 1)))
    }
    func styled(_ style: LineStyle, nib: Nib = .round) -> Stroke {
        Stroke(points: line(SIMD2(40, 200), SIMD2(360, 200)).points, color: white, width: 8, nib: nib, lineStyle: style)
    }
    /// Number of separate pieces of ink along the line.
    func pieces(_ p: Pixels) -> Int {
        (1..<400).filter { p[$0, 200].a > 128 && p[$0 - 1, 200].a <= 128 }.count
    }

    @Test func dashesAndDotsLeaveGaps() throws {
        #expect(try pieces(render(styled(.solid))) == 1)
        let dashes = try pieces(render(styled(.dashed))), dots = try pieces(render(styled(.dotted)))
        #expect(dashes >= 6 && dashes <= 9)
        #expect(dots >= 16 && dots <= 21)
    }

    @Test func dashedLinesDrawAtTheSamePace() {
        let solid = styled(.solid).clock, dashed = styled(.dashed).clock, dotted = styled(.dotted).clock
        for g in [dashed, dotted] {
            #expect(abs(g.totalLength - solid.totalLength) < 12)
            #expect(abs(g.totalHandTime - solid.totalHandTime) < 0.02)
            #expect(zip(g.handTime, g.handTime.dropFirst()).allSatisfy { $0 <= $1 })
        }
    }

    @Test func broadNibIsThickOneWayAndThinTheOther() {
        func width(_ to: SIMD2<Float>) -> Float {
            let s = Stroke(points: line(SIMD2(200, 200), to).points, color: white, width: 10, pressureResponse: 0, nib: .calligraphy)
            return s.geometry.nodes[s.geometry.nodes.count / 2].z
        }
        #expect(width(SIMD2(300, 300)) > width(SIMD2(300, 116)) * 3)
    }

    @Test func aTapWorksInEveryStyle() {
        for style in LineStyle.allCases {
            for nib in Nib.allCases {
                let dot = Stroke(points: [InkPoint(x: 5, y: 5, p: 0.5, t: 0)], color: white, width: 6, nib: nib, lineStyle: style)
                #expect(dot.geometry.nodes.count >= 2 && dot.bounds.width > 2)
            }
        }
    }

    @Test func shapesReachTheirCorners() {
        let a = SIMD2<Float>(100, 100), b = SIMD2<Float>(300, 220)
        for shape in [ShapeKind.line, .arrow, .rectangle, .ellipse, .triangle, .rightTriangle, .polygon] {
            let stroke = Stroke(points: shape.points(from: a, to: b, regular: false, width: 6), color: white, width: 6, smoothing: 0)
            let box = stroke.bounds
            #expect(abs(box.minX - 97) < 3 && abs(box.maxX - 303) < 3, "\(shape)")
            #expect(stroke.clock.totalHandTime > 0.05, "\(shape)")
        }
        let rectangle = Stroke(points: ShapeKind.rectangle.points(from: a, to: b, regular: false, width: 6), color: white, width: 6, smoothing: 0)
        for corner in [a, b, SIMD2(300, 100), SIMD2(100, 220)] { #expect(rectangle.geometry.distance(to: corner) < -2, "corners stay sharp") }
    }

    @Test func regularShapesAreRegular() {
        let square = ShapeKind.rectangle.points(from: .zero, to: SIMD2(100, -60), regular: true, width: 4)
        #expect(square.map(\.x).max() == 100 && square.map(\.y).min() == -100)
        let level = ShapeKind.line.points(from: .zero, to: SIMD2(100, 9), regular: true, width: 4)
        #expect(level.allSatisfy { abs($0.y) < 0.001 })
    }

    @Test func inkOutsideTheViewIsSkippedWithoutChangingThePicture() throws {
        let visible = line(SIMD2(40, 100), SIMD2(160, 100)), far = line(SIMD2(5000, 5000), SIMD2(6000, 6000))
        let edge = line(SIMD2(150, 150), SIMD2(900, 150))
        func picture(_ strokes: [Stroke]) throws -> [UInt8] {
            Pixels(try renderer.image(of: strokes.map { InkItem($0) }, width: 200, height: 200, viewport: Viewport(scale: 1))).bytes
        }
        #expect(try picture([visible, far, edge]) == picture([visible, edge]))
    }

    @Test func zoomedOutInkKeepsItsWeight() throws {
        let stroke = line(SIMD2(100, 1000), SIMD2(1900, 1000), width: 30)
        let far = Pixels(try renderer.image(of: [InkItem(stroke)], width: 200, height: 200, viewport: Viewport(scale: 0.1)))
        #expect(abs(far.ink - 1800 * 0.1 * 30 * 0.1) < 40)
    }
}
