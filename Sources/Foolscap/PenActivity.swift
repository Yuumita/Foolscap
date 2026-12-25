import QuartzCore
import FoolscapCore

/// What the pen is up to, in whichever window it is. Pictures of pages, the map and the library can
/// wait until it rests, so that nothing gets between the pen and its ink. Main thread only.
enum PenActivity {
    static var isDown = false { didSet { lastChange = CACurrentMediaTime() } }
    private static var lastChange: CFTimeInterval = 0

    /// Still true between one stroke and the next.
    static var isWriting: Bool { isDown || CACurrentMediaTime() - lastChange < 0.5 }

    /// Runs `work` after `delay`, or as soon after that as the pen rests.
    static func whenResting(after delay: Double, _ work: DispatchWorkItem) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard !work.isCancelled else { return }
            if isWriting { whenResting(after: 0.25, work) } else { work.perform() }
        }
    }
}
