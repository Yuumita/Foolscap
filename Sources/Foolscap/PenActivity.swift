import QuartzCore
import FoolscapCore

/// What the pen is up to, in whichever window it is. Pictures of pages, the map and the library can
/// wait until it rests, so that nothing gets between the pen and its ink. Main thread only.
enum PenActivity {
    static var isDown = false { didSet { lastChange = CACurrentMediaTime() } }
    private static var lastChange: CFTimeInterval = 0

    /// Still true between one stroke and the next.
    static var isWriting: Bool { !hasRested(0.5) }
    static func hasRested(_ seconds: Double) -> Bool { !isDown && CACurrentMediaTime() - lastChange >= seconds }

    #if DEBUG
    /// Told about work that happens beside the writing, to see in timings what gets in its way.
    static var onWork: ((String) -> Void)?
    #endif

    /// Runs `work` after `delay`, or as soon after that as the pen has rested for a moment.
    static func whenResting(after delay: Double, for rest: Double = 0.5, _ work: DispatchWorkItem) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard !work.isCancelled else { return }
            if hasRested(rest) { work.perform() } else { whenResting(after: 0.25, for: rest, work) }
        }
    }
}
