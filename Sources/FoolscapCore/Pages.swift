import CoreGraphics
import Foundation
import simd

/// Pages of a sketch. They are bands of one tall sheet, so ink never has to know what page it is on.
/// Rearranging pages moves the ink and pictures in them.
extension Project {
    var pageHeight: CGFloat? { kind == .sketch ? paper.pageSize.map { CGFloat($0.y) } : nil }

    /// The page a stroke belongs to: the one that holds its middle.
    public func page(of stroke: Stroke) -> Int { page(at: stroke.bounds.midY) }
    public func page(of picture: PlacedPicture) -> Int { page(at: picture.frame.midY) }

    private func page(at y: CGFloat) -> Int { pageHeight.map { max(0, Int((y / $0).rounded(.down))) } ?? 0 }

    /// How many pages there are: every page you added, and at least enough for everything on them.
    public var pages: Int {
        guard let height = pageHeight else { return 1 }
        let content = contentBounds
        return Self.pages(count: pageCount, contentBottom: content.isNull ? 0 : content.maxY, height: height)
    }

    /// Ink that only grazes the next page doesn't make it a page.
    public static func pages(count: Int, contentBottom: CGFloat, height: CGFloat) -> Int {
        max(1, count, Int(((contentBottom - 0.5) / height).rounded(.down)) + 1)
    }

    /// Adds blank pages. Later pages move down.
    public mutating func insertPage(at index: Int, count added: Int = 1) {
        let count = pages
        guard pageHeight != nil, (0...count).contains(index), added > 0 else { return }
        shiftPages { $0 >= index ? added : 0 }
        pageCount = count + added
    }

    /// Removes a page with everything on it. Later pages move up. There is always at least one page left.
    public mutating func removePage(_ index: Int) {
        let count = pages
        guard pageHeight != nil, (0..<count).contains(index) else { return }
        let gone = Set(clips.flatMap(\.strokes).filter { page(of: $0) == index }.map(\.id))
        for b in boards.indices {
            for c in boards[b].clips.indices { boards[b].clips[c].strokes.removeAll { gone.contains($0.id) } }
        }
        let left = pictures.filter { page(of: $0) != index }
        pictures = left
        shiftPages { $0 > index ? -1 : 0 }
        pageCount = max(1, count - 1)
    }

    /// Copies a page and everything on it to right behind it.
    public mutating func duplicatePage(_ index: Int) {
        guard let height = pageHeight, (0..<pages).contains(index) else { return }
        let down = InkTransform(offset: SIMD2(0, Float(height)))
        let copies = clips.map { clip in clip.strokes.filter { page(of: $0) == index }.map { $0.transformed(down) } }
        let copiedPictures = pictures.filter { page(of: $0) == index }.map { picture in
            var copy = picture.copy()
            copy.frame.origin.y += height
            return copy
        }
        insertPage(at: index + 1)
        pictures += copiedPictures
        for (clip, copied) in zip(clips, copies) { updateClip(clip.id) { $0.strokes += copied } }
    }

    /// Takes a page out and puts it back so that it becomes page `target`.
    public mutating func movePage(_ index: Int, to target: Int) {
        let count = pages
        guard pageHeight != nil, index != target, (0..<count).contains(index), (0..<count).contains(target) else { return }
        shiftPages { page in
            if page == index { return target - index }
            if index < target { return page > index && page <= target ? -1 : 0 }
            return page >= target && page < index ? 1 : 0
        }
        pageCount = count
    }

    private mutating func shiftPages(_ shift: (Int) -> Int) {
        guard let height = pageHeight else { return }
        let moved = pictures.map { picture in
            var moved = picture
            moved.frame.origin.y += height * CGFloat(shift(page(of: picture)))
            return moved
        }
        if moved != pictures { pictures = moved }
        for b in boards.indices {
            for c in boards[b].clips.indices {
                boards[b].clips[c].strokes = boards[b].clips[c].strokes.map { stroke in
                    let pages = shift(page(of: stroke))
                    return pages == 0 ? stroke : stroke.transformed(InkTransform(offset: SIMD2(0, Float(height) * Float(pages))))
                }
            }
        }
    }
}
