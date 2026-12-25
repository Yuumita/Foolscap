import CoreGraphics
import Foundation
import Metal
import Testing
import simd

@testable import FoolscapCore

@Suite(.needsGPU) struct RenderTests {
    let renderer = try! InkRenderer.make()

    func render(_ items: [InkItem], _ size: Int = 200, scale: Float = 1) throws -> Pixels {
        Pixels(try renderer.image(of: items, width: size, height: size, viewport: Viewport(scale: scale)))
    }

    @Test func inkIsOpaqueInsideAndTransparentOutside() throws {
        let p = try render([InkItem(line(SIMD2(40, 100), SIMD2(160, 100), color: red, width: 20))])
        let inside = p[100, 100]
        #expect(inside.a == 255 && inside.r == 255 && inside.g == 64)
        #expect(p[100, 60].a == 0)
        #expect(p[5, 5].a == 0)
    }

    @Test func inkAreaMatchesGeometry() throws {
        // A 120 x 20 capsule: rectangle plus two half discs.
        let p = try render([InkItem(line(SIMD2(40, 100), SIMD2(160, 100), width: 20))])
        #expect(abs(p.ink - (120 * 20 + .pi * 100)) < 60)
    }

    @Test func overlapInsideOneStrokeLeavesNoSeams() throws {
        let back = [SIMD2<Float>(40, 100), SIMD2(160, 100), SIMD2(40, 100)]
        var points: [InkPoint] = []
        for (i, p) in back.enumerated() { points.append(InkPoint(x: p.x, y: p.y, p: 0.5, t: Float(i) * 0.2)) }
        let stroke = Stroke(kind: .highlighter, points: points, color: white, width: 30, smoothing: 0)
        let p = try render([InkItem(stroke)])
        let values = Set((50...90).map { p[$0, 100].a })
        #expect(values.count == 1, "A translucent stroke that crosses itself must stay one even tone, got \(values)")
    }

    @Test func dimmedInkStaysEvenWhereStrokesCross() throws {
        let a = line(SIMD2(40, 100), SIMD2(160, 100), width: 20)
        let b = line(SIMD2(100, 40), SIMD2(100, 160), width: 20)
        let p = try render([InkItem(a, alpha: 0.3), InkItem(b, alpha: 0.3)])
        #expect(p[100, 100].a == p[60, 100].a)
    }

    /// The eraser fades strokes as it touches them. Only their surroundings are drawn again, which must
    /// look exactly as if everything had been.
    @Test func redrawingOneSpotGivesTheSamePicture() throws {
        let strokes = [
            line(SIMD2(20, 40), SIMD2(180, 60), color: red, width: 9), line(SIMD2(100, 10), SIMD2(90, 190), width: 7),
            line(SIMD2(20, 100), SIMD2(180, 110), color: InkColor(hex: 0xFFFF00), width: 40, kind: .highlighter),
            line(SIMD2(60, 20), SIMD2(140, 180), width: 12), line(SIMD2(150, 120), SIMD2(190, 190), color: red, width: 6),
        ]
        for scale: Float in [1, 0.73, 2.4] {
            for faded in strokes.indices {
                let viewport = Viewport(scale: scale, offset: SIMD2(3.4, -7.7))
                let after = strokes.indices.map { InkItem(strokes[$0], alpha: $0 == faded ? 0.15 : 1) }
                func picture(_ body: (InkRenderer.Target, MTLCommandBuffer) throws -> Void) throws -> [UInt8] {
                    let target = try renderer.makeTarget(width: 260, height: 240, cpuReadable: true)
                    let commands = try #require(renderer.queue.makeCommandBuffer())
                    try body(target, commands)
                    commands.commit()
                    commands.waitUntilCompleted()
                    var bytes = [UInt8](repeating: 0, count: 260 * 240 * 4)
                    target.texture.getBytes(&bytes, bytesPerRow: 260 * 4, from: MTLRegionMake2D(0, 0, 260, 240), mipmapLevel: 0)
                    return bytes
                }
                let whole = try picture { try renderer.draw(after, into: $0, viewport: viewport, clear: true, commands: $1) }
                let region = strokes[faded].bounds
                let spot = try picture {
                    try renderer.draw(strokes.map { InkItem($0) }, into: $0, viewport: viewport, clear: true, commands: $1)
                    let near = after.filter { $0.stroke.bounds.intersects(InkRenderer.surroundings(of: region, at: scale)) }
                    try renderer.draw(near, into: $0, viewport: viewport, clear: true, region: region, commands: $1)
                }
                let worst = zip(whole, spot).map { abs(Int($0) - Int($1)) }.max() ?? 0
                #expect(worst == 0, "stroke \(faded) at \(scale): differs by \(worst)")
            }
        }
    }

    @Test func highlighterGoesUnderInk() throws {
        let ink = line(SIMD2(40, 100), SIMD2(160, 100), color: red, width: 10)
        let marker = line(SIMD2(40, 100), SIMD2(160, 100), color: InkColor(hex: 0xFFFF00), width: 40, kind: .highlighter)
        let p = try render([InkItem(ink), InkItem(marker)])
        #expect(p[100, 100].g == 64)
        #expect(p[100, 85].a > 80 && p[100, 85].a < 110)
    }

    @Test func partialRevealShowsOnlyTheBeginning() throws {
        let stroke = line(SIMD2(40, 100), SIMD2(160, 100), width: 10)
        let half = Reveal(node: stroke.geometry.nodes.count / 2, fraction: 0)
        let p = try render([InkItem(stroke, reveal: half)])
        #expect(p[60, 100].a == 255)
        #expect(p[140, 100].a == 0)
    }

    @Test func colorsKeepTheirPaintingOrder() throws {
        let a = line(SIMD2(40, 100), SIMD2(160, 100), color: red, width: 20)
        let b = line(SIMD2(100, 40), SIMD2(100, 160), color: white, width: 20)
        #expect(try render([InkItem(a), InkItem(b)])[100, 100].g == 255)
        #expect(try render([InkItem(b), InkItem(a)])[100, 100].g == 64)
    }

    @Test func playingForwardMatchesJumpingThere() throws {
        // The incremental player must give exactly the picture a from-scratch render gives.
        let strokes = (0..<6).map {
            line(SIMD2(20, 20 + Float($0) * 25), SIMD2(180, 40 + Float($0) * 25), color: $0 % 2 == 0 ? white : red)
        }
        let performance = ClipPerformance(before: [], strokes: strokes, timing: ClipTiming(strokes: strokes, pacing: Pacing()))
        let viewport = Viewport(scale: 1)

        func picture(_ player: PerformancePlayer, _ time: Double) throws -> [UInt8] {
            let frame = try renderer.makeTarget(width: 200, height: 200, cpuReadable: true)
            let commands = renderer.queue.makeCommandBuffer()!
            try player.draw(performance, at: time, viewport: viewport, into: frame, commands: commands)
            commands.commit()
            commands.waitUntilCompleted()
            var bytes = [UInt8](repeating: 0, count: 200 * 200 * 4)
            frame.texture.getBytes(&bytes, bytesPerRow: 800, from: MTLRegionMake2D(0, 0, 200, 200), mipmapLevel: 0)
            return bytes
        }
        let player = try PerformancePlayer(renderer: renderer, width: 200, height: 200)
        var previous = 0
        for i in 1...40 {
            let time = performance.timing.duration * Double(i) / 40
            let played = try picture(player, time)
            let jumped = try picture(try PerformancePlayer(renderer: renderer, width: 200, height: 200), time)
            #expect(zip(played, jumped).allSatisfy { abs(Int($0) - Int($1)) <= 2 })
            let ink = played.reduce(0) { $0 + Int($1) }
            #expect(ink >= previous, "Ink must never disappear while a clip plays")
            previous = ink
        }
    }
}
