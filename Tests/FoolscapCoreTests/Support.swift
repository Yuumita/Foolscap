import CoreGraphics
import Foundation
import simd
import Testing

@testable import FoolscapCore

let white = InkColor(hex: 0xFFFFFF)
let red = InkColor(hex: 0xFF4040)

/// A straight stroke sampled like a 200 Hz tablet.
func line(
    _ a: SIMD2<Float>, _ b: SIMD2<Float>, seconds: Float = 0.3, color: InkColor = white, width: Float = 8,
    kind: StrokeKind = .pen
) -> Stroke {
    let n = max(2, Int(seconds * 200))
    let points = (0...n).map { i -> InkPoint in
        let u = Float(i) / Float(n)
        let p = a + (b - a) * u
        return InkPoint(x: p.x, y: p.y, p: 0.5, t: seconds * u)
    }
    return Stroke(kind: kind, points: points, color: color, width: width)
}

func project(_ clips: [[Stroke]]) -> Project {
    var p = Project()
    p.boards = [Board(clips: clips.enumerated().map { Clip(name: "Clip \($0.offset + 1)", strokes: $0.element) })]
    p.nextClipNumber = clips.count + 1
    return p
}

extension Trait where Self == ConditionTrait {
    /// GitHub's Macs are virtual, without the graphics processor that drawing needs. Everything else can be tested there.
    static var needsGPU: Self { .enabled(if: hasGPU, "This Mac has no graphics processor that can draw ink.") }
}

/// Only a missing one is an excuse. Anything else that goes wrong should fail a test.
private let hasGPU: Bool = {
    do { _ = try InkRenderer.make() } catch InkError.noGPU { return false } catch {}
    return true
}()

/// The seconds of work something takes. Unlike the time on the clock, it is the same on a busy computer.
func work(_ body: () throws -> Void) rethrows -> Double {
    let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    try body()
    return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9
}

struct Pixels {
    let bytes: [UInt8]
    let width: Int
    let height: Int

    init(_ image: CGImage) {
        width = image.width
        height = image.height
        bytes = [UInt8](image.dataProvider!.data! as Data)
    }

    /// Premultiplied r, g, b, a.
    subscript(x: Int, y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
        let i = (y * width + x) * 4
        return (Int(bytes[i + 2]), Int(bytes[i + 1]), Int(bytes[i]), Int(bytes[i + 3]))
    }

    var ink: Double { stride(from: 3, to: bytes.count, by: 4).reduce(0.0) { $0 + Double(bytes[$1]) / 255 } }
}
