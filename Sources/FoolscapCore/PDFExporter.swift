import CoreGraphics
import Foundation
import simd

public struct PDFSettings: Codable, Equatable {
    /// How an endless sketch, or an endless page, is cut up. Sketches that have pages, and boards, keep their own.
    public enum Pages: String, Codable, CaseIterable, Identifiable {
        case single, a4, letter
        public var id: String { rawValue }
    }

    public enum Background: String, Codable, CaseIterable, Identifiable {
        /// The backdrop and ink colours you see while writing.
        case screen
        /// White paper. White ink turns black and pale colours get deeper.
        case white
        public var id: String { rawValue }
    }

    public var pages: Pages
    public var background: Background
    public var includesGuides: Bool

    public init(pages: Pages = .single, background: Background = .screen, includesGuides: Bool = false) {
        self.pages = pages
        self.background = background
        self.includesGuides = includesGuides
    }
}

/// Writes sketches and boards as PDF. Ink stays vector, so it is sharp at any size.
public enum PDFExporter {
    public struct Page {
        /// The part of the canvas shown on the page. Fills the page's width.
        public var area: CGRect
        /// Only ink between these heights belongs to the page. The rest is on its neighbours.
        public var span: ClosedRange<CGFloat>
        /// Page size in points.
        public var size: CGSize
        public var strokes: [Stroke]
        public var pictures: [PlacedPicture] = []
    }

    /// Canvas units are 150 to the inch, PDF points 72.
    static let pointsPerUnit: CGFloat = 72.0 / 150
    /// Some readers refuse pages beyond 200 inches.
    static let longestSide: CGFloat = 14_400
    static let margin: CGFloat = 60

    public static func pages(of project: Project) -> [Page] {
        if project.kind == .clips {
            let frame = CGRect(x: 0, y: 0, width: CGFloat(project.aspect.size.x), height: CGFloat(project.aspect.size.y))
            return project.boards.compactMap { board in
                let strokes = board.clips.flatMap(\.strokes)
                guard !strokes.isEmpty else { return nil }
                return Page(area: frame, span: frame.minY...frame.maxY,
                            size: CGSize(width: frame.width / 2, height: frame.height / 2), strokes: strokes)
            }
        }

        let strokes = project.clips.flatMap(\.strokes), pictures = project.pictures
        let content = project.contentBounds
        guard !content.isNull else { return [] }

        if let size = project.pageSize {
            let w = CGFloat(size.x), h = CGFloat(size.y)
            return (0..<project.pages).map { i in
                let area = CGRect(x: 0, y: CGFloat(i) * h, width: w, height: h)
                return Page(area: area, span: area.minY...area.maxY, size: CGSize(width: w * pointsPerUnit, height: h * pointsPerUnit),
                            strokes: strokes.filter { $0.bounds.intersects(area) }, pictures: pictures.filter { $0.frame.intersects(area) })
            }
        }

        var sheet = content.insetBy(dx: -margin, dy: -margin)
        if let width = project.sheetWidth {
            // A page of fixed width comes out exactly that wide, from its top edge down.
            sheet = CGRect(x: 0, y: 0, width: CGFloat(width), height: max(content.maxY + margin, margin * 2))
        }
        let paper: SIMD2<Float>? = switch project.pdf.pages {
        case .single: nil
        case .a4: Paper.a4.standardSize
        case .letter: Paper.letter.standardSize
        }
        guard let paper else {
            let scale = min(pointsPerUnit, longestSide / max(sheet.width, sheet.height))
            return [Page(area: sheet, span: sheet.minY...sheet.maxY, size: CGSize(width: sheet.width * scale, height: sheet.height * scale),
                         strokes: strokes, pictures: pictures)]
        }

        // Wide sketches are scaled down to fit the page, narrow ones keep their size and are centred.
        let width = max(sheet.width, CGFloat(paper.x))
        let height = width * CGFloat(paper.y / paper.x)
        let left = sheet.midX - width / 2
        let pageSize = CGSize(width: CGFloat(paper.x) * pointsPerUnit, height: CGFloat(paper.y) * pointsPerUnit)
        let breaks = pageBreaks(for: strokes.map(\.bounds) + pictures.map(\.frame), top: content.minY, bottom: content.maxY, room: height - 2 * margin)
        var top = content.minY
        return breaks.map { bottom in
            defer { top = bottom }
            let from = top == content.minY ? top - margin : top
            let area = CGRect(x: left, y: top - margin, width: width, height: height)
            return Page(area: area, span: from...bottom, size: pageSize,
                        strokes: strokes.filter { $0.bounds.maxY > top && $0.bounds.minY < bottom },
                        pictures: pictures.filter { $0.frame.maxY > top && $0.frame.minY < bottom })
        }
    }

    /// Where each page ends. Prefers the lowest empty strip on the page, so lines of writing and pictures stay whole.
    static func pageBreaks(for boxes: [CGRect], top: CGFloat, bottom: CGFloat, room: CGFloat) -> [CGFloat] {
        let spans = boxes.map { ($0.minY, $0.maxY) }.sorted { $0.0 < $1.0 }
        // Merge into solid bands of content. The strips between them are safe places to cut.
        var bands: [(top: CGFloat, bottom: CGFloat)] = []
        for span in spans {
            if let last = bands.last, span.0 <= last.bottom {
                bands[bands.count - 1].bottom = max(last.bottom, span.1)
            } else {
                bands.append((span.0, span.1))
            }
        }
        var result: [CGFloat] = []
        var start = top
        while bottom - start > room {
            let limit = start + room
            // Don't leave a page mostly empty just to avoid a cut.
            let earliest = start + room * 0.4
            var end = limit
            for (above, below) in zip(bands, bands.dropFirst()) {
                guard above.bottom <= limit else { break }
                if above.bottom > start, below.top > earliest {
                    end = min(limit, (above.bottom + below.top) / 2)
                }
            }
            result.append(end)
            // An empty stretch between two notes doesn't need blank pages.
            let next = bands.first { $0.bottom > end }?.top ?? end
            start = max(end, next)
            if start > end { result[result.count - 1] = start }
        }
        result.append(bottom + 1)
        return result
    }

    @discardableResult
    public static func write(_ project: Project, to url: URL) throws -> Int {
        let data = try data(for: pages(of: project), project: project)
        try data.pdf.write(to: url, options: .atomic)
        return data.pages
    }

    /// A PDF of just these strokes and pictures on a transparent page, for pasting into other apps.
    public static func snippet(of strokes: [Stroke], pictures: [PlacedPicture] = []) -> Data? {
        let content = pictures.reduce(strokes.reduce(CGRect.null) { $0.union($1.bounds) }) { $0.union($1.frame) }
        guard !content.isNull else { return nil }
        let area = strokes.isEmpty ? content : content.insetBy(dx: -4, dy: -4)
        let page = Page(area: area, span: area.minY...area.maxY,
                        size: CGSize(width: area.width * pointsPerUnit, height: area.height * pointsPerUnit), strokes: strokes, pictures: pictures)
        return try? data(for: [page], project: nil).pdf
    }

    private static func data(for pages: [Page], project: Project?) throws -> (pdf: Data, pages: Int) {
        guard !pages.isEmpty else { throw ExportError.empty }
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            throw ExportError.writer("The PDF couldn't be created.")
        }
        for page in pages {
            var box = CGRect(origin: .zero, size: page.size)
            context.beginPage(mediaBox: &box)
            draw(page, project: project, in: context)
            context.endPage()
        }
        context.closePDF()
        return (data as Data, pages.count)
    }

    // MARK: Drawing

    static func draw(_ page: Page, project: Project?, in context: CGContext) {
        let onWhite = project?.pdf.background == .white
        let paper = onWhite ? InkColor(hex: 0xFFFFFF) : project?.backdropColor
        context.saveGState()
        defer { context.restoreGState() }
        if let paper {
            context.setFillColor(paper.cgColor)
            context.fill(CGRect(origin: .zero, size: page.size))
        }
        // Canvas coordinates run downwards.
        let scale = page.size.width / page.area.width
        context.translateBy(x: 0, y: page.size.height)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -page.area.minX, y: -page.area.minY)
        if let project, let paper, project.pdf.includesGuides {
            drawGuides(project, over: page.area, paper: paper, unit: 1 / scale, in: context)
        }

        context.clip(to: CGRect(x: page.area.minX, y: page.span.lowerBound, width: page.area.width,
                                height: page.span.upperBound - page.span.lowerBound))
        for picture in page.pictures { draw(picture, in: context) }
        // The same layering as on screen: highlighter lies underneath the ink.
        for stroke in page.strokes where stroke.kind == .highlighter { draw(stroke, onWhite: onWhite, in: context) }
        for stroke in page.strokes where stroke.kind == .pen { draw(stroke, onWhite: onWhite, in: context) }
    }

    /// PDF pages stay what they are, text included. Images get up to 300 dots per inch.
    private static func draw(_ picture: PlacedPicture, in context: CGContext) {
        guard picture.file.kind == .image else { return picture.draw(side: 0, into: context) }
        guard let image = picture.file.imageForPDF(side: max(64, Int(max(picture.frame.width, picture.frame.height) * 2))) else { return }
        context.saveGState()
        context.translateBy(x: picture.frame.minX, y: picture.frame.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: picture.frame.size))
        context.restoreGState()
    }

    private static func draw(_ stroke: Stroke, onWhite: Bool, in context: CGContext) {
        let color = onWhite && stroke.kind == .pen ? stroke.color.forWhitePaper : stroke.color
        context.saveGState()
        defer { context.restoreGState() }
        if stroke.opacity < 1 {
            // As one layer, so a translucent stroke stays even where it overlaps itself.
            context.setAlpha(CGFloat(stroke.opacity))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        context.setStrokeColor(color.cgColor)
        context.setFillColor(color.cgColor)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        // PDF lines have one width, so the stroke is split wherever its width has visibly changed.
        let nodes = stroke.geometry.nodes
        func point(_ i: Int) -> CGPoint { CGPoint(x: CGFloat(nodes[i].x), y: CGFloat(nodes[i].y)) }
        var start = 0
        while start < nodes.count - 1 {
            guard nodes[start].w > 0.5 else {
                start += 1
                continue
            }
            var end = start + 1
            let tolerance = max(0.05, nodes[start].z * 0.04)
            while end < nodes.count - 1, nodes[end].w > 0.5, abs(nodes[end + 1].z - nodes[start].z) < tolerance { end += 1 }
            let radius = CGFloat(nodes[start].z + nodes[end].z) / 2
            let path = simplified(nodes[start...end])
            if path.count == 1 {
                let p = point(start)
                context.fillEllipse(in: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2))
            } else {
                context.setLineWidth(radius * 2)
                context.addLines(between: path)
                context.strokePath()
            }
            start = end
        }
        if stroke.opacity < 1 { context.endTransparencyLayer() }
    }

    /// Drops nodes that don't bend the line noticeably. Keeps files a fraction of the size.
    private static func simplified(_ nodes: ArraySlice<SIMD4<Float>>) -> [CGPoint] {
        let points = nodes.map { SIMD2($0.x, $0.y) }
        guard simd_distance(points[0], points[points.count - 1]) > 0.01 || points.contains(where: { simd_distance($0, points[0]) > 0.01 })
        else { return [CGPoint(x: CGFloat(points[0].x), y: CGFloat(points[0].y))] }
        var keep = [points[0]]
        var anchor = 0
        var i = 1
        while i < points.count {
            if i == points.count - 1 {
                keep.append(points[i])
                break
            }
            let bends = (anchor + 1...i).contains {
                pointSegmentDistanceSquared(points[$0], points[anchor], points[i + 1]) > 0.06 * 0.06
            }
            if bends || i - anchor > 60 {
                keep.append(points[i])
                anchor = i
            }
            i += 1
        }
        return keep.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
    }

    private static func drawGuides(_ project: Project, over area: CGRect, paper: InkColor, unit: CGFloat, in context: CGContext) {
        let spacing = CGFloat(max(4, project.guideSpacing))
        guard project.guides != .none, area.width / spacing < 2000, area.height / spacing < 20_000 else { return }
        let dark = paper.brightness < 0.5
        let strength = CGFloat(min(1, 0.16 * project.guideStrength))
        let color = dark ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: strength) : CGColor(srgbRed: 0.12, green: 0.19, blue: 0.25, alpha: strength)
        // Same origin as on screen: the frame's centre, the top of the page, or the sheet's origin.
        var origin = CGPoint.zero
        if let frame = project.frame {
            origin = CGPoint(x: CGFloat(frame.x) / 2, y: CGFloat(frame.y) / 2)
        } else if let height = project.pageHeight {
            origin = CGPoint(x: 0, y: (area.minY / height).rounded() * height)
        }
        func steps(_ from: CGFloat, _ to: CGFloat, _ origin: CGFloat, _ step: CGFloat) -> [CGFloat] {
            let first = ((from - origin) / step).rounded(.up), last = ((to - origin) / step).rounded(.down)
            return first > last ? [] : stride(from: first, through: last, by: 1).map { origin + $0 * step }
        }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: area)
        context.setStrokeColor(color)
        context.setFillColor(color)
        context.setLineWidth(0.5 * unit)

        func rules(horizontal: Bool, vertical: Bool, _ step: CGFloat) {
            if horizontal {
                for y in steps(area.minY, area.maxY, origin.y, step) {
                    context.move(to: CGPoint(x: area.minX, y: y))
                    context.addLine(to: CGPoint(x: area.maxX, y: y))
                }
            }
            if vertical {
                for x in steps(area.minX, area.maxX, origin.x, step) {
                    context.move(to: CGPoint(x: x, y: area.minY))
                    context.addLine(to: CGPoint(x: x, y: area.maxY))
                }
            }
            context.strokePath()
        }

        switch project.guides {
        case .none: break
        case .dots:
            let r = 0.8 * unit
            context.setFillColor(color.copy(alpha: min(1, strength * 2.2)) ?? color)
            for y in steps(area.minY, area.maxY, origin.y, spacing) {
                for x in steps(area.minX, area.maxX, origin.x, spacing) {
                    context.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
                }
                context.fillPath()
            }
        case .lines: rules(horizontal: true, vertical: false, spacing)
        case .grid: rules(horizontal: true, vertical: true, spacing)
        case .graph:
            context.setLineWidth(0.25 * unit)
            rules(horizontal: true, vertical: true, spacing / 5)
            context.setLineWidth(0.6 * unit)
            rules(horizontal: true, vertical: true, spacing)
        case .isometric:
            rules(horizontal: false, vertical: true, spacing * 0.8660254)
            // Lines at 30 degrees either way: they cross any vertical one spacing apart.
            let slope: CGFloat = 0.5773503
            for direction in [slope, -slope] {
                let rise = direction * area.width
                let atLeft = origin.y + direction * (area.minX - origin.x)
                for y in steps(area.minY - max(rise, 0), area.maxY - min(rise, 0), atLeft, spacing) {
                    context.move(to: CGPoint(x: area.minX, y: y))
                    context.addLine(to: CGPoint(x: area.maxX, y: y + rise))
                }
            }
            context.strokePath()
        }
    }
}
