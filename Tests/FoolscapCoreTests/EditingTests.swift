import Foundation
import Testing
import simd

@testable import FoolscapCore

@Suite struct EditingTests {
    /// Five symbols in a row, like "a = b + c".
    func row(y: Float = 100) -> [Stroke] {
        (0..<5).map { line(SIMD2(Float($0) * 200 + 100, y), SIMD2(Float($0) * 200 + 160, y + 60)) }
    }
    func symbol(at slot: Int, y: Float = 100) -> Stroke {
        line(SIMD2(Float(slot) * 200 + 105, y + 5), SIMD2(Float(slot) * 200 + 155, y + 50))
    }

    @Test func rewritingAnErasedSymbolKeepsItsPlaceInTheOrder() {
        let strokes = row()
        var p = project([strokes])
        let clip = p.clips[0].id
        var gaps: [Gap] = []
        p.eraseStrokes([strokes[2].id], gaps: &gaps)
        #expect(gaps.count == 1)

        let first = symbol(at: 2), second = symbol(at: 2)
        #expect(p.insertStroke(first, into: clip, gaps: &gaps)?.filledGap == true)
        #expect(p.insertStroke(second, into: clip, gaps: &gaps)?.index == 3)
        #expect(p.clips[0].strokes.map(\.id) == [strokes[0].id, strokes[1].id, first.id, second.id, strokes[3].id, strokes[4].id])

        // Carrying on somewhere else goes to the end and closes the repair.
        let next = symbol(at: 6)
        #expect(p.insertStroke(next, into: clip, gaps: &gaps)?.filledGap == false)
        #expect(p.clips[0].strokes.last!.id == next.id)
        #expect(gaps.isEmpty)
    }

    @Test func fixedInkTakesNoTimeAndComesBackAsItWas() throws {
        let strokes = row()
        func timing(_ strokes: [Stroke], _ length: Double? = nil) -> ClipTiming { ClipTiming(strokes: strokes, pacing: Pacing(), fixedDuration: length) }
        let mixed = strokes.enumerated().map { $1.fixed($0 % 2 == 0) }
        let moving = strokes.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        #expect(timing(mixed).duration == timing(moving).duration)
        #expect(timing(mixed).entries.count == 5 && timing(mixed).entries[1] == timing(moving).entries[0] && timing(mixed).entries[3] == timing(moving).entries[1])
        #expect([0, 2, 4].allSatisfy { timing(mixed).entries[$0].duration == 0 })
        #expect(timing(mixed.map { $0.fixed(false) }).entries == timing(strokes).entries, "and back again")
        #expect(timing(strokes.map { $0.fixed(true) }).duration == 0 && timing(strokes.map { $0.fixed(true) }, 4).duration == 4)
        #expect(abs(timing(mixed, 4).duration - 4) < 1e-9)

        // It survives editing and saving.
        let pin = strokes[0].fixed(true)
        #expect(pin.id != strokes[0].id && pin.geometry.nodes == strokes[0].geometry.nodes && pin.fixed(true) === pin)
        #expect(pin.recolored(red).isFixed && pin.transformed(InkTransform(scale: 2)).isFixed && pin.duplicated().isFixed && pin.settled().isFixed)
        #expect(try JSONDecoder().decode(Stroke.self, from: JSONEncoder().encode(pin)).isFixed)
        #expect(try !JSONDecoder().decode(Stroke.self, from: JSONEncoder().encode(strokes[1])).isFixed)
    }

    @Test func aClipPlaysOverItsFixedInk() throws {
        let strokes = row(), earlier = line(SIMD2(0, 900), SIMD2(300, 900))
        let p = project([[earlier], [strokes[0], strokes[1].fixed(true), strokes[2]]])
        let clip = p.clips[1]
        let own = try #require(ClipPerformance(project: p, clipID: clip.id, includeEarlier: false))
        #expect(own.before.map(\.id) == [clip.strokes[1].id] && own.strokes.map(\.id) == [strokes[0].id, strokes[2].id])
        #expect(own.timing.entries.count == 2 && own.timing.duration == ClipTiming(strokes: clip.strokes, pacing: p.pacing).duration)
        let all = try #require(ClipPerformance(project: p, clipID: clip.id, includeEarlier: true))
        #expect(all.before.map(\.id) == [earlier.id, clip.strokes[1].id])
    }

    @Test func fixedInkLeavesNoGapsAndFillsNone() {
        let strokes = row().enumerated().map { $1.fixed($0 == 1) }
        var p = project([strokes])
        let clip = p.clips[0].id
        var gaps: [Gap] = []
        p.eraseStrokes([strokes[1].id], gaps: &gaps)
        #expect(gaps.isEmpty)
        p.eraseStrokes([strokes[2].id], gaps: &gaps)
        #expect(gaps.count == 1)
        let pin = symbol(at: 2).fixed(true)
        #expect(p.insertStroke(pin, into: clip, gaps: &gaps)?.filledGap == false && gaps.count == 1)
        let fix = symbol(at: 2)
        #expect(p.insertStroke(fix, into: clip, gaps: &gaps)?.filledGap == true)
        #expect(p.clips[0].strokes.map(\.id) == [strokes[0].id, fix.id, strokes[3].id, strokes[4].id, pin.id])

        // A gap next to fixed ink still knows its place when that goes too.
        var q = project([strokes])
        gaps = []
        q.eraseStrokes([strokes[2].id], gaps: &gaps)
        q.eraseStrokes([strokes[1].id], gaps: &gaps)
        let again = symbol(at: 2)
        q.insertStroke(again, into: q.clips[0].id, gaps: &gaps)
        #expect(q.clips[0].strokes.map(\.id) == [strokes[0].id, again.id, strokes[3].id, strokes[4].id])
    }

    @Test func splittingKeepsFixedInkInTheFirstClip() {
        let strokes = row().enumerated().map { $1.fixed($0 == 0 || $0 == 4) }
        var p = project([strokes])
        #expect(p.splitClip(p.clips[0].id, at: 2) != nil)
        #expect(p.clips[0].strokes.map(\.id) == [strokes[0].id, strokes[1].id, strokes[4].id])
        #expect(p.clips[1].strokes.map(\.id) == [strokes[2].id, strokes[3].id])
        var q = project([[strokes[1], strokes[0], strokes[4]]])
        #expect(q.splitClip(q.clips[0].id, at: 1) == nil, "nothing but fixed ink would be left to move")
    }

    @Test func anUnfilledGapWaitsWhileYouWriteElsewhere() {
        let strokes = row()
        var p = project([strokes])
        let clip = p.clips[0].id
        var gaps: [Gap] = []
        p.eraseStrokes([strokes[1].id], gaps: &gaps)
        p.insertStroke(symbol(at: 7), into: clip, gaps: &gaps)
        let fix = symbol(at: 1)
        p.insertStroke(fix, into: clip, gaps: &gaps)
        #expect(p.clips[0].strokes[1].id == fix.id)
    }

    @Test func erasingInStepsMergesNeighbouringGaps() {
        let strokes = row()
        var p = project([strokes])
        var gaps: [Gap] = []
        p.eraseStrokes([strokes[1].id], gaps: &gaps)
        p.eraseStrokes([strokes[2].id], gaps: &gaps)
        #expect(gaps.count == 1)
        #expect(gaps[0].previous == strokes[0].id)
        #expect(gaps[0].next == strokes[3].id)
        #expect(gaps[0].region.contains(strokes[1].bounds))
    }

    @Test func rewritingInAnEarlierClipRepairsThatClip() {
        let a = row(), b = row(y: 400)
        var p = project([a, b])
        var gaps: [Gap] = []
        p.eraseStrokes([a[4].id], gaps: &gaps)
        let fix = symbol(at: 4)
        let landed = p.insertStroke(fix, into: p.clips[1].id, gaps: &gaps)
        #expect(landed?.clipID == p.clips[0].id)
        #expect(p.clips[0].strokes.last!.id == fix.id)
        #expect(p.clips[1].strokes.count == 5)
    }

    @Test func gapsOnOtherBoardsAreIgnored() {
        let strokes = row()
        var p = project([strokes])
        let newClip = p.addBoard(after: p.clips[0].id)!
        var gaps: [Gap] = []
        p.eraseStrokes([strokes[2].id], gaps: &gaps)
        let landed = p.insertStroke(symbol(at: 2), into: newClip, gaps: &gaps)
        #expect(landed?.clipID == newClip)
    }

    @Test func gapsSurviveRecolouringTheirNeighbours() {
        let strokes = row()
        var p = project([strokes])
        var gaps: [Gap] = []
        p.eraseStrokes([strokes[2].id], gaps: &gaps)
        gaps.rename(p.replaceStrokes([strokes[1].id, strokes[3].id]) { $0.recolored(red) })
        let landed = p.insertStroke(symbol(at: 2), into: p.clips[0].id, gaps: &gaps)
        #expect(landed?.index == 2)
        #expect(landed?.filledGap == true)
    }

    @Test func writingAtThePlayheadInsertsThere() {
        let strokes = row()
        var p = project([strokes])
        var gaps: [Gap] = []
        let extra = symbol(at: 9)
        p.insertStroke(extra, into: p.clips[0].id, at: 2, gaps: &gaps)
        #expect(p.clips[0].strokes[2].id == extra.id)
    }

    @Test func splitAndMergeAreInverse() {
        let strokes = row()
        var p = project([strokes])
        let first = p.clips[0].id
        let second = p.splitClip(first, at: 2)!
        #expect(p.clip(first)!.strokes.count == 2)
        #expect(p.clip(second)!.strokes.count == 3)
        #expect(p.splitClip(first, at: 0) == nil)
        #expect(p.mergeWithPrevious(second) == first)
        #expect(p.clip(first)!.strokes.map(\.id) == strokes.map(\.id))
    }

    @Test func reorderingMovesTheSelectionAsABlock() {
        let s = row()
        let picked: Set = [s[2].id, s[3].id]
        func order(_ move: Project.OrderMove) -> [Int] {
            var p = project([s])
            p.reorderStrokes(picked, move)
            return p.clips[0].strokes.map { stroke in s.firstIndex { $0.id == stroke.id }! }
        }
        #expect(order(.first) == [2, 3, 0, 1, 4])
        #expect(order(.earlier) == [0, 2, 3, 1, 4])
        #expect(order(.later) == [0, 1, 4, 2, 3])
        #expect(order(.last) == [0, 1, 4, 2, 3])
    }

    @Test func removingTheLastClipLeavesAFreshOne() {
        var p = project([row()])
        let next = p.removeClip(p.clips[0].id)
        #expect(p.clips.count == 1)
        #expect(p.clips[0].id == next)
        #expect(p.clips[0].strokes.isEmpty)
    }

    @Test func inkIsToldApartFromEverythingElse() {
        let before = project([row(), row(y: 300)])
        func differs(_ change: (inout Project) -> Void) -> Bool {
            var after = before
            change(&after)
            return after != before && after.differsOnlyInInk(from: before)
        }
        #expect(before.differsOnlyInInk(from: before))
        #expect(differs { $0.boards[0].clips[1].strokes.removeLast() })
        #expect(differs { $0.boards[0].clips[0].strokes += row(y: 600) })
        #expect(!differs { $0.boards[0].clips[0].name = "Other" })
        #expect(!differs { $0.boards[0].clips[0].fixedDuration = 2 })
        #expect(!differs { _ = $0.addClip(after: $0.clips[0].id) })
        #expect(!differs { $0.pageCount = 3 })
        #expect(!differs { $0.guides = .graph; $0.boards[0].clips[0].strokes.removeLast() })
    }

    @Test func projectSurvivesSavingAndLoading() throws {
        var p = project([row(), row(y: 300)])
        p.boards[0].clips[1].fixedDuration = 3.5
        p.export.frameRate = .f23976
        let copy = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        #expect(copy == p)
    }
}
