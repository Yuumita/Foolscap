#if DEBUG
import AppKit
import FoolscapCore
import simd

/// Timings. They only mean something with the computer to itself.
extension Harness {
    /// How writing holds up, in a small clip and in an absurdly full one.
    func measureSpeed(_ document: ProjectDocument, _ controller: EditorWindowController, _ window: NSWindow) {
        let model = document.model, canvas = controller.canvas
        func milliseconds(_ body: () -> Void) -> Double {
            let start = DispatchTime.now().uptimeNanoseconds
            body()
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        }
        func summary(_ values: [Double]) -> String {
            let sorted = values.sorted()
            return String(format: "%.2f ms typical, %.2f ms worst", sorted[sorted.count / 2], sorted.last!)
        }
        func measure(_ title: String, rounds: Int = 30) {
            var commits: [Double] = [], redraws: [Double] = [], moves: [Double] = []
            for i in 0..<rounds {
                let x = 300 + Float(i % 50) * 20
                canvas.mouseDown(with: event(canvas, SIMD2(x, 500), 0.4))
                for k in 1...20 {
                    clock += 0.005
                    let e = event(canvas, SIMD2(x + Float(k) * 3, 500 + Float(k) * 3), 0.5)
                    moves.append(milliseconds { canvas.mouseDragged(with: e) })
                }
                let up = event(canvas, SIMD2(x + 60, 560), 0)
                commits.append(milliseconds { canvas.mouseUp(with: up) })
                // The interface catching up: strip, stroke lane, status.
                redraws.append(milliseconds { window.contentView?.layoutSubtreeIfNeeded(); CATransaction.flush() })
                settle(0.03)
            }
            note("\(title), \(model.activeClip.strokes.count) strokes in the clip:")
            note("  pen sample: " + summary(moves))
            note("  finishing a stroke: " + summary(commits))
            note("  updating the interface: " + summary(redraws))
        }

        measure("small clip")
        model.showsInspector = false
        settle(0.3)
        measure("small clip, settings hidden")
        model.showsInspector = true
        let sources = model.project.clips.flatMap(\.strokes)
        model.change("Fill") { project, _ in
            let copies = (0..<1500).map { i in
                sources[i % sources.count].transformed(InkTransform(scale: 0.3, offset: SIMD2(Float(i % 50) * 30, Float(i / 50) * 28)))
            }
            project.updateClip(model.activeClipID) { $0.strokes += copies }
        }
        settle(0.5)
        measure("full clip")

        // Years of notes in one endless sketch.
        var frames: [Double] = []
        LibraryModel.shared.create(.sketch, in: controller)
        settle(0.4)
        let sketch = controller.model
        sketch.change("Fill") { project, _ in
            project.updateClip(sketch.activeClipID) {
                $0.strokes = (0..<12_000).map { i in
                    sources[i % sources.count].transformed(InkTransform(scale: 0.4, offset: SIMD2(Float(i % 24) * 60, Float(i / 24) * 90)))
                }
            }
        }
        controller.canvas.goToStart()
        settle(1)
        note("endless sketch, \(sketch.activeClip.strokes.count) strokes, \(Int(sketch.activeClip.strokes.last!.bounds.maxY)) units long:")
        func timeFrames(_ title: String, _ move: () -> Void) {
            frames = []
            for _ in 0..<40 {
                move()
                frames.append(milliseconds { controller.canvas.drawForTiming() })
                settle(0.012)
            }
            let worst = frames.indices.max { frames[$0] < frames[$1] }!
            note("  \(title): " + summary(frames) + " (frame \(worst))")
        }
        func timeStrokes(_ title: String) {
            var commits: [Double] = [], moves: [Double] = []
            for i in 0..<20 {
                let y = 300 + Float(i) * 12
                controller.canvas.mouseDown(with: event(controller.canvas, SIMD2(300, y), 0.4))
                for k in 1...20 {
                    clock += 0.005
                    let e = event(controller.canvas, SIMD2(300 + Float(k) * 6, y), 0.5)
                    moves.append(milliseconds { controller.canvas.mouseDragged(with: e) })
                }
                let up = event(controller.canvas, SIMD2(420, y), 0)
                commits.append(milliseconds { controller.canvas.mouseUp(with: up); window.contentView?.layoutSubtreeIfNeeded(); CATransaction.flush() })
                settle(0.02)
            }
            note("  pen sample\(title): " + summary(moves))
            note("  finishing a stroke\(title), interface included: " + summary(commits))
        }
        timeFrames("scrolling") { controller.canvas.scroll(by: CGPoint(x: 0, y: -90)) }
        controller.canvas.zoomToFit()
        timeFrames("everything in view") { controller.canvas.scroll(by: CGPoint(x: 1, y: 0)) }
        // The same notes on pages: a page put in at the front moves every stroke there is.
        sketch.binding(\.paper, "").wrappedValue = .a4
        settle(0.5)
        note(String(format: "  inserting a page before %d others: %.1f ms", sketch.project.pages, milliseconds { sketch.insertPage(at: 0) }))
        let refresh = Date()
        settle(0.25)
        wait(20) { sketch.overview.isReady }
        note(String(format: "  pictures of all pages: %.2f s", Date().timeIntervalSince(refresh)))
        controller.canvas.goToStart()
        timeStrokes(" on pages")
        sketch.binding(\.paper, "").wrappedValue = .strip
        settle(0.5)
        controller.canvas.goToStart()
        timeFrames("scrolling an endless page, map included") { controller.canvas.scroll(by: CGPoint(x: 0, y: -90)) }
        controller.canvas.goToStart()
        timeStrokes("")
        let document = controller.document as! ProjectDocument
        var saved = false
        let blocked = milliseconds { document.autosave(withImplicitCancellability: false) { _ in saved = true } }
        let start = Date()
        wait(20) { saved }
        note(String(format: "  saving: holds up writing for %.1f ms, done after %.2f s", blocked, Date().timeIntervalSince(start)))
        if let url = document.fileURL {
            note("  file: \(((try? Data(contentsOf: url).count) ?? 0) / 1_000_000) MB")
            var ok = false
            let begun = Date()
            sketch.writePDF(to: out.appendingPathComponent("long.pdf")) { ok = $0 }
            wait(30) { ok }
            note(String(format: "  PDF: %.2f s, %d KB", Date().timeIntervalSince(begun),
                        ((try? Data(contentsOf: out.appendingPathComponent("long.pdf")).count) ?? 0) / 1000))
        }

        // The same on top of a whole scanned book.
        let book = problemSheet(pages: 300, noise: 320)
        let size = ((try? Data(contentsOf: book).count) ?? 0) / 1_000_000
        var begun = Date()
        sketch.addPictures([book])
        wait(20) { !sketch.project.pictures.isEmpty }
        note(String(format: "with a book of %d pages and %d MB, added in %.2f s:", sketch.project.pictures.count, size, Date().timeIntervalSince(begun)))
        begun = Date()
        wait(20) { controller.canvas.picturesAreReady }
        note(String(format: "  first page sharp after %.2f s", Date().timeIntervalSince(begun)))
        timeFrames("scrolling it") { controller.canvas.scroll(by: CGPoint(x: 0, y: -90)) }
        settle(0.5)
        timeStrokes(" on it")
        for name in ["first save", "saving again"] {
            sketch.commit(sketch.activeClip.strokes[0].transformed(InkTransform(offset: SIMD2(3, 3))))
            saved = false
            begun = Date()
            let blocked = milliseconds { document.autosave(withImplicitCancellability: false) { _ in saved = true } }
            wait(20) { saved }
            note(String(format: "  %@: holds up writing for %.1f ms, done after %.2f s%@", name, blocked, Date().timeIntervalSince(begun),
                        document.savedWithoutRewritingPictures ? ", without writing the book again" : ""))
        }
        check(document.savedWithoutRewritingPictures, "saving leaves the book alone")
    }
}
#endif
