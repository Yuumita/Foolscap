import CoreGraphics
import Foundation

/// Where pictures and PDF pages go when they are added.
extension Project {
    private static let gap: CGFloat = 24

    /// PDF pages to write on become part of the paper. A single small one, such as a plot, is a picture.
    public static func areSheets(_ pictures: [PlacedPicture], paperWidth: CGFloat = CGFloat(Paper.a4.standardSize!.x)) -> Bool {
        guard let first = pictures.first, first.file.kind == .pdf, first.isOpaque else { return false }
        return pictures.count > 1 || first.frame.width > paperWidth * 0.6 && first.frame.height > paperWidth * 0.7
    }

    /// Adds PDF pages, locked. In a sketch with pages, each gets a page of its own. Otherwise they lie
    /// below one another, on a page of fixed width exactly as wide as that.
    /// - Parameters:
    ///   - page: the page you are on.
    ///   - spot: where they were dropped, or nil.
    ///   - visible: the part of the canvas on screen.
    /// - Returns: their place.
    @discardableResult
    public mutating func add(sheets: [PlacedPicture], page: Int, spot: CGPoint?, visible: CGRect) -> CGRect {
        guard !sheets.isEmpty else { return .null }
        var added: [PlacedPicture] = []
        if let size = pageSize {
            let w = CGFloat(size.x), h = CGFloat(size.y), page = max(0, min(pages, page))
            // Starts on this page if nothing is on it yet.
            let isBlank = page < pages && !clips.flatMap(\.strokes).contains { self.page(of: $0) == page } && !pictures.contains { self.page(of: $0) == page }
            let first = isBlank || page == pages ? page : page + 1
            insertPage(at: isBlank ? first + 1 : first, count: sheets.count - (isBlank ? 1 : 0))
            for (i, sheet) in sheets.enumerated() {
                let scale = min(w / sheet.frame.width, h / sheet.frame.height)
                let fitted = CGSize(width: sheet.frame.width * scale, height: sheet.frame.height * scale)
                added.append(sheet.placed(CGRect(x: (w - fitted.width) / 2, y: CGFloat(first + i) * h + (h - fitted.height) / 2, width: fitted.width, height: fitted.height)))
            }
        } else {
            let widest = sheets.reduce(0) { max($0, $1.frame.width) }
            // All by the same amount, so that a small page stays smaller than a large one.
            let scale = sheetWidth.map { CGFloat($0) / widest } ?? 1
            let height = sheets.reduce(-Self.gap) { $0 + $1.frame.height * scale + Self.gap }
            let content = contentBounds
            var corner = CGPoint(x: sheetWidth == nil ? visible.minX + 60 : 0, y: sheetWidth == nil ? visible.minY + 60 : 0)
            if !content.isNull { corner = CGPoint(x: sheetWidth == nil ? content.minX : 0, y: content.maxY + 2 * Self.gap) }
            if let spot {
                let there = CGRect(x: sheetWidth == nil ? spot.x - widest / 2 : 0, y: max(sheetWidth == nil ? -.infinity : 0, spot.y - 40), width: widest * scale, height: height)
                // Not underneath something that was written already.
                let isFree = !clips.flatMap(\.strokes).contains { $0.bounds.intersects(there) } && !pictures.contains { $0.frame.intersects(there) }
                if isFree { corner = there.origin }
            }
            for sheet in sheets {
                let size = CGSize(width: sheet.frame.width * scale, height: sheet.frame.height * scale)
                added.append(sheet.placed(CGRect(x: corner.x + (widest * scale - size.width) / 2, y: corner.y, width: size.width, height: size.height)))
                corner.y += size.height + Self.gap
            }
        }
        for i in added.indices { added[i].isLocked = true }
        pictures += added.map { $0.sharingFile(with: pictures) }
        return added.reduce(CGRect.null) { $0.union($1.frame) }
    }

    /// Adds pictures in their natural size, or as large as there is room for on screen, below one another.
    /// - Returns: their ids.
    @discardableResult
    public mutating func add(loose: [PlacedPicture], spot: CGPoint?, visible: CGRect) -> [UUID] {
        var room = visible
        if let sheetWidth {
            let paper = room.intersection(CGRect(x: 0, y: -.greatestFiniteMagnitude / 4, width: CGFloat(sheetWidth), height: .greatestFiniteMagnitude / 2))
            // The paper may have been scrolled out of sight.
            room = paper.isNull || paper.width < 100 ? CGRect(x: 0, y: visible.minY, width: CGFloat(sheetWidth), height: visible.height) : paper
        }
        guard !loose.isEmpty, room.width > 1, room.height > 1 else { return [] }
        let center = spot ?? CGPoint(x: room.midX, y: room.midY)
        var added: [PlacedPicture] = []
        var y: CGFloat?
        for picture in loose {
            let size = picture.frame.size
            let scale = min(1, room.width * 0.6 / size.width, room.height * 0.7 / size.height)
            var frame = CGRect(x: center.x - size.width * scale / 2, y: 0, width: size.width * scale, height: size.height * scale)
            frame.origin.y = y ?? center.y - frame.height / 2
            if let sheetWidth { frame.origin.x = max(0, min(CGFloat(sheetWidth) - frame.width, frame.minX)) }
            if sheetWidth != nil { frame.origin.y = max(0, frame.minY) }
            y = frame.maxY + Self.gap
            added.append(picture.placed(frame))
        }
        pictures += added.map { $0.sharingFile(with: pictures) }
        return added.map(\.id)
    }

    /// Gives the sketch pages of exactly the same shape as those of a PDF, so that nothing is left over at the
    /// sides. If they differ among themselves, the most common ones decide.
    public mutating func usePages(of sheets: [PlacedPicture]) {
        var counts: [(size: CGSize, count: Int)] = []
        for size in sheets.map(\.frame.size) where size.width > 0 && size.height > 0 {
            if let i = counts.firstIndex(where: { abs($0.size.width - size.width) < 2 && abs($0.size.height - size.height) < 2 }) { counts[i].count += 1 }
            else { counts.append((size, 1)) }
        }
        // The earliest of those that are equally common.
        guard let most = counts.map(\.count).max(), let size = counts.first(where: { $0.count == most })?.size else { return }
        let page = SIMD2(Float(size.width), Float(size.height)), shape = page.x / page.y
        if let standard = Paper.allCases.first(where: { paper in
            // Within a couple of units at the far edge. PDFs round their sizes to whole points.
            paper.standardSize.map { abs($0.x / $0.y / shape - 1) < 0.0015 } ?? false
        }) {
            paper = standard
            return
        }
        // Slides can be as small as a playing card. The pen would be far too thick on them, and far too thin
        // on a poster.
        var scale = max(1, 1000 / min(page.x, page.y))
        if page.x * scale > 3000 { scale = 3000 / page.x }
        usePages(of: page * scale)
    }
}

extension PlacedPicture {
    func placed(_ frame: CGRect) -> PlacedPicture {
        var placed = self
        placed.frame = frame
        return placed
    }

    public func transformed(_ transform: InkTransform) -> PlacedPicture { placed(transform.apply(frame)) }
}
