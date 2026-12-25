import CoreGraphics
import Foundation

/// The hole left behind by erased strokes.
///
/// Without this, fixing a typo would be painful: the corrected symbol is written last, so it would
/// also animate last. A gap remembers where the erased ink was, both on the canvas and in the
/// drawing order, and new ink written on that spot takes over the old place in the order. Fixed ink has
/// no place in the order worth keeping, so it neither leaves gaps nor fills them.
public struct Gap: Identifiable, Equatable {
    public let id = UUID()
    public var clipID: UUID
    /// Strokes on either side in the drawing order. nil means start or end of the clip.
    public var previous: UUID?
    public var next: UUID?
    public var region: CGRect
    public var isFilled = false

    public static func == (a: Gap, b: Gap) -> Bool {
        a.id == b.id && a.clipID == b.clipID && a.previous == b.previous && a.next == b.next
            && a.region == b.region && a.isFilled == b.isFilled
    }

    /// Slack around the erased ink. Wider sideways, because replacements often run a little longer.
    public var catchment: CGRect {
        let dx = max(18, min(70, region.height * 0.5))
        let dy = max(18, min(50, region.height * 0.3))
        return region.insetBy(dx: -dx, dy: -dy)
    }

    func index(in strokes: [Stroke]) -> Int? {
        if let previous, let i = strokes.firstIndex(where: { $0.id == previous }) { return i + 1 }
        if let next, let i = strokes.firstIndex(where: { $0.id == next }) { return i }
        return previous == nil && next == nil ? strokes.count : nil
    }
}

extension Project {
    /// Deletes strokes and records a gap for every hole that a rewrite could fill.
    public mutating func eraseStrokes(_ ids: Set<UUID>, gaps: inout [Gap]) {
        for b in boards.indices {
            for c in boards[b].clips.indices {
                let clip = boards[b].clips[c]
                guard clip.strokes.contains(where: { ids.contains($0.id) }) else { continue }

                var i = 0
                while i < clip.strokes.count {
                    guard ids.contains(clip.strokes[i].id) else {
                        i += 1
                        continue
                    }
                    var region = CGRect.null
                    let start = i
                    while i < clip.strokes.count, ids.contains(clip.strokes[i].id) {
                        if !clip.strokes[i].isFixed { region = region.union(clip.strokes[i].bounds) }
                        i += 1
                    }
                    let previous = start > 0 ? clip.strokes[start - 1].id : nil, next = i < clip.strokes.count ? clip.strokes[i].id : nil
                    let run = Set(clip.strokes[start..<i].map(\.id))
                    if region.isNull {
                        // Only fixed ink. Gaps next to it hold on to what comes after or before.
                        for g in gaps.indices where gaps[g].clipID == clip.id {
                            if gaps[g].previous.map(run.contains) == true { gaps[g].previous = previous }
                            if gaps[g].next.map(run.contains) == true { gaps[g].next = next }
                        }
                        continue
                    }
                    var gap = Gap(clipID: clip.id, previous: previous, next: next, region: region)

                    // Earlier gaps that touched this run now describe the same hole.
                    gaps.removeAll { old in
                        guard old.clipID == clip.id else { return false }
                        let touches = old.previous.map(run.contains) == true || old.next.map(run.contains) == true
                            || (old.previous == gap.previous && old.next == gap.next)
                        if touches { gap.region = gap.region.union(old.region) }
                        return touches
                    }
                    gaps.append(gap)
                }
                boards[b].clips[c].strokes.removeAll { ids.contains($0.id) }
            }
        }
    }

    /// Adds a freshly written stroke. It fills a nearby gap if there is one, otherwise it goes to
    /// `index` in the active clip (nil = the end). Returns the clip it landed in and its position.
    @discardableResult
    public mutating func insertStroke(
        _ stroke: Stroke, into activeClip: UUID, at index: Int? = nil, gaps: inout [Gap]
    ) -> (clipID: UUID, index: Int, filledGap: Bool)? {
        guard let path = path(of: activeClip) else { return nil }
        let boardClips = Set(boards[path.board].clips.map(\.id))
        let center = CGPoint(x: stroke.bounds.midX, y: stroke.bounds.midY)

        if index == nil, !stroke.isFixed {
            let candidates = gaps.indices.filter {
                boardClips.contains(gaps[$0].clipID) && gaps[$0].catchment.contains(center)
            }
            let nearest = candidates.min { a, b in
                func d(_ r: CGRect) -> CGFloat { hypot(r.midX - center.x, r.midY - center.y) }
                return d(gaps[a].region) < d(gaps[b].region)
            }
            if let g = nearest, let target = self.path(of: gaps[g].clipID),
                let slot = gaps[g].index(in: boards[target.board].clips[target.clip].strokes)
            {
                boards[target.board].clips[target.clip].strokes.insert(stroke, at: slot)
                gaps[g].previous = stroke.id
                gaps[g].isFilled = true
                gaps[g].region = gaps[g].region.union(stroke.bounds)
                return (gaps[g].clipID, slot, true)
            }
            // Writing somewhere else means the finished repairs are done with.
            gaps.removeAll { $0.isFilled }
        }

        let count = boards[path.board].clips[path.clip].strokes.count
        let slot = min(index ?? count, count)
        boards[path.board].clips[path.clip].strokes.insert(stroke, at: slot)
        return (activeClip, slot, false)
    }
}

extension Array where Element == Gap {
    /// Follows strokes through edits that give them new ids.
    public mutating func rename(_ ids: [UUID: UUID]) {
        for i in indices {
            if let p = self[i].previous, let new = ids[p] { self[i].previous = new }
            if let n = self[i].next, let new = ids[n] { self[i].next = new }
        }
    }
}
