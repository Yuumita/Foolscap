#if DEBUG
import AppKit
import FoolscapCore
import simd

/// Does the same things over and over, and looks at what stays behind.
@MainActor
extension Harness {
    private final class Watched {
        weak var object: AnyObject?
        let what: String
        init(_ object: AnyObject, _ what: String) { (self.object, self.what) = (object, what) }
    }

    /// In MB, as Activity Monitor shows it, graphics included.
    private func footprint() -> Double {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    /// What the app has asked for and not given back.
    private func heapInUse() -> Double {
        var statistics = malloc_statistics_t()
        malloc_zone_statistics(nil, &statistics)
        return Double(statistics.size_in_use) / 1_048_576
    }

    private func rest(_ seconds: Double = 0.1) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
    private func until(_ limit: Double, _ done: () -> Bool) async {
        let end = Date().addingTimeInterval(limit)
        while !done(), Date() < end { await rest(0.02) }
    }

    /// Asks the system's own tool, which finds what nothing refers to any more, or who refers to something.
    private func leaks(_ arguments: [String]) async -> String {
        let leaks = Process(), pipe = Pipe()
        leaks.executableURL = URL(fileURLWithPath: "/usr/bin/leaks")
        leaks.arguments = arguments + ["\(ProcessInfo.processInfo.processIdentifier)"]
        leaks.standardOutput = pipe
        leaks.standardError = pipe
        try? leaks.run()
        return String(decoding: await Task.detached { pipe.fileHandleForReading.readDataToEndOfFile() }.value, as: UTF8.self)
    }

    private func findLeaks() async {
        let text = await leaks([])
        try? text.write(to: out.appendingPathComponent("leaks.txt"), atomically: true, encoding: .utf8)
        note(text.split(separator: "\n").first { $0.contains("leaks for") }.map(String.init) ?? "no answer from leaks")
    }

    func checkMemory(_ video: ProjectDocument, _ controller: EditorWindowController, _ window: NSWindow, session: Bool) async {
        let library = LibraryModel.shared, device = EditorModel.sharedRenderer!.device
        library.discardFile = { url, done in done(Result { try FileManager.default.removeItem(at: url) }.problem) }
        var watched: [Watched] = []
        func watch(_ controller: EditorWindowController, _ n: String) {
            watched += [Watched(controller.model, "model \(n)"), Watched(controller.canvas, "canvas \(n)"), Watched(controller.document as AnyObject, "document \(n)")]
        }
        func watchWindow(_ controller: EditorWindowController, _ n: String) {
            watch(controller, n)
            watched += [Watched(controller, "controller \(n)"), Watched(controller.window!, "window \(n)"), Watched(controller.window!.contentView!, "views \(n)")]
        }
        func alive(_ kind: String = "") -> [String] { watched.filter { $0.object != nil && $0.what.hasPrefix(kind) }.map(\.what) }
        var last = (0.0, 0.0)
        func measure(_ what: String) async {
            await rest(0.4)
            let now = (footprint(), Double(device.currentAllocatedSize) / 1_048_576)
            note(String(format: "%@: %.0f MB (%+.1f), of that graphics %.0f MB (%+.1f)", what, now.0, now.0 - last.0, now.1, now.1 - last.1))
            last = now
        }
        func scribble(_ canvas: CanvasView, _ n: Int) {
            for i in 0..<n {
                let x = Float(100 + (i % 40) * 22), y = Float(150 + (i / 40 % 30) * 24)
                draw(canvas, [SIMD2(x, y), SIMD2(x + 9, y + 14), SIMD2(x + 17, y + 2)])
            }
        }

        /// AppKit keeps the last event, and with it the window it was in, until there is another one.
        func moveOn() async {
            for _ in 0..<2 {
                if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, subtype: 0, data1: 0, data2: 0) {
                    NSApp.postEvent(event, atStart: false)
                }
                await rest(0.1)
            }
        }
        func trace(_ name: String) async {
            for left in watched {
                guard let object = left.object else { continue }
                let address = String(UInt(bitPattern: Unmanaged.passUnretained(object).toOpaque()), radix: 16)
                try? await leaks(["--trace=0x" + address]).write(to: out.appendingPathComponent("held \(name) \(left.what).txt"), atomically: true, encoding: .utf8)
            }
        }
        if session { return await checkLongSession(controller, measure, scribble) }

        // One file after the other in the same window, some with a picture and a PDF.
        var urls: [URL] = []
        for i in 0..<10 {
            urls.append(library.create(i % 3 == 0 ? .clips : .sketch, in: controller)!)
            await until(3) { controller.model.fileURL == urls.last }
            scribble(controller.canvas, 30)
            if i % 3 == 1 { controller.model.addPictures([plot("plot.png", photo: true)]) }
            watch(controller, "\(i)")
            await rest(0.15)
        }
        await until(4) { alive("document").count <= 7 && alive("canvas").count <= 1 }
        check(alive("document").count <= 7 && alive("model").count <= 7, "only the latest files stay open (\(alive("document")), \(alive("model")))")
        check(alive("canvas").count <= 1, "and one canvas (\(alive("canvas")))")
        await measure("after 10 files")
        for round in 0..<3 {
            for url in urls {
                library.open(url, in: controller)
                await until(3) { controller.model.fileURL == url }
                watch(controller, "again \(round)")
                await rest(0.03)
            }
            await measure("all of them once more")
        }
        // How much the whole app takes up swings by a hundred MB, as macOS gives memory back when it likes. What
        // is in use says more, and the least of several rounds says most: a leak lifts even that.
        var inUse: [Double] = []
        for _ in 0..<12 {
            for url in urls {
                library.open(url, in: controller)
                await until(3) { controller.model.fileURL == url }
                await rest(0.02)
            }
            await rest(0.4)
            inUse.append(heapInUse())
        }
        await measure("and twelve times more")
        let rise = inUse.suffix(6).min()! - inUse.prefix(6).min()!
        note("in use after each round: " + inUse.map { String(format: "%.1f", $0) }.joined(separator: " ") + " MB")
        check(rise < 2, "switching files doesn't add up (\(String(format: "%+.2f", rise)) MB in 60 switches)")
        await until(4) { alive("document").count <= 7 && alive("canvas").count <= 1 }
        check(alive("document").count <= 7 && alive("canvas").count <= 1, "and still nothing stays behind (\(alive("document").count), \(alive("canvas").count))")
        watched = []

        // Windows of their own.
        for round in 0..<4 {
            for url in urls.prefix(3) where url != controller.model.fileURL {
                library.open(url, in: nil)
                await until(3) { NSDocumentController.shared.documents.contains { $0.fileURL == url && !$0.windowControllers.isEmpty } }
                guard let other = NSDocumentController.shared.documents.first(where: { $0.fileURL == url })?.windowControllers.first as? EditorWindowController else { continue }
                other.window?.setFrame(NSRect(x: 60, y: 60, width: 1000, height: 640), display: true)
                await rest(0.1)
                scribble(other.canvas, 5)
                watchWindow(other, "\(round)")
                other.window?.performClose(nil)
                await until(3) { other.window?.isVisible != true }
            }
            if round == 0 || round == 3 { await measure("windows opened and closed, round \(round + 1)") }
        }
        await moveOn()
        await until(4) { alive().isEmpty }
        check(alive().isEmpty, "closed windows are gone, with everything in them (\(alive()))")
        await trace("window")
        watched = []

        // Deleted while open.
        for i in 0..<4 {
            _ = library.create(.sketch, in: controller)
            await until(3) { controller.model.isBlank }
            controller.model.addPictures([plot("plot.png")])
            scribble(controller.canvas, 20)
            await rest(0.2)
            watch(controller, "deleted \(i)")
            let url = controller.model.fileURL!
            library.trash(url, in: controller)
            await until(3) { !FileManager.default.fileExists(atPath: url.path) }
        }
        await moveOn()
        await until(4) { alive().isEmpty }
        check(alive().isEmpty, "so are deleted files (\(alive()))")
        await trace("deleted")
        await findLeaks()
    }

    private func checkLongSession(_ controller: EditorWindowController, _ measure: (String) async -> Void, _ scribble: (CanvasView, Int) -> Void) async {
        let library = LibraryModel.shared
        let first = library.create(.clips, in: controller)!
        await until(3) { controller.model.fileURL == first }
        scribble(controller.canvas, 30)

        // A long session in one sketch: writing, erasing, undoing.
        _ = library.create(.sketch, in: controller)
        await until(3) { controller.model.isBlank }
        await measure("a new sketch")
        let start = footprint()
        for _ in 0..<4 {
            for _ in 0..<5 { scribble(controller.canvas, 100); await rest(0.01) }
            await measure("500 strokes more")
        }
        controller.model.selectAll()
        for _ in 0..<60 { controller.canvas.nudgeSelection(dx: 1, dy: 0); await rest(0.005) }
        await measure("2000 strokes moved 60 times")
        controller.model.deleteSelection()
        for _ in 0..<40 { controller.model.undoManager?.undo(); await rest(0.005) }
        await measure("undone")
        let place = controller.model.fileURL!
        library.open(first, in: controller)
        await until(3) { controller.model.fileURL == first }
        library.trash(place, in: controller)
        await until(3) { !FileManager.default.fileExists(atPath: place.path) }
        await measure("that sketch deleted")

        // Pictures that come and go, while scrolling and zooming.
        _ = library.create(.sketch, in: controller)
        await until(3) { controller.model.isBlank }
        for round in 0..<5 {
            controller.model.addPictures([plot("plot.png", photo: true), plot("plot2.png")])
            await until(3) { controller.model.project.pictures.count == 2 }
            for i in 0..<12 { controller.canvas.scroll(by: CGPoint(x: 0, y: i % 2 == 0 ? -300 : 300)); await rest(0.03) }
            for picture in controller.model.project.pictures { controller.model.select([picture.id]); controller.model.deleteSelection() }
            if round == 0 || round == 4 { await measure("pictures added and removed, round \(round + 1)") }
        }
        // Playing and exporting.
        library.open(first, in: controller)
        await until(3) { controller.model.fileURL == first }
        let model = controller.model
        model.useFolder(out.appendingPathComponent("clips"))
        for round in 0..<4 {
            model.export([model.activeClip])
            await until(12) { !model.isExporting }
            model.togglePlay(board: false)
            await rest(0.4)
            model.seek(nil)
            if round == 0 || round == 3 { await measure("exported and played, round \(round + 1)") }
        }
        await rest(1)
        await measure("at the end")
        check(footprint() - start < 120, "after all that, the app is about as big as before (\(Int(start)) to \(Int(footprint())) MB)")

        // Doing nothing, in a video and in a sketch.
        func cost() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        }
        for kind in ["video", "sketch"] {
            if kind == "sketch" {
                _ = library.create(.sketch, in: controller)
                await until(3) { controller.model.isSketch }
                scribble(controller.canvas, 100)
                // The list of files is read once more after two seconds of rest.
                await rest(3.5)
            }
            let before = cost()
            await rest(2)
            let share = (cost() - before) / 2 * 100
            check(share < 3, String(format: "an open %@ costs nothing while you do nothing (%.1f%% of one core)", kind, share))
        }
        await findLeaks()
    }
}
#endif
