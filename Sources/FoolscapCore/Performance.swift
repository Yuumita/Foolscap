import Foundation
import Metal

/// Everything needed to draw one clip at any moment, frozen so it can be handed to a background thread.
public struct ClipPerformance {
    /// Ink that is there from the first frame: earlier clips if wanted, and the clip's own fixed ink.
    public let before: [Stroke]
    /// Ink that draws itself.
    public let strokes: [Stroke]
    public let timing: ClipTiming

    public var isEmpty: Bool { before.isEmpty && strokes.isEmpty }

    public init(before: [Stroke], strokes: [Stroke], timing: ClipTiming) {
        self.before = before
        self.strokes = strokes
        self.timing = timing
    }

    public init?(project: Project, clipID: UUID, includeEarlier: Bool? = nil) {
        guard let clip = project.clip(clipID) else { return nil }
        let earlier = includeEarlier ?? project.export.includeEarlier ? project.strokesBefore(clipID) : []
        let fixed = clip.strokes.filter(\.isFixed), moving = fixed.isEmpty ? clip.strokes : clip.strokes.filter { !$0.isFixed }
        // Timed with only fixed ink left, so that a length set by hand still counts.
        self.init(before: earlier + fixed, strokes: moving,
                  timing: ClipTiming(strokes: moving.isEmpty ? fixed : moving, pacing: project.pacing, fixedDuration: clip.fixedDuration))
    }
}

/// Plays a clip efficiently: finished strokes are baked into a base picture once, and each frame
/// only redraws the single stroke that is still being written.
public final class PerformancePlayer {
    private let renderer: InkRenderer
    private let base: InkRenderer.Target
    private var baked = -1

    public init(renderer: InkRenderer, width: Int, height: Int) throws {
        self.renderer = renderer
        base = try renderer.makeTarget(width: width, height: height)
    }

    /// Forget the baked strokes, e.g. because the clip or the viewport changed.
    public func reset() { baked = -1 }

    public func draw(
        _ performance: ClipPerformance, at time: Double, viewport: Viewport, into frame: InkRenderer.Target,
        commands: MTLCommandBuffer
    ) throws {
        let done = min(performance.timing.completed(at: time), performance.strokes.count)
        if baked < 0 || done < baked {
            let items = (performance.before + performance.strokes[..<done]).map { InkItem($0) }
            try renderer.draw(items, into: base, viewport: viewport, clear: true, commands: commands)
        } else if done > baked {
            let items = performance.strokes[baked..<done].map { InkItem($0) }
            try renderer.draw(items, into: base, viewport: viewport, clear: false, commands: commands)
        }
        baked = done

        renderer.copy(base, to: frame, commands: commands)
        if done < performance.strokes.count,
            let reveal = performance.timing.reveal(of: done, stroke: performance.strokes[done], at: time)
        {
            try renderer.draw([InkItem(performance.strokes[done], reveal: reveal)],
                              into: frame, viewport: viewport, clear: false, commands: commands)
        }
    }
}
