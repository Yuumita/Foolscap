import CoreGraphics
import Foundation
import ImageIO
import Testing
import simd

@testable import FoolscapCore

@Suite struct PDFTests {
    func sketch(_ strokes: [Stroke]) -> Project {
        var p = Project(kind: .sketch)
        p.boards[0].clips[0].strokes = strokes
        return p
    }
    func write(_ p: Project) throws -> CGPDFDocument {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try PDFExporter.write(p, to: url)
        return try #require(CGPDFDocument(CGDataProvider(data: Data(contentsOf: url) as CFData)!))
    }
    func raster(_ pdf: CGPDFDocument, page: Int = 1, width: Int) -> Pixels {
        let page = pdf.page(at: page)!, box = page.getBoxRect(.mediaBox)
        let scale = CGFloat(width) / box.width
        let context = CGContext(data: nil, width: width, height: Int((box.height * scale).rounded()), bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
        context.scaleBy(x: scale, y: scale)
        context.drawPDFPage(page)
        return Pixels(context.makeImage()!)
    }

    @Test(.needsGPU) func pdfInkMatchesTheScreen() throws {
        // The same board through the GPU and through the PDF, compared pixel by pixel.
        var curve: [InkPoint] = []
        for i in 0...300 {
            let u = Float(i) / 300
            curve.append(InkPoint(x: 200 + 1500 * u, y: 500 + 260 * sinf(u * 9), p: 0.2 + 0.7 * abs(sinf(u * 5)), t: u * 2))
        }
        let strokes = [
            Stroke(points: curve, color: white, width: 26),
            Stroke(points: curve.map { InkPoint(x: $0.x, y: $0.y + 330, p: $0.p, t: $0.t) }, color: red, width: 18, nib: .calligraphy),
            line(SIMD2(200, 120), SIMD2(1700, 160), color: red, width: 60, kind: .highlighter),
            Stroke(points: line(SIMD2(200, 980), SIMD2(1700, 980)).points, color: white, width: 12, lineStyle: .dashed),
        ]
        var p = project([strokes])
        p.customBackdrop = InkColor(hex: 0x000000)
        let printed = raster(try write(p), width: 960)
        let renderer = try InkRenderer.make()
        let screen = Pixels(try renderer.image(of: strokes.map { InkItem($0) }, width: 960, height: 540, viewport: Viewport(scale: 0.5)))
        var different = 0, inked = 0
        for y in 0..<540 {
            for x in 0..<960 {
                let a = printed[x, y], b = screen[x, y]
                if b.a > 20 { inked += 1 }
                if abs(a.r - b.r) > 60 { different += 1 }
            }
        }
        #expect(inked > 20_000)
        #expect(Double(different) < Double(inked) * 0.01, "\(different) of \(inked) inked pixels differ")
    }

    @Test func aPagedSketchPrintsItsPages() throws {
        var p = sketch([line(SIMD2(100, 100), SIMD2(800, 100)), line(SIMD2(100, 1754 * 2 + 300), SIMD2(800, 1754 * 2 + 300))])
        p.paper = .a4
        let pdf = try write(p)
        #expect(pdf.numberOfPages == 3)
        let box = pdf.page(at: 1)!.getBoxRect(.mediaBox)
        #expect(abs(box.width - 595.2) < 0.5 && abs(box.height - 841.9) < 0.5)
    }

    @Test func anEndlessSketchFitsOnOneSheet() throws {
        let p = sketch([line(SIMD2(-500, -300), SIMD2(900, -300)), line(SIMD2(0, 9000), SIMD2(400, 9000))])
        #expect(try write(p).numberOfPages == 1)
    }

    @Test func pageBreaksNeverCutThroughALineOfWriting() throws {
        let lines = (0..<80).map { line(SIMD2(100, Float($0) * 110), SIMD2(900, Float($0) * 110 + 60)) }
        var p = sketch(lines)
        p.pdf.pages = .a4
        let pages = PDFExporter.pages(of: p)
        #expect(pages.count >= 5 && pages.count <= 7)
        #expect(pages.map(\.strokes.count).reduce(0, +) == lines.count, "every stroke is on exactly one page")
        for page in pages { #expect(page.span.upperBound - page.span.lowerBound <= page.area.height) }
    }

    @Test func aHugeEmptyStretchMakesNoBlankPages() throws {
        var p = sketch([line(SIMD2(0, 0), SIMD2(400, 0)), line(SIMD2(0, 60_000), SIMD2(400, 60_000))])
        p.pdf.pages = .letter
        #expect(PDFExporter.pages(of: p).count == 2)
    }

    @Test func aTallDrawingStillPrintsCompletely() throws {
        var p = sketch([line(SIMD2(100, 0), SIMD2(100, 6000), width: 20)])
        p.pdf.pages = .a4
        let pages = PDFExporter.pages(of: p)
        #expect(pages.count == 4)
        for (a, b) in zip(pages, pages.dropFirst()) { #expect(a.span.upperBound == b.span.lowerBound, "nothing lost at the cut") }
    }

    @Test func whitePaperTurnsWhiteInkBlack() throws {
        var p = sketch([line(SIMD2(0, 0), SIMD2(800, 0), width: 80)])
        p.pdf.background = .white
        let image = raster(try write(p), width: 920)
        #expect(image[460, 100].r < 40)
        #expect(image[5, 5].r == 255)
    }

    @Test func everyGuideStylePrints() throws {
        for guides in Guides.allCases where guides != .none {
            var p = sketch([line(SIMD2(0, 0), SIMD2(800, 800))])
            p.pdf = PDFSettings(pages: .a4, background: .white, includesGuides: true)
            p.guides = guides
            p.guideStrength = 3
            let image = raster(try write(p), width: 1240)
            let marked = stride(from: 0, to: image.bytes.count, by: 4).filter { image.bytes[$0] < 250 }.count
            #expect(marked > 1500, "\(guides)")
        }
    }

    @Test func emptySketchesAreRefused() {
        #expect(throws: ExportError.self) { try PDFExporter.write(Project(kind: .sketch), to: URL(fileURLWithPath: "/dev/null")) }
    }
}
