import Foundation

/// How much of a stroke is drawn: all nodes up to `node`, plus `fraction` of the way to the next.
public struct Reveal: Equatable {
    public var node: Int
    public var fraction: Float
}

/// Turns a clip's strokes into one uninterrupted performance. Fixed strokes take no time in it: their
/// entries are empty, at the moment when it would have been their turn.
public struct ClipTiming {
    public struct Entry: Equatable {
        public var start: Double
        public var duration: Double
        public var end: Double { start + duration }
    }

    public let entries: [Entry]
    /// Length of the writing itself, without the hold at the end.
    public let duration: Double

    private let evenness: Float
    /// Ink units per second of hand time, averaged over the clip. Converts length to time.
    private let averageSpeed: Float

    /// Dots and ticks need a moment too.
    static let shortestStroke = 0.035

    public init(strokes: [Stroke], pacing: Pacing, fixedDuration: Double? = nil) {
        evenness = Float(max(0, min(1, pacing.evenness)))
        var hand: Float = 0
        var length: Float = 0
        for stroke in strokes where !stroke.isFixed {
            hand += stroke.clock.totalHandTime
            length += stroke.clock.totalLength
        }
        averageSpeed = hand > 0 && length > 0 ? length / hand : 1

        let speed = max(0.01, pacing.speed)
        var clock = 0.0
        var entries: [Entry] = []
        entries.reserveCapacity(strokes.count)
        var hasBegun = false
        for stroke in strokes {
            if stroke.isFixed {
                entries.append(Entry(start: clock, duration: 0))
                continue
            }
            if hasBegun { clock += max(0, pacing.penLift) / speed }
            hasBegun = true
            let natural = Double(Self.blend(stroke.clock, stroke.clock.length.count - 1, evenness, averageSpeed))
            let d = max(natural, Self.shortestStroke) / speed
            entries.append(Entry(start: clock, duration: d))
            clock += d
        }
        if let fixedDuration, clock > 0 {
            let fit = max(0.05, fixedDuration) / clock
            entries = entries.map { Entry(start: $0.start * fit, duration: $0.duration * fit) }
            clock *= fit
        }
        // With nothing but fixed ink, a length set by hand is how long the picture stays.
        if !hasBegun, !strokes.isEmpty, let fixedDuration { clock = max(0.05, fixedDuration) }
        self.entries = entries
        duration = clock
    }

    private static func blend(_ g: StrokeClock, _ node: Int, _ evenness: Float, _ averageSpeed: Float) -> Float {
        g.handTime[node] * (1 - evenness) + g.length[node] / averageSpeed * evenness
    }

    /// Number of strokes completely drawn at time `t`.
    public func completed(at t: Double) -> Int {
        var low = 0
        var high = entries.count
        while low < high {
            let mid = (low + high) / 2
            if entries[mid].end <= t + 1e-9 { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// How far stroke `index` has got at time `t`, or nil if it hasn't started.
    public func reveal(of index: Int, stroke: Stroke, at t: Double) -> Reveal? {
        let entry = entries[index]
        guard t > entry.start else { return nil }
        let g = stroke.clock
        let last = g.length.count - 1
        let end = Self.blend(g, last, evenness, averageSpeed)
        let progress = Float(min(1, (t - entry.start) / entry.duration))
        guard progress < 1, end > 0 else { return Reveal(node: last, fraction: 0) }

        let target = progress * end
        var low = 0
        var high = last
        while high - low > 1 {
            let mid = (low + high) / 2
            if Self.blend(g, mid, evenness, averageSpeed) <= target { low = mid } else { high = mid }
        }
        let a = Self.blend(g, low, evenness, averageSpeed)
        let b = Self.blend(g, high, evenness, averageSpeed)
        return Reveal(node: low, fraction: b > a ? min(1, (target - a) / (b - a)) : 0)
    }
}
