#if DEBUG
import AppKit
import FoolscapCore
import simd

/// Pictures and PDFs in sketches.
extension Harness {
    /// A sheet of problems, as a lecturer would hand it out.
    func problemSheet(pages: Int, noise: Int = 0, size: CGSize = CGSize(width: 595, height: 842)) -> URL {
        let url = out.appendingPathComponent("Problem Sheet \(pages).pdf")
        var box = CGRect(origin: .zero, size: size)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { return url }
        func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ font: String = "Times New Roman") {
            context.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont(name: font, size: size)!])), context)
        }
        for page in 0..<pages {
            context.beginPDFPage(nil)
            text("Problem Sheet 4, page \(page + 1)", 60, 770, 20, "Times New Roman Bold")
            for i in 0..<3 {
                let y = 720 - CGFloat(i) * 235
                text("\(page * 3 + i + 1). Let f be continuous on [0, 1] and differentiable on (0, 1), with f(0) = f(1) = 0. Show that", 60, y, 12)
                text("there is a point x in (0, 1) at which f′(x) = f(x). Where is the assumption that f(0) = f(1) used?", 74, y - 16, 12)
            }
            if noise > 0, let provider = CGDataProvider(data: Data((0..<noise * noise).map { _ in UInt8.random(in: 0...255) }) as CFData),
                let scan = CGImage(width: noise, height: noise, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: noise, space: CGColorSpaceCreateDeviceGray(),
                                   bitmapInfo: [], provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) {
                context.draw(scan, in: CGRect(x: 350, y: 60, width: 150, height: 150))
            }
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    /// A plot with a transparent background, or a photo.
    func plot(_ name: String, photo: Bool = false) -> URL {
        let url = out.appendingPathComponent(name), size = CGSize(width: 800, height: 500)
        let context = CGContext(data: nil, width: 800, height: 500, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: (photo ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)!
        if photo {
            context.setFillColor(CGColor(srgbRed: 0.9, green: 0.75, blue: 0.5, alpha: 1))
            context.fill(CGRect(origin: .zero, size: size))
        }
        context.setLineWidth(6)
        context.setStrokeColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1))
        context.stroke(CGRect(x: 20, y: 20, width: 760, height: 460))
        context.setStrokeColor(CGColor(srgbRed: 0.9, green: 0.3, blue: 0.2, alpha: 1))
        context.addLines(between: (0...100).map { CGPoint(x: 20 + Double($0) * 7.6, y: 250 + 180 * sin(Double($0) * 0.13)) })
        context.strokePath()
        let image = NSBitmapImageRep(cgImage: context.makeImage()!)
        try? image.representation(using: photo ? .jpeg : .png, properties: [:])?.write(to: url)
        return url
    }

    func checkPictures(_ video: ProjectDocument, _ controller: EditorWindowController, _ window: NSWindow) {
        let library = LibraryModel.shared, board = EditorModel.pasteboard
        func copyToClipboard(_ urls: [URL]) {
            board.clearContents()
            board.writeObjects(urls as [NSURL])
        }
        func center(_ r: CGRect) -> SIMD2<Float> { SIMD2(Float(r.midX), Float(r.midY)) }

        // Not in videos.
        copyToClipboard([plot("plot.png")])
        controller.canvas.paste(nil)
        settle(0.3)
        check(controller.model.project.pictures.isEmpty && controller.model.toast?.text.contains("only be added to sketches") == true, "a video takes no pictures, and says so")

        library.create(.sketch, in: controller)
        wait { controller.model.isSketch }
        settle(0.3)
        let model = controller.model, canvas = controller.canvas
        var pictures: [PlacedPicture] { model.project.pictures }

        // Dropped on the canvas.
        let target = CGPoint(x: canvas.bounds.midX - 100, y: canvas.bounds.midY - 60), spot = canvas.toCanvas(target)
        check(EditorModel.hasPictures(board) && canvas.drop(board, at: target), "a picture can be dropped on a sketch")
        wait { !pictures.isEmpty }
        check(pictures.count == 1 && simd_distance(center(pictures[0].frame), spot) < 2, "and lands there")
        check(model.tool == .select && model.selection == [pictures[0].id], "ready to be moved")
        wait { canvas.picturesAreReady }
        screenshot(window, "40-dropped")

        // Moved and resized with the pen.
        var before = pictures[0].frame
        draw(canvas, [center(before), center(before) + SIMD2(-150, 60)])
        check(abs(pictures[0].frame.minX - before.minX + 150) < 1.5 && abs(pictures[0].frame.width - before.width) < 0.5, "dragging moves it")
        before = pictures[0].frame
        let corner = canvas.toCanvas(CGPoint(x: canvas.toView(SIMD2(Float(before.maxX), Float(before.maxY))).x + 8, y: canvas.toView(SIMD2(Float(before.maxX), Float(before.maxY))).y + 8))
        draw(canvas, [corner, corner + SIMD2(160, 100)])
        check(pictures[0].frame.width > before.width + 100 && abs(pictures[0].frame.width / pictures[0].frame.height - 1.6) < 0.01
            && abs(pictures[0].frame.minX - before.minX) < 1, "a corner resizes it, in proportion")
        press(window, "", 124, flags: .shift)
        check(abs(pictures[0].frame.minX - before.minX - 10) < 1, "arrow keys nudge it")

        // Written on, erased on, selected on.
        press(window, "p", 35)
        check(model.selection.isEmpty, "picking up the pen lets go of it")
        let frame = pictures[0].frame, x = Float(frame.minX), y = Float(frame.minY)
        write(canvas, "e+1", at: SIMD2(x + 60, y + 60), height: 120)
        let ink = model.activeClip.strokes.count
        check(ink == 4, "ink goes on top (\(ink) strokes)")
        press(window, "e", 14)
        draw(canvas, [SIMD2(x + 40, y + 120), SIMD2(x + 140, y + 160), SIMD2(x + 40, y + 200)])
        check(model.activeClip.strokes.count < ink && pictures.count == 1 && pictures[0].frame == frame, "the eraser takes ink and leaves the picture")
        press(window, "s", 1)
        let w = Float(frame.width), h = Float(frame.height)
        draw(canvas, [SIMD2(x + 30, y + 30), SIMD2(x + 420, y + 30), SIMD2(x + 420, y + 230), SIMD2(x + 30, y + 230), SIMD2(x + 30, y + 40)])
        check(model.selection.count == model.activeClip.strokes.count && model.selectedPictures.isEmpty, "a line around the ink takes only the ink")
        press(window, "", 53)
        draw(canvas, [SIMD2(x - 40, y - 40), SIMD2(x + w + 40, y - 40), SIMD2(x + w + 40, y + h + 40), SIMD2(x - 40, y + h + 40), SIMD2(x - 40, y - 30)])
        check(model.selectedPictures.count == 1 && model.selection.count == model.activeClip.strokes.count + 1, "a line around everything takes both")
        screenshot(window, "41-both")
        let gap = pictures[0].frame.minX - model.activeClip.strokes[0].bounds.minX
        press(window, "", 125)
        check(abs(pictures[0].frame.minX - model.activeClip.strokes[0].bounds.minX - gap) < 0.1, "and they move together")

        // Copies, here and in another sketch.
        model.copySelection()
        check(board.data(forType: .pdf) != nil, "a copy can be pasted into other apps")
        canvas.paste(nil)
        check(pictures.count == 2 && pictures[0].file === pictures[1].file && pictures[0].id != pictures[1].id, "a copy shares the picture's file")
        let strokes = model.activeClip.strokes.count
        model.deleteSelection()
        check(pictures.count == 1 && model.activeClip.strokes.count == strokes / 2, "Delete removes what is selected")

        // Locked.
        press(window, "", 53)
        let empty = SIMD2(x + w - 60, y + h - 40)
        draw(canvas, [empty])
        check(model.selectedPictures.count == 1, "a tap selects it")
        model.lockSelection(true)
        let still = pictures[0].frame
        draw(canvas, [empty])
        check(model.selectionIsLocked, "a tap finds a locked one too, to unlock it")
        screenshot(window, "42-locked")
        press(window, "", 51)
        check(pictures.count == 1 && model.toast?.text.contains("locked") == true, "but it can't be deleted")
        draw(canvas, [empty, empty + SIMD2(-50, -50)])
        check(pictures[0].frame == still, "or moved")
        model.clearSelection()
        canvas.selectAll(nil)
        check(!model.selection.isEmpty && model.selectedPictures.isEmpty, "and Select All leaves it alone")
        draw(canvas, [empty])
        check(model.selection.isEmpty, "a tap beside the ink still lets go of it")
        draw(canvas, [empty])
        model.lockSelection(false)
        check(!pictures[0].isLocked, "unlocked again")
        model.clearSelection()

        // As pasted from a browser, and something that is no picture.
        board.clearContents()
        board.setData((try? Data(contentsOf: plot("photo.jpg", photo: true)))!, forType: .init("public.jpeg"))
        canvas.paste(nil)
        wait { pictures.count == 2 }
        check(pictures.count == 2 && pictures[1].isOpaque, "a copied image can be pasted")
        let text = out.appendingPathComponent("notes.pdf")
        try? Data("Not a PDF at all".utf8).write(to: text)
        model.addPictures([text])
        wait { model.toast?.isProblem == true }
        check(model.toast?.text.contains("notes.pdf") == true && pictures.count == 2, "a broken file is refused by name")
        copyToClipboard([out.appendingPathComponent("report.txt")])
        check(!EditorModel.hasPictures(board), "other files aren't taken for pictures")
        board.clearContents()

        // A PDF next to all this goes below it, and into the map.
        model.setBackdrop(.white)
        model.addPictures([problemSheet(pages: 3)])
        wait { pictures.count == 5 }
        check(pictures.count == 5 && pictures[2...].allSatisfy { $0.isLocked && $0.frame.minY > still.maxY }, "PDF pages go below what is there, locked")
        check(canvas.visibleArea.contains(CGPoint(x: pictures[2].frame.midX, y: pictures[2].frame.minY + 50)), "and come into view")
        wait { canvas.picturesAreReady }
        screenshot(window, "43-endless")
        canvas.zoomToFit()
        wait { canvas.picturesAreReady }
        check(canvas.visibleArea.contains(model.project.contentBounds), "F fits pictures too")
        screenshot(window, "44-everything")

        // Saved and opened again.
        let file = controller.document as! ProjectDocument
        func save() {
            var done = false
            file.autosave(withImplicitCancellability: false) { _ in done = true }
            wait { done }
        }
        save()
        check(onDisk(file.fileURL) == model.project, "pictures are saved with the sketch")
        model.tool = .pen
        canvas.goToStart()
        write(canvas, "2", at: SIMD2(Float(canvas.visibleArea.minX) + 100, Float(canvas.visibleArea.minY) + 100), height: 90)
        save()
        check(file.savedWithoutRewritingPictures && onDisk(file.fileURL) == model.project, "and not written again when only the ink has changed")
        let copy = model.project, url = file.fileURL!
        library.open(video.fileURL!, in: controller)
        settle(0.2)
        file.close()
        settle(0.2)
        library.open(url, in: controller)
        wait { controller.model.isSketch }
        check(controller.model !== model && controller.model.project == copy, "after closing and opening, all is as it was")

        checkSheets(controller, window)
    }

    /// A PDF as a sketch of its own, written on and exported.
    func checkSheets(_ controller: EditorWindowController, _ window: NSWindow) {
        let library = LibraryModel.shared, source = problemSheet(pages: 3)
        Preferences.shared.useAsTemplate({ var p = Project(kind: .sketch); p.setBackdrop(.board, custom: nil); return p }())
        library.createSketch(fromPDF: source, in: controller)
        wait { controller.model.isPaged }
        settle(0.4)
        let model = controller.model, canvas = controller.canvas
        check(controller.document?.fileURL?.lastPathComponent == "Problem Sheet 3.sketchpad", "a PDF becomes a sketch of the same name")
        check(model.project.paper == .a4 && model.project.pages == 3 && model.project.pictures.allSatisfy(\.isLocked), "with a page for each of its pages")
        check(!model.project.hasDarkBackdrop && model.color.brightness < 0.5, "and ink that can be seen on it")
        press(window, "p", 35)
        write(canvas, "eip+1=0", at: SIMD2(160, 420), height: 90)
        press(window, "h", 4)
        model.color = InkColor(hex: 0xFFD65C)
        draw(canvas, [SIMD2(300, 262), SIMD2(900, 262)], flags: .shift)
        press(window, "p", 35)
        model.color = InkColor(hex: 0x15171A)
        wait { canvas.picturesAreReady && model.overview.isReady }
        check(model.overview.pages.count == 3 && model.overview.pages.allSatisfy { $0.image != nil }, "every page has its picture")
        screenshot(window, "45-sheet")
        canvas.setZoom(3)
        canvas.look(at: CGPoint(x: 100, y: 180))
        wait { canvas.picturesAreReady }
        screenshot(window, "46-close")
        Preferences.shared.flipsPages = true
        settle(0.2)
        canvas.goToPage(1)
        wait { canvas.picturesAreReady }
        screenshot(window, "47-one-page")
        Preferences.shared.flipsPages = false

        // Room for a long answer.
        model.insertPage(at: 1)
        check(model.project.pages == 4 && model.project.pictures.map { model.project.page(of: $0) } == [0, 2, 3], "pages move with what is on them")
        model.addPictures([source])
        wait { model.project.pictures.count == 6 }
        check(model.project.pages == 6 && model.project.pictures.suffix(3).map { model.project.page(of: $0) } == [1, 2, 3], "more pages start on the blank one you are on")

        var ok: Bool?
        let url = out.appendingPathComponent("sheet.pdf")
        model.writePDF(to: url) { ok = $0 }
        wait { ok != nil }
        let made = CGPDFDocument(url as CFURL)
        check(ok == true && made?.numberOfPages == 6, "and it exports as a PDF (\(((try? Data(contentsOf: url).count) ?? 0) / 1000) KB)")

        // A book of an unusual size, on pages of just that size.
        let book = problemSheet(pages: 2, size: CGSize(width: 500, height: 800))
        library.createSketch(fromPDF: book, in: controller)
        wait { controller.model !== model }
        settle(0.4)
        func fills(_ project: Project) -> Bool {
            guard let page = project.pageSize else { return false }
            return project.pictures.allSatisfy { abs($0.frame.minX) < 0.5 && abs($0.frame.width - CGFloat(page.x)) < 0.5 && abs($0.frame.height - CGFloat(page.y)) < 0.5 }
        }
        check(controller.model.project.paper == .custom && controller.model.project.pages == 2 && fills(controller.model.project), "the pages of a sketch from a PDF are exactly as large as those of the PDF")
        wait { controller.canvas.picturesAreReady && controller.model.overview.isReady }
        screenshot(window, "49-book")
        controller.model.binding(\.paper, "").wrappedValue = .a4
        check(!fills(controller.model.project), "another paper can be chosen")
        controller.model.binding(\.paper, "").wrappedValue = .custom
        check(fills(controller.model.project) && controller.model.isPaged, "and the PDF's own again")
        // The same in a blank sketch that has pages.
        library.create(.sketch, in: controller)
        wait { controller.model.project.pictures.isEmpty }
        settle(0.3)
        controller.model.binding(\.paper, "").wrappedValue = .letter
        controller.model.addPictures([book])
        wait { !controller.model.project.pictures.isEmpty }
        check(fills(controller.model.project) && controller.model.project.pages == 2, "adding it to a blank sketch with pages does the same")

        // On a page of fixed width.
        library.create(.sketch, in: controller)
        wait { controller.model.project.pictures.isEmpty }
        settle(0.3)
        controller.model.binding(\.paper, "").wrappedValue = .strip
        settle(0.2)
        check(controller.model.project.hasDarkBackdrop, "a dark sketch")
        controller.model.addPictures([source])
        wait { !controller.model.project.pictures.isEmpty }
        check(controller.model.project.pictures.allSatisfy { $0.frame.width == CGFloat(controller.model.project.stripWidth) }, "on an endless page, a PDF is as wide as the page")
        check(!controller.model.project.hasDarkBackdrop, "and turns blank dark paper white")
        wait { controller.canvas.picturesAreReady }
        screenshot(window, "48-strip")
        Preferences.shared.useAsTemplate(Project(kind: .sketch))
    }
}
#endif
