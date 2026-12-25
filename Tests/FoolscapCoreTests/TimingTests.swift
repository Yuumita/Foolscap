import Foundation
import Testing
import simd

@testable import FoolscapCore

@Suite struct TimingTests {
    let strokes = [
        line(SIMD2(0, 0), SIMD2(100, 0), seconds: 0.2),
        line(SIMD2(0, 50), SIMD2(400, 50), seconds: 0.4),
        Stroke(points: [InkPoint(x: 10, y: 10, p: 0.5, t: 0)], color: white, width: 6),
    ]

    @Test func strokesFollowEachOtherWithOnlyThePenLiftBetween() {
        let timing = ClipTiming(strokes: strokes, pacing: Pacing(speed: 1, evenness: 0, penLift: 0.05))
        #expect(timing.entries[0].start == 0)
        for (a, b) in zip(timing.entries, timing.entries.dropFirst()) {
            #expect(abs(b.start - a.end - 0.05) < 1e-9)
        }
        #expect(abs(timing.duration - timing.entries.last!.end) < 1e-9)
    }

    @Test func noPenLiftMeansNoGapAtAll() {
        let timing = ClipTiming(strokes: strokes, pacing: Pacing(speed: 1, evenness: 0.5, penLift: 0))
        for (a, b) in zip(timing.entries, timing.entries.dropFirst()) { #expect(abs(b.start - a.end) < 1e-9) }
    }

    @Test func fixedDurationIsExact() {
        for seconds in [0.5, 2.0, 7.25] {
            let timing = ClipTiming(strokes: strokes, pacing: Pacing(), fixedDuration: seconds)
            #expect(abs(timing.duration - seconds) < 1e-9)
            #expect(abs(timing.entries.last!.end - seconds) < 1e-9)
        }
    }

    @Test func speedScalesDuration() {
        let slow = ClipTiming(strokes: strokes, pacing: Pacing(speed: 1))
        let fast = ClipTiming(strokes: strokes, pacing: Pacing(speed: 2))
        #expect(abs(slow.duration / fast.duration - 2) < 1e-6)
    }

    @Test func evenPacingMovesThePenAtOneSpeed() {
        let timing = ClipTiming(strokes: Array(strokes.prefix(2)), pacing: Pacing(speed: 1, evenness: 1, penLift: 0))
        // Four times the ink takes four times as long.
        #expect(abs(timing.entries[1].duration / timing.entries[0].duration - 4) < 0.05)
    }

    @Test func revealGrowsSmoothlyFromNothingToEverything() {
        for evenness in [0.0, 0.5, 1.0] {
            let timing = ClipTiming(strokes: strokes, pacing: Pacing(speed: 1, evenness: evenness, penLift: 0))
            let stroke = strokes[1]
            let entry = timing.entries[1]
            #expect(timing.reveal(of: 1, stroke: stroke, at: entry.start) == nil)
            var previous: Float = 0
            var biggestStep: Float = 0
            for i in 1...100 {
                let r = timing.reveal(of: 1, stroke: stroke, at: entry.start + entry.duration * Double(i) / 100)!
                let position = r.node == stroke.geometry.nodes.count - 1
                    ? stroke.clock.totalLength
                    : stroke.clock.length[r.node]
                        + r.fraction * (stroke.clock.length[r.node + 1] - stroke.clock.length[r.node])
                #expect(position >= previous)
                biggestStep = max(biggestStep, position - previous)
                previous = position
            }
            #expect(abs(previous - stroke.clock.totalLength) < 0.01)
            #expect(biggestStep < stroke.clock.totalLength * 0.03)
        }
    }

    @Test func completedCountsFinishedStrokes() {
        let timing = ClipTiming(strokes: strokes, pacing: Pacing())
        #expect(timing.completed(at: 0) == 0)
        #expect(timing.completed(at: timing.entries[0].end + 0.001) == 1)
        #expect(timing.completed(at: timing.duration) == 3)
    }

    @Test func emptyClipHasNoDuration() {
        #expect(ClipTiming(strokes: [], pacing: Pacing(), fixedDuration: 4).duration == 0)
    }
}
