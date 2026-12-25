#if DEBUG
import AppKit
import FoolscapCore
import simd

/// Writing, quitting and coming back, and what older versions leave behind.
extension Harness {
    /// Runs steps one after another from the top of the run loop, exactly like events from a pen.
    func inTurn(_ steps: [(Double, () -> Void)]) {
        guard let (delay, step) = steps.first else { return }
        after(delay) { [self] in
            // The step itself runs while the app handles an event, as everything a person does.
            var monitor: Any?
            monitor = NSEvent.addLocalMonitorForEvents(matching: .applicationDefined) { event in
                monitor.map(NSEvent.removeMonitor)
                step()
                self.inTurn(Array(steps.dropFirst()))
                return nil
            }
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                              windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                NSApp.postEvent(event, atStart: false)
            }
        }
    }

    func save(report name: String) {
        report.append(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        try? report.joined(separator: "\n").write(to: out.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    /// Leaves ink behind in several ways, then quits like a person would. "reopen" checks what survived.
    func writeAndQuit() {
        NSDocumentController.shared.autosavingDelay = 0.6
        var video: URL?
        func stroke(_ y: Float) { front.map { draw($0.canvas, [SIMD2(300, y), SIMD2(700, y + 40)]) } }
        var strokes: Int { front?.model.project.clips.flatMap(\.strokes).count ?? -1 }
        inTurn([
            (0.1, { LibraryModel.shared.openMostRecent() }),
            (0.6, {
                self.check(self.front?.model.isSketch == false && strokes == 0, "with an empty library, the app opens a new video")
                video = self.front?.model.fileURL
                stroke(200)
            }),
            (0.1, { stroke(300) }),
            (0.1, {
                self.check(strokes == 2 && self.front?.model.undoManager?.groupingLevel == 0, "each stroke is an undo step of its own")
                self.front?.model.undoManager?.undo()
            }),
            (0.1, {
                self.check(strokes == 1, "undo takes back one stroke")
                // An edit and a switch in the same instant.
                stroke(400)
                LibraryModel.shared.create(.sketch, in: self.front)
            }),
            (1.0, {
                let begun = Date()
                self.wait { self.onDisk(video)?.clips.flatMap(\.strokes).count == 2 }
                self.check(self.onDisk(video)?.clips.flatMap(\.strokes).count == 2,
                           "switching files saves the one you leave (within \(String(format: "%.1f", 1 + Date().timeIntervalSince(begun))) s)")
                self.check(self.front?.model.isSketch == true, "and shows the other")
                stroke(200)
            }),
            (0.1, {
                self.front?.model.shape = .arrow
                self.front?.model.tool = .shape
                self.front?.model.pen.lineStyle = .dashed
                self.front.map { self.draw($0.canvas, [SIMD2(300, 400), SIMD2(700, 420)]) }
            }),
            (0.1, {
                self.check(strokes == 3, "a dashed arrow has a separate head")
                self.front?.model.undoManager?.undo()
            }),
            (0.1, {
                self.check(strokes == 1, "and undoes in one step")
                self.front?.model.pen.lineStyle = .solid
                self.front?.model.tool = .pen
            }),
            (1.8, {
                self.check(self.onDisk(self.front?.model.fileURL)?.clips.flatMap(\.strokes).count == 1, "a sketch saves itself while you work")
                self.front?.model.addPictures([self.plot("plot.png")])
            }),
            (0.4, {
                self.check(self.front?.model.project.pictures.count == 1, "a picture is added")
                self.front?.model.undoManager?.undo()
            }),
            (0.1, {
                self.check(self.front?.model.project.pictures.isEmpty == true && strokes == 1, "undo takes only the picture away")
                self.front?.model.undoManager?.redo()
            }),
            (0.1, {
                self.check(self.front?.model.project.pictures.count == 1, "and redo brings it back")
                self.front?.model.tool = .pen
                self.save(report: "quit.txt")
                self.front?.canvas.scroll(by: CGPoint(x: 0, y: -700))
                // Outside any event this time, and quitting before it can have been saved.
                self.after(0.05) {
                    stroke(1500)
                    self.after(0.05) { NSApp.terminate(nil) }
                }
            }),
        ])
    }

    func checkReopened() {
        report = ((try? String(contentsOf: out.appendingPathComponent("quit.txt"), encoding: .utf8)) ?? "FAIL  no report from before quitting")
            .components(separatedBy: "\n").filter { $0 != "ALL PASSED" }
        failures = report.filter { $0.contains("FAIL") }.count
        inTurn([
            (0.2, { if self.front == nil { LibraryModel.shared.openMostRecent() } }),
            (0.8, {
                let model = self.front?.model
                self.check(model?.isSketch == true && model?.fileURL?.lastPathComponent == "Sketch.sketchpad", "the app comes back to the file you had open")
                self.check(model?.project.pictures.count == 1, "and the picture in it")
                self.check(model?.activeClip.strokes.count == 2, "with the stroke written just before quitting (\(model?.activeClip.strokes.count ?? -1) of 2)")
                // On a busy computer the window takes a moment to lay itself out.
                self.wait { (self.front?.canvas.bounds.width ?? 0) > 200 }
                let place = model?.fileURL.flatMap { Preferences.shared.place(of: $0.path) } ?? []
                let area = self.front?.canvas.visibleArea ?? .zero
                self.check(area.minY > 500, "scrolled to where you were (\(Int(area.minY)), remembered \(place.map { Int($0) }), window \(Int(area.width)) x \(Int(area.height)))")
                self.check(LibraryModel.shared.items.map(\.name).sorted() == ["Sketch", "Video"], "and both files are listed")
                self.finish()
            }),
        ])
    }

    func leaveDraft() {
        NSDocumentController.shared.documents.forEach(discard)
        let fixture = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FOOLSCAP_FIXTURE"] ?? "")
        guard let project = onDisk(fixture), let document = ProjectDocument.untitledForTesting() else { exit(2) }
        document.model.load(project)
        document.updateChangeCount(.changeDone)
        var saved: Bool?
        document.autosave(withDelegate: nil, didAutosave: nil, contextInfo: nil)
        wait(3) { document.autosavedContentsFileURL != nil }
        saved = document.autosavedContentsFileURL != nil
        print(saved == true ? "left a draft at \(document.autosavedContentsFileURL!.lastPathComponent)" : "no draft")
        settle(0.5)
        exit(saved == true ? 0 : 3)  // As if the app had been quit, leaving its draft behind.
    }

    func checkUpgrade() {
        let library = LibraryModel.shared
        wait(8) { library.items.contains { $0.name.hasPrefix("Untitled") } }
        settle(0.5)
        let documents = NSDocumentController.shared.documents.compactMap { $0 as? ProjectDocument }
        note("reopened: " + documents.map { $0.fileURL?.lastPathComponent ?? "a draft without a file" }.joined(separator: ", "))
        check(documents.contains { $0.model.project.clips.first?.name == "Euler" }, "a draft from the first version reopens")
        let file = library.items.first { $0.name.hasPrefix("Untitled") }
        check(onDisk(file?.url)?.clips.first?.name == "Euler" && onDisk(file?.url)?.clips.flatMap(\.strokes).count == 3, "and is now a file in the library, complete")
        check(documents.allSatisfy { $0.autosavedContentsFileURL == nil || $0.autosavedContentsFileURL == $0.fileURL }, "with no draft left over")
        // Exactly what the first version wrote for its pen settings.
        let old = #"{"eraserRadius":20,"highlighterWidth":60,"pressureResponse":0.8,"smoothing":0.03,"width":11.5}"#
        let pen = try? JSONDecoder().decode(PenStyle.self, from: Data(old.utf8))
        check(pen?.width == 11.5 && pen?.eraserRadius == 20 && pen?.pressureResponse == 0.8 && pen?.nib == .round, "pen settings from the first version are kept")
        // A video with the ending of older versions is saved where it is, under the name it has.
        if let workspace = library.current?.url, let project = onDisk(URL(fileURLWithPath: ProcessInfo.processInfo.environment["FOOLSCAP_FIXTURE"] ?? "")) {
            let old = workspace.appendingPathComponent("Euler.sketchapp")
            _ = try? ProjectFile.write(project, to: old)
            var opened: ProjectDocument?
            library.open(old, in: front, then: { opened = $0 })
            wait { opened != nil }
            let before = project.clips.flatMap(\.strokes).count
            func strokes(_ url: URL) -> Int? { onDisk(url)?.clips.flatMap(\.strokes).count }
            if let front, opened != nil { draw(front.canvas, [SIMD2(300, 300), SIMD2(700, 340)]) }
            var isSaved = false
            opened?.autosave(withImplicitCancellability: false) { isSaved = $0 == nil }
            wait { isSaved && strokes(old) == before + 1 }
            check(strokes(old) == before + 1 && opened?.fileURL?.lastPathComponent == "Euler.sketchapp", "a video with the old ending opens, and is saved in place")
            // While it saves, macOS keeps the version before next to it for a moment.
            func names() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: workspace.path)) ?? []).filter { $0.hasPrefix("Euler") } }
            note("right after saving: " + names().joined(separator: ", "))
            wait { names() == ["Euler.sketchapp"] }
            settle(1)
            check(names() == ["Euler.sketchapp"], "without a second file next to it")
            check(opened?.fileType == ProjectDocument.typeName(for: .clips), "as a video like any other")
        }
        if let window = documents.first?.windowControllers.first?.window { screenshot(window, "upgrade") }
        finish()
    }
}
#endif
