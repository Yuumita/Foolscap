import CoreGraphics
import Foundation
import ImageIO
import Metal
import PDFKit
import Testing
import UniformTypeIdentifiers
import simd

@testable import FoolscapCore

/// Red, green / blue, yellow: whatever is done to a picture, this shows which way up it ended.
private func quarters(_ context: CGContext, _ r: CGRect) {
    for (color, x, y) in [(0xFF0000, 0, 1), (0x00FF00, 1, 1), (0x0000FF, 0, 0), (0xFFFF00, 1, 0)] as [(UInt32, CGFloat, CGFloat)] {
        context.setFillColor(InkColor(hex: color).cgColor)
        context.fill(CGRect(x: r.minX + x * r.width / 2, y: r.minY + y * r.height / 2, width: r.width / 2, height: r.height / 2))
    }
}

private func pdf(_ size: CGSize = CGSize(width: 595, height: 842), pages: Int = 1, crop: CGRect? = nil, options: [CFString: Any] = [:],
                 draw: (CGContext, Int) -> Void = { context, _ in quarters(context, CGRect(x: 100, y: 100, width: 200, height: 200)) }) -> Data {
    let data = NSMutableData()
    var box = CGRect(origin: .zero, size: size)
    let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, options as CFDictionary)!
    for i in 0..<pages {
        var info: [CFString: Any] = [:]
        if var crop { info[kCGPDFContextCropBox] = Data(bytes: &crop, count: MemoryLayout<CGRect>.size) }
        context.beginPDFPage(info as CFDictionary)
        draw(context, i)
        context.endPDFPage()
    }
    context.closePDF()
    return data as Data
}

private func write(_ text: String, _ context: CGContext, at p: CGPoint, size: CGFloat = 20) {
    let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
    context.textPosition = p
    CTLineDraw(line, context)
}

private func image(_ width: Int, _ height: Int, _ type: UTType = .png, orientation: Int = 1, density: Int = 72, opaque: Bool = true,
                   draw: (CGContext, CGRect) -> Void = quarters) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)!
    draw(context, CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, [
        kCGImagePropertyOrientation: orientation, kCGImagePropertyDPIWidth: density, kCGImagePropertyDPIHeight: density,
    ] as CFDictionary)
    CGImageDestinationFinalize(destination)
    return data as Data
}

private func sketch(_ paper: Paper = .endless, _ strokes: [Stroke] = []) -> Project {
    var p = Project(kind: .sketch)
    p.paper = paper
    p.boards[0].clips[0].strokes = strokes
    return p
}

/// The colour at a place given from 0 to 1, counted from the top left.
private func color(_ image: CGImage, _ x: Double, _ y: Double) -> [Int] {
    let p = Pixels(image)[min(image.width - 1, Int(x * Double(image.width))), min(image.height - 1, Int(y * Double(image.height)))]
    return [p.r, p.g, p.b]
}
private func near(_ a: [Int], _ b: [Int], _ tolerance: Int = 24) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) <= tolerance } }

@Suite struct PictureTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("pictures-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    // MARK: Reading

    @Test func picturesHaveTheirNaturalSize() throws {
        let page = try #require(try PictureFile(reading: pdf()).pictures().first)
        #expect(abs(page.frame.width - 1240) < 1 && abs(page.frame.height - 1754) < 1, "A4 is A4: \(page.frame)")
        #expect(page.isOpaque && page.detail == 0)
        // A screenshot of a Retina screen has two pixels to the point.
        let shot = try #require(try PictureFile(reading: image(600, 300, density: 144)).pictures().first)
        #expect(abs(shot.frame.width * 0.6 - 300) < 1, "as large at 100% as it was on screen")
        #expect(shot.detail == 600 && shot.isOpaque)
        #expect(try PictureFile(reading: image(10, 10, opaque: false)).pictures()[0].isOpaque == false)
    }

    @Test func whatCannotBeReadIsRefused() throws {
        #expect(throws: PictureError.unreadable) { try PictureFile(reading: Data("hello".utf8)) }
        #expect(throws: PictureError.unreadable) { try PictureFile(reading: Data()) }
        #expect(throws: PictureError.unreadable) { try PictureFile(reading: Data("%PDF-1.4 nothing else".utf8)) }
        #expect(throws: PictureError.unreadable) { try PictureFile(reading: image(50, 50).prefix(12)) }
        #expect(throws: PictureError.needsPassword) { try PictureFile(reading: pdf(options: [kCGPDFContextUserPassword: "x", kCGPDFContextOwnerPassword: "y"])) }
        // Only printing or copying is restricted.
        #expect(try PictureFile(reading: pdf(options: [kCGPDFContextOwnerPassword: "y"])).pictures().count == 1)
    }

    @Test func unpackedFormatsArePacked() throws {
        let tiff = image(800, 800, .tiff), file = try PictureFile(reading: tiff)
        #expect(file.data.count < tiff.count / 10 && file.pictures()[0].detail == 800)
        let jpeg = image(80, 80, .jpeg)
        #expect(try PictureFile(reading: jpeg).data == jpeg, "a photo stays exactly as it was")
        #expect(try PictureFile(reading: jpeg) == PictureFile(reading: jpeg))
    }

    @Test func everythingIsTheRightWayUp() throws {
        func check(_ picture: PlacedPicture?, _ what: Comment) throws {
            let picture = try #require(picture), shown = try #require(picture.preview(side: 200))
            #expect(near(color(shown, 0.2, 0.2), [255, 0, 0]) && near(color(shown, 0.8, 0.2), [0, 255, 0]), what)
            #expect(near(color(shown, 0.2, 0.8), [0, 0, 255]) && near(color(shown, 0.8, 0.8), [255, 255, 0]), what)
        }
        try check(try PictureFile(reading: image(300, 200)).pictures().first, "png")
        // A phone held upright saves a photo lying on its side, with a note to turn it.
        let lying = image(300, 200, .jpeg, orientation: 6) { context, r in
            for (color, x, y) in [(0x0000FF, 0, 1), (0xFF0000, 1, 1), (0xFFFF00, 0, 0), (0x00FF00, 1, 0)] as [(UInt32, CGFloat, CGFloat)] {
                context.setFillColor(InkColor(hex: color).cgColor)
                context.fill(CGRect(x: x * r.width / 2, y: y * r.height / 2, width: r.width / 2, height: r.height / 2))
            }
        }
        // Turned a quarter to the right, the left bottom corner comes to the top left.
        let photo = try #require(try PictureFile(reading: lying).pictures().first)
        #expect(photo.frame.width < photo.frame.height, "upright: \(photo.frame)")
        let shown = try #require(photo.preview(side: 200))
        #expect(near(color(shown, 0.2, 0.2), [255, 255, 0]) && near(color(shown, 0.8, 0.2), [0, 0, 255]), "turned to the right")

        // A page that is cropped to a part away from its corner.
        let crop = CGRect(x: 100, y: 100, width: 200, height: 200)
        try check(try PictureFile(reading: pdf(crop: crop)).pictures().first, "cropped page")
        // And one that is turned as well.
        let document = try #require(PDFDocument(data: pdf(crop: crop)))
        document.page(at: 0)?.rotation = 90
        let turnedPage = try #require(document.dataRepresentation())
        let turned = try #require(try PictureFile(reading: turnedPage).pictures().first?.preview(side: 200))
        #expect(near(color(turned, 0.2, 0.2), [0, 0, 255]) && near(color(turned, 0.8, 0.2), [255, 0, 0]) && near(color(turned, 0.8, 0.8), [0, 255, 0]), "turned page")
        // A wide page turned upright.
        let wide = try #require(PDFDocument(data: pdf(CGSize(width: 800, height: 400)) { context, _ in quarters(context, CGRect(x: 0, y: 0, width: 800, height: 400)) }))
        wide.page(at: 0)?.rotation = 270
        let uprightPage = try #require(wide.dataRepresentation())
        let upright = try #require(try PictureFile(reading: uprightPage).pictures().first)
        #expect(abs(upright.frame.height / upright.frame.width - 2) < 0.01)
        let stood = try #require(upright.preview(side: 200))
        #expect(near(color(stood, 0.2, 0.2), [0, 255, 0]))
    }

    @Test func onlyPDFFilesHavePaper() throws {
        let file = try PictureFile(reading: pdf())
        let paper = try #require(file.pictures()[0].preview(side: 100)), bare = try #require(file.pictures(onPaper: false)[0].preview(side: 100))
        #expect(Pixels(paper)[2, 2].a == 255 && near(color(paper, 0.02, 0.02), [255, 255, 255]))
        #expect(Pixels(bare)[2, 2].a == 0, "a formula from the clipboard is only the formula")
    }

    // MARK: On screen

    /// What the canvas would show once everything is ready.
    @MainActor private func screen(_ pictures: [PlacedPicture], _ viewport: Viewport, _ width: Int, _ height: Int, tiles: PictureTiles, renderer: InkRenderer) async throws -> CGImage {
        let size = CGSize(width: width, height: height)
        _ = tiles.quads(for: pictures, viewport: viewport, size: size)
        for _ in 0..<500 where !tiles.isReady { try await Task.sleep(for: .milliseconds(10)) }
        #expect(tiles.isReady)
        let layer = try renderer.makeTarget(width: width, height: height, cpuReadable: true)
        let commands = try #require(renderer.queue.makeCommandBuffer())
        renderer.draw(tiles.quads(for: pictures, viewport: viewport, size: size), into: layer.texture, commands: commands)
        commands.commit()
        await commands.completed()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        layer.texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return try #require(CGContext.ink(width: width, height: height, data: &bytes)?.makeImage())
    }

    @MainActor @Test(.needsGPU) func aPageLooksTheSameHoweverItIsPutTogether() async throws {
        let renderer = try InkRenderer.make(), tiles = PictureTiles(device: renderer.device)
        // Fine lines everywhere, so that any shift or seam shows. Square, to come out at whole pixels. No
        // slanted lines: macOS smooths those a little differently depending on where a drawing starts.
        let file = try PictureFile(reading: pdf(CGSize(width: 842, height: 842)) { context, _ in
            context.setLineWidth(1)
            for i in 0..<120 {
                context.move(to: CGPoint(x: CGFloat(i) * 7.3, y: 0))
                context.addLine(to: CGPoint(x: CGFloat(i) * 7.3, y: 842))
                context.move(to: CGPoint(x: 0, y: CGFloat(i) * 7.3))
                context.addLine(to: CGPoint(x: 842, y: CGFloat(i) * 7.3))
            }
            context.strokePath()
            for i in 0..<30 { write("The quick brown fox jumps over the lazy dog", context, at: CGPoint(x: 40, y: 20 + CGFloat(i) * 27), size: 14) }
        })
        let page = file.pictures()[0]
        // Exactly one of the steps, so the page is shown pixel for pixel. It takes nine tiles.
        let whole = PictureTiles.side(for: 5500, detail: 0)
        #expect(whole == 5793)
        let scale = CGFloat(whole) / page.frame.height
        let w = Int((page.frame.width * scale).rounded())
        let shown = Pixels(try await screen([page], Viewport(scale: Float(scale)), w, whole, tiles: tiles, renderer: renderer))
        let context = try #require(CGContext.ink(width: w, height: whole))
        file.draw(page: 0, onPaper: true, in: CGRect(x: 0, y: 0, width: w, height: whole), side: whole, into: context)
        let direct = Pixels(try #require(context.makeImage()))
        var worst = 0, off = 0
        for i in stride(from: 0, to: shown.bytes.count, by: 4) {
            let d = abs(Int(shown.bytes[i]) - Int(direct.bytes[i]))
            worst = max(worst, d)
            if d > 40 { off += 1 }
        }
        #expect(off < w * whole / 2000, "\(off) pixels differ, by up to \(worst)")
        // Nothing special happens where two tiles meet.
        for x in [2047, 2048] {
            let column = (0..<whole).reduce(0) { max($0, abs(Int(shown.bytes[($1 * w + x) * 4]) - Int(direct.bytes[($1 * w + x) * 4]))) }
            #expect(column < 60, "column \(x) differs by \(column)")
        }
    }

    @MainActor @Test(.needsGPU) func onlyWhatIsSeenIsDrawnAndKept() async throws {
        let renderer = try InkRenderer.make(), tiles = PictureTiles(device: renderer.device)
        let pages = try PictureFile(reading: pdf(pages: 200)).pictures()
        var p = sketch(.strip)
        p.add(sheets: pages, page: 0, spot: nil, visible: .null)
        // Leaf through all of it.
        for i in stride(from: 0, to: 200, by: 4) {
            _ = try await screen(p.pictures, Viewport(scale: 1, offset: SIMD2(0, -Float(p.pictures[i].frame.minY))), 1600, 1200, tiles: tiles, renderer: renderer)
        }
        #expect(tiles.bytesForTesting <= PictureTiles.mostBytes, "\(tiles.bytesForTesting >> 20) MB")
        #expect(tiles.countForTesting < 120, "\(tiles.countForTesting) tiles for 200 pages")
        #expect(near(color(try await screen(p.pictures, Viewport(scale: 1), 1600, 1200, tiles: tiles, renderer: renderer), 0.5, 0.01), [255, 255, 255]))
    }

    @MainActor @Test(.needsGPU) func imagesAreNeverMadeLargerThanTheyAre() async throws {
        #expect(PictureTiles.side(for: 3000, detail: 800) == 800)
        #expect(PictureTiles.side(for: 100, detail: 800) == 256)
        #expect(PictureTiles.side(for: 1000, detail: 4000) >= 1000)
        let renderer = try InkRenderer.make(), tiles = PictureTiles(device: renderer.device)
        var photo = try PictureFile(reading: image(300, 200, .jpeg)).pictures()[0]
        photo.frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let shown = try await screen([photo], Viewport(scale: 1), 1200, 800, tiles: tiles, renderer: renderer)
        #expect(near(color(shown, 0.2, 0.2), [255, 0, 0]) && near(color(shown, 0.8, 0.8), [255, 255, 0]))
        #expect(tiles.bytesForTesting == 300 * 200 * 4)
    }

    @Test(.needsGPU) func inkLiesOnTop() throws {
        let renderer = try InkRenderer.make()
        var photo = try PictureFile(reading: image(200, 200)).pictures()[0]
        photo.frame = CGRect(x: 50, y: 50, width: 100, height: 100)
        let ink = [InkItem(line(SIMD2(0, 75), SIMD2(200, 75), color: white, width: 10))]
        let made = try renderer.image(of: ink, pictures: [photo], width: 200, height: 200, viewport: Viewport(scale: 1))
        #expect(near(color(made, 0.375, 0.375), [255, 255, 255]), "ink over the picture")
        #expect(near(color(made, 0.3, 0.3), [255, 0, 0]) && near(color(made, 0.7, 0.7), [255, 255, 0]))
        #expect(Pixels(made)[20, 20].a == 0, "nothing beside it")
    }

    // MARK: Saving

    @Test func sketchesWithoutPicturesAreSavedAsBefore() throws {
        let p = sketch(.a4, [line(.zero, SIMD2(100, 100))])
        let json = try #require(try JSONSerialization.jsonObject(with: ProjectFile.data(for: p)) as? [String: Any])
        #expect(json["version"] as? Int == 4, "earlier versions can still open it")
    }

    @Test func picturesSurviveSaving() throws {
        let book = try PictureFile(reading: pdf(pages: 3)), photo = try PictureFile(reading: image(300, 200, .jpeg))
        var p = sketch(.a4, [line(.zero, SIMD2(100, 100))])
        p.add(sheets: book.pictures(), page: 0, spot: nil, visible: .null)
        p.add(loose: photo.pictures() + photo.pictures(), spot: nil, visible: CGRect(x: 0, y: 0, width: 1000, height: 1000))
        let data = try ProjectFile.data(for: p), opened = try ProjectFile.read(data)
        #expect(opened == p && opened.pictures.count == 5 && opened.version == 5)
        #expect(data.count < book.data.count + photo.data.count + 8000, "each file is there only once")
        #expect(opened.pictures[0].file === opened.pictures[2].file)
        let reopened = try #require(opened.pictures[3].preview(side: 100))
        #expect(near(color(reopened, 0.2, 0.2), [255, 0, 0]))

        let url = folder.appendingPathComponent("a.sketchpad")
        try ProjectFile.write(p, to: url)
        #expect(try ProjectFile.read(url) == p)
        // Whatever is missing, it is noticed.
        for length in [5, 8, 30, data.count / 2, data.count - 30, data.count - 1] {
            #expect(throws: (any Error).self, "\(length) of \(data.count) bytes") { try ProjectFile.read(data.prefix(length)) }
        }
        var broken = data
        broken.replaceSubrange(data.count - 24..<data.count - 8, with: [UInt8](repeating: 255, count: 16))
        #expect(throws: ProjectError.self) { try ProjectFile.read(broken) }
        // Lies somewhere in the middle of other data, as when it comes from the clipboard.
        #expect(try ProjectFile.read((Data(repeating: 7, count: 13) + data).dropFirst(13)) == p)
    }

    @Test func savingAgainDoesNotWritePicturesAgain() throws {
        // As hard to compress as a scanned book.
        let noise = Data((0..<20_000_000).map { _ in UInt8.random(in: 0...255) })
        let book = PictureFile(id: "book", kind: .image, data: noise), photo = try PictureFile(reading: image(300, 200, .jpeg))
        var p = sketch(.strip, (0..<50).map { line(SIMD2(0, Float($0) * 20), SIMD2(500, Float($0) * 20)) })
        p.pictures = [PlacedPicture(file: book, page: 0, frame: CGRect(x: 0, y: 0, width: 100, height: 100), detail: 100, isOpaque: true)]
        let first = folder.appendingPathComponent("1"), second = folder.appendingPathComponent("2"), third = folder.appendingPathComponent("3"), fourth = folder.appendingPathComponent("4")
        #expect(try !ProjectFile.write(p, to: first))

        p.boards[0].clips[0].strokes.append(line(SIMD2(0, 2000), SIMD2(500, 2000)))
        var reused = false
        let time = try work { reused = try ProjectFile.write(p, to: second, reusing: first) }
        #expect(reused && time < 0.06, "\(time)")
        #expect(try ProjectFile.read(second) == p && Data(contentsOf: second) == ProjectFile.data(for: p), "exactly as if written in full")
        #expect(try ProjectFile.read(first).clips[0].strokes.count == 50, "and the version before is untouched")

        // Less ink than before.
        p.boards[0].clips[0].strokes.removeLast(30)
        p.pictures += photo.pictures()
        #expect(try ProjectFile.write(p, to: third, reusing: second))
        #expect(try ProjectFile.read(third) == p && ProjectFile.read(third).pictures[1].file.data == photo.data)

        // What was deleted doesn't stay in the file.
        p.pictures.removeFirst()
        #expect(try !ProjectFile.write(p, to: fourth, reusing: third))
        #expect(try ProjectFile.read(fourth) == p && Data(contentsOf: fourth).count < 200_000)
        // Nor does saving fail because the earlier version is gone or something else.
        try FileManager.default.removeItem(at: first)
        #expect(try !ProjectFile.write(p, to: first, reusing: folder.appendingPathComponent("nowhere")))
        #expect(try ProjectFile.read(first) == p)
    }

    // MARK: Pages

    @Test func picturesMoveWithTheirPages() throws {
        let sheets = try PictureFile(reading: pdf(pages: 3)).pictures()
        var p = sketch(.a4)
        p.add(sheets: sheets, page: 0, spot: nil, visible: .null)
        /// Which page of the PDF is on each page.
        func layout() -> [Int?] { (0..<p.pages).map { page in p.pictures.first { p.page(of: $0) == page }?.page } }
        #expect(layout() == [0, 1, 2], "a blank first page is used, and none are added at the end")
        #expect(p.pictures.allSatisfy { $0.isLocked && $0.frame.width <= 1240.01 && $0.frame.minX >= -0.01 })
        p.insertPage(at: 1)
        #expect(layout() == [0, nil, 1, 2])
        p.movePage(0, to: 3)
        #expect(layout() == [nil, 1, 2, 0])
        p.duplicatePage(1)
        #expect(layout() == [nil, 1, 1, 2, 0] && Set(p.pictures.map(\.id)).count == 4)
        p.removePage(3)
        #expect(layout() == [nil, 1, 1, 0])
        for _ in 0..<4 { p.removePage(0) }
        #expect(p.pages == 1 && p.pictures.isEmpty)

        // Not on top of what is there: behind the page you are on, with the rest moving down.
        p = sketch(.letter, [line(SIMD2(100, 100), SIMD2(300, 100)), line(SIMD2(100, 1750), SIMD2(300, 1750))])
        let place = p.add(sheets: sheets, page: 0, spot: nil, visible: .null)
        #expect(layout() == [nil, 0, 1, 2, nil] && Int(place.minY / 1650) == 1)
        #expect(p.page(of: p.clips[0].strokes[1]) == 4)
        // From the empty page after the last one.
        p.add(sheets: [sheets[0]], page: 5, spot: nil, visible: .null)
        #expect(layout() == [nil, 0, 1, 2, nil, 0])
    }

    @Test func pdfPagesFindTheirPlace() throws {
        let sheets = try PictureFile(reading: pdf(pages: 2)).pictures(), visible = CGRect(x: 200, y: 5000, width: 1500, height: 900)
        // As wide as the page, one below the other.
        var strip = sketch(.strip)
        strip.add(sheets: sheets, page: 0, spot: nil, visible: visible)
        #expect(strip.pictures.allSatisfy { $0.frame.minX == 0 && abs($0.frame.width - 1600) < 0.01 } && strip.pictures[0].frame.minY == 0)
        #expect(strip.pictures[1].frame.minY > strip.pictures[0].frame.maxY && strip.pictures[1].frame.minY < strip.pictures[0].frame.maxY + 50)
        // Below what is written already.
        var used = sketch(.strip, [line(SIMD2(0, 900), SIMD2(500, 900))])
        used.add(sheets: sheets, page: 0, spot: nil, visible: visible)
        #expect(used.pictures[0].frame.minY > 900)
        // Where they were dropped, unless something would end up underneath.
        used = sketch(.strip, [line(SIMD2(0, 9000), SIMD2(500, 9000))])
        used.add(sheets: sheets, page: 0, spot: CGPoint(x: 500, y: 1000), visible: visible)
        #expect(abs(used.pictures[0].frame.minY - 960) < 1)
        used.add(sheets: sheets, page: 0, spot: CGPoint(x: 500, y: 8000), visible: visible)
        #expect(used.pictures[2].frame.minY > 9000)
        // On an endless sheet, in their own size, where you are looking.
        var endless = sketch()
        endless.add(sheets: sheets, page: 0, spot: nil, visible: visible)
        #expect(visible.contains(endless.pictures[0].frame.origin) && abs(endless.pictures[0].frame.width - 1240) < 1)

        #expect(Project.areSheets(sheets) && Project.areSheets([sheets[0]]))
        #expect(try !Project.areSheets(PictureFile(reading: pdf(CGSize(width: 300, height: 200))).pictures()), "a plot is a picture")
        #expect(try !Project.areSheets(PictureFile(reading: image(2000, 3000)).pictures()))
    }

    @Test func pagesTakeTheShapeOfThePDF() throws {
        func opened(_ sizes: [CGSize]) throws -> Project {
            var p = sketch(.strip), sheets: [PlacedPicture] = []
            for size in sizes { sheets += try PictureFile(reading: pdf(size)).pictures() }
            p.usePages(of: sheets)
            p.add(sheets: sheets, page: 0, spot: nil, visible: .null)
            return p
        }
        // Common ones, also at another size.
        for (size, paper) in [(CGSize(width: 595, height: 842), Paper.a4), (CGSize(width: 612, height: 792), .letter), (CGSize(width: 420, height: 595), .custom),
                              (CGSize(width: 960, height: 540), .wide), (CGSize(width: 842, height: 595), .custom)] {
            #expect(try opened([size]).paper == paper, "\(size)")
        }
        // Slides, a book, a page on its side, a poster, a web page: always filled from edge to edge.
        for size in [CGSize(width: 363, height: 272), CGSize(width: 453, height: 255), CGSize(width: 440, height: 666), CGSize(width: 842, height: 595), CGSize(width: 2384, height: 3370), CGSize(width: 612, height: 9000)] {
            let p = try opened([size, size]), page = try #require(p.pageSize)
            #expect(p.pages == 2 && p.pictures.allSatisfy { abs($0.frame.minX) < 1 && abs($0.frame.width - CGFloat(page.x)) < 2 && abs($0.frame.height - CGFloat(page.y)) < 3 }, "\(size)")
            #expect(page.x >= 1000 && page.x <= 3000, "\(size): the pen should suit it")
            // And comes out again in the same shape.
            let out = PDFExporter.pages(of: p)
            #expect(out.count == 2 && abs(out[0].size.width / out[0].size.height / (size.width / size.height) - 1) < 0.002)
        }
        // The most common size decides, and the others are fitted.
        let small = CGSize(width: 300, height: 400), large = CGSize(width: 700, height: 500), mixed = try opened([small, large, large])
        #expect(abs(mixed.pageSize!.x / mixed.pageSize!.y - 1.4) < 0.001 && mixed.pages == 3)
        #expect(mixed.pictures.allSatisfy { $0.frame.minX > -1 && $0.frame.maxX < CGFloat(mixed.pageSize!.x) + 1 } && mixed.pictures[0].frame.minX > 100)
        var untouched = sketch(.strip)
        untouched.usePages(of: [])
        #expect(untouched.paper == .strip)
    }

    @Test func pagesOfAnySizeSurviveSaving() throws {
        var p = sketch()
        p.usePages(of: SIMD2(1234, 777))
        let data = try ProjectFile.data(for: p), opened = try ProjectFile.read(data)
        #expect(opened == p && opened.pageSize == SIMD2(1234, 777) && opened.version == 6)
        // Another paper doesn't forget it, and older versions can read the file again.
        p.paper = .a4
        #expect(p.version == 4 && p.customPage == SIMD2(1234, 777) && p.pageSize == Paper.a4.standardSize)
        var other = Project(kind: .sketch)
        p.paper = .custom
        other.adoptSettings(of: p)
        #expect(other.pageSize == SIMD2(1234, 777))
        // Impossible sizes.
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for (size, wanted) in [([0, 5], Paper.a4.standardSize!), ([1, 1e30], SIMD2(100, 30_000))] as [([Double], SIMD2<Float>)] {
            json["customPage"] = size
            #expect(try ProjectFile.read(JSONSerialization.data(withJSONObject: json)).pageSize == wanted)
        }
        json["customPage"] = nil
        #expect(try ProjectFile.read(JSONSerialization.data(withJSONObject: json)).paper == .a4)
        p.usePages(of: SIMD2(.nan, 5))
        #expect(p.pageSize == SIMD2(1234, 777))
    }

    @Test func picturesLandWhereYouLook() throws {
        let photo = try PictureFile(reading: image(4000, 3000, .jpeg)).pictures(), icon = try PictureFile(reading: image(60, 60)).pictures()
        let visible = CGRect(x: 200, y: 5000, width: 1500, height: 900)
        var p = sketch()
        #expect(p.add(loose: photo, spot: nil, visible: visible).count == 1)
        #expect(visible.contains(p.pictures[0].frame) && abs(p.pictures[0].frame.midX - visible.midX) < 1 && !p.pictures[0].isLocked)
        #expect(abs(p.pictures[0].frame.width / p.pictures[0].frame.height - 4.0 / 3) < 0.001)
        p.add(loose: icon, spot: CGPoint(x: 300, y: 5100), visible: visible)
        #expect(abs(p.pictures[1].frame.midX - 300) < 1 && abs(p.pictures[1].frame.width - 100) < 0.1, "small ones keep their size")
        // On the paper, even next to its edge.
        var strip = sketch(.strip)
        strip.add(loose: icon + icon, spot: CGPoint(x: 1595, y: 10), visible: visible)
        #expect(strip.pictures.allSatisfy { $0.frame.maxX <= 1600 && $0.frame.minY >= 0 } && strip.pictures[1].frame.minY > strip.pictures[0].frame.maxY)
    }

    @Test func aLineAroundAPictureTakesItIn() throws {
        var picture = try PictureFile(reading: image(60, 60)).pictures()[0]
        picture.frame = CGRect(x: 100, y: 100, width: 100, height: 100)
        let around: [SIMD2<Float>] = [[50, 50], [250, 60], [240, 250], [60, 240]]
        #expect(picture.isInside(around))
        #expect(!picture.isInside(around.map { $0 + 100 }) && !picture.isInside([[120, 120], [180, 120], [180, 180], [120, 180]]) && !picture.isInside([]))
    }

    // MARK: Export

    @Test func pdfPagesStayRealPagesInTheExport() throws {
        let source = pdf(pages: 2) { context, i in
            write("Problem \(i + 1): integrate this", context, at: CGPoint(x: 80, y: 700))
            quarters(context, CGRect(x: 100, y: 100, width: 200, height: 200))
        }
        var p = sketch(.a4)
        p.setBackdrop(.white, custom: nil)
        p.add(sheets: try PictureFile(reading: source).pictures(), page: 0, spot: nil, visible: .null)
        p.boards[0].clips[0].strokes = [line(SIMD2(100, 1300), SIMD2(1100, 1300), color: InkColor(hex: 0x000000), width: 20)]
        let url = folder.appendingPathComponent("out.pdf")
        #expect(try PDFExporter.write(p, to: url) == 2)
        let made = try #require(PDFDocument(url: url))
        #expect(made.page(at: 0)?.string?.contains("Problem 1: integrate this") == true, "text can still be selected and searched")
        #expect(made.page(at: 1)?.string?.contains("Problem 2: integrate this") == true)
        #expect(try Data(contentsOf: url).count < source.count * 4 + 20_000)
        // Looks like the original, with ink on top.
        let page = try #require(try PictureFile(reading: Data(contentsOf: url)).pictures()[0].preview(side: 842))
        #expect(near(color(page, 150 / 595, 592 / 842), [255, 0, 0]) && near(color(page, 250 / 595, 692 / 842), [255, 255, 0]))
        #expect(near(color(page, 150 / 595, 1300 / 1754), [0, 0, 0]))
    }

    @Test func imagesAreExportedAtASensibleSize() throws {
        // A photo with more pixels than can be seen on paper.
        let photo = try PictureFile(reading: image(4000, 3000, .jpeg) { context, r in
            for i in 0..<4000 {
                context.setFillColor(CGColor(srgbRed: .random(in: 0...1), green: .random(in: 0...1), blue: .random(in: 0...1), alpha: 1))
                context.fill(CGRect(x: .random(in: 0...r.width), y: .random(in: 0...r.height), width: CGFloat(i % 90), height: 60))
            }
        })
        var p = sketch()
        p.pictures = photo.pictures().map { $0.placed(CGRect(x: 0, y: 0, width: 400, height: 300)) }
        let url = folder.appendingPathComponent("photo.pdf")
        #expect(try PDFExporter.write(p, to: url) == 1, "a sketch with nothing but a picture can be exported")
        let size = try Data(contentsOf: url).count
        #expect(size < photo.data.count / 3, "\(size) of \(photo.data.count) bytes")
        // Transparent parts stay transparent when copied to other apps.
        let icon = try PictureFile(reading: image(100, 100, opaque: false) { context, r in
            context.setFillColor(InkColor(hex: 0xFF0000).cgColor)
            context.fill(CGRect(x: 0, y: 50, width: 50, height: 50))
        }).pictures()
        let copied = try #require(PDFExporter.snippet(of: [], pictures: icon))
        let snippet = try PictureFile(reading: copied).pictures(onPaper: false)[0]
        #expect(abs(snippet.frame.width - icon[0].frame.width) < 1)
        let shown = Pixels(try #require(snippet.preview(side: 128)))
        #expect(shown[20, 20].a > 250 && shown[100, 100].a == 0)
    }

    @Test func picturesAreNotCutInTwo() throws {
        var p = sketch(.strip)
        p.pdf.pages = .a4
        let photo = try PictureFile(reading: image(80, 60)).pictures()
        p.pictures = (0..<4).map { photo[0].copy().placed(CGRect(x: 100, y: CGFloat($0) * 900 + 50, width: 900, height: 700)) }
        let pages = PDFExporter.pages(of: p)
        #expect(pages.count == 2 || pages.count == 4)
        for picture in p.pictures {
            #expect(pages.filter { $0.span.lowerBound < picture.frame.maxY && $0.span.upperBound > picture.frame.minY }.count == 1)
        }
    }
}
