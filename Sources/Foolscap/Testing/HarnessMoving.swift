#if DEBUG
import AppKit
import FoolscapCore

/// What macOS tells the places a file is dragged over.
private final class FakeDrag: NSObject, NSDraggingInfo {
    var draggingLocation = NSPoint.zero
    weak var draggingDestinationWindow: NSWindow?
    let draggingPasteboard = NSPasteboard(name: .init("local.foolscap.test.drag"))
    var draggingSourceOperationMask: NSDragOperation { .move }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { LibraryDrag.shared }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to point: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    func resetSpringLoading() {}
}

private extension NSRect { var middle: NSPoint { NSPoint(x: midX, y: midY) } }

/// Files that change places in the library, long names, and the width of the panel.
extension Harness {
    func checkMoving(_ video: ProjectDocument, _ controller: EditorWindowController, _ window: NSWindow) {
        let library = LibraryModel.shared, drag = LibraryDrag.shared, preferences = Preferences.shared
        readTheWindow()
        var carried: [URL] = []
        LibraryDrag.carry = { _, item, _ in carried += [(item.item as? NSURL) as URL?].compactMap { $0 } }
        func names() -> [String] { library.items.map(\.name) }
        func row(_ name: String) -> NSRect { find(name + ", ", role: .button, in: window)?.frame ?? .zero }

        /// Takes a file by its row, holds it over some places and drops it at the last one.
        func carry(_ name: String, over places: [() -> NSPoint], drop: Bool = true) -> Bool {
            let start = row(name).middle
            mouse(.leftMouseDown, at: start, in: window)
            mouse(.leftMouseDragged, at: NSPoint(x: start.x + 2, y: start.y), in: window)
            guard drag.item == nil else { check(false, "a click that shakes a little is no drag"); return false }
            mouse(.leftMouseDragged, at: NSPoint(x: start.x + 9, y: start.y - 9), in: window)
            settle(0.1)
            guard drag.item?.name == name else { return false }
            let info = FakeDrag()
            var last: NSView?, done = false
            for (i, place) in places.enumerated() {
                info.draggingLocation = place()
                var view = window.contentView.flatMap { $0.hitTest($0.superview?.convert(info.draggingLocation, from: nil) ?? .zero) }
                while let v = view, v.registeredDraggedTypes.isEmpty { view = v.superview }
                if view !== last { last?.draggingExited(info) }
                let answer = view === last ? view?.draggingUpdated(info) : view?.draggingEntered(info)
                last = view
                settle(0.1)
                if i == places.count - 1, drop, let view, answer == .move { done = view.performDragOperation(info) }
            }
            if !done { last?.draggingExited(info) }
            drag.end()
            mouse(.leftMouseUp, at: start, in: window)
            settle(0.3)
            return done
        }
        func upper(_ name: String) -> () -> NSPoint { { let r = row(name); return NSPoint(x: r.midX, y: r.maxY - 6) } }
        func lower(_ name: String) -> () -> NSPoint { { let r = row(name); return NSPoint(x: r.midX, y: r.minY + 6) } }
        func onto(_ title: String) -> () -> NSPoint { { self.find(title, in: window)?.center ?? .zero } }

        library.adopt(video)
        wait { video.fileURL != nil }
        library.createWorkspace("Topology", in: controller)
        library.createWorkspace("Analysis", in: controller)
        library.select(library.workspaces[0])
        for name in ["Alpha", "Beta", "Gamma"] {
            library.create(.sketch, in: controller, name: name)
            wait { controller.model.fileURL?.lastPathComponent == name + ".sketchpad" }
            settle(0.05)
        }
        draw(controller.canvas, [SIMD2(100, 100), SIMD2(400, 160)])
        let start = names()
        check(start.prefix(3) == ["Gamma", "Beta", "Alpha"] && !library.isArranged, "newest first \(start)")

        // Within the list.
        check(carry("Alpha", over: [lower("Beta"), upper("Gamma")]), "a file can be dragged in the list")
        check(names().prefix(3) == ["Alpha", "Gamma", "Beta"] && library.isArranged, "and goes where it is dropped \(names())")
        check(carried.first?.lastPathComponent == "Alpha.sketchpad", "other apps would get the file")
        check(controller.model.fileURL?.lastPathComponent == "Gamma.sketchpad", "dragging doesn't open it")
        check(carry("Alpha", over: [{ NSPoint(x: row("Beta").midX, y: row(start.last!).minY - 14) }]),
              "below the last one is a place, too")
        check(names().last == "Alpha", "at the end \(names())")
        _ = carry("Alpha", over: [upper("Gamma"), lower("Beta")], drop: false)
        check(names().last == "Alpha" && drag.target == nil, "letting go somewhere else changes nothing")
        if let gamma = library.items.first(where: { $0.name == "Gamma" }) { library.rename(gamma, to: "Delta", in: controller) }
        wait { names().contains("Delta") }
        settle(0.2)
        check(names().firstIndex(of: "Delta") == 0, "a renamed file keeps its place \(names())")
        check(choose(["Move Down"], at: row("Delta").middle, in: window, right: true) != nil && names().prefix(2) == ["Beta", "Delta"], "the menu moves it as well \(names())")

        // Sorted in another way for a while.
        library.sort(by: .name)
        check(!library.isArranged && names().prefix(3) == ["Alpha", "Beta", "Delta"], "the list can be sorted again \(names())")
        library.sort(by: nil)
        check(library.isArranged && names().prefix(2) == ["Beta", "Delta"], "and go back to its own order \(names())")

        // To another workspace, with a stroke that isn't saved yet.
        draw(controller.canvas, [SIMD2(100, 300), SIMD2(400, 360)])
        let sketch = controller.document as? ProjectDocument
        mouse(.leftMouseDown, at: row("Delta").middle, in: window)
        mouse(.leftMouseDragged, at: NSPoint(x: row("Delta").midX, y: row("Delta").midY - 20), in: window)
        settle(0.3)
        check(find("Topology", in: window) != nil && find("Analysis", in: window) != nil && find("New Workspace…", in: window) != nil, "while dragging, the other workspaces are there")
        drag.target = .gap(2)
        screenshot(window, "70-dragging")
        drag.end()
        mouse(.leftMouseUp, at: row("Delta").middle, in: window)
        settle(0.2)
        check(find("Topology", in: window) == nil, "and gone afterwards")
        check(carry("Delta", over: [lower("Beta"), onto("Topology")]), "a file can be dropped on a workspace")
        let topology = library.workspaces.first { $0.name == "Topology" }!
        wait { sketch?.fileURL?.path.contains("/Topology/") == true && !names().contains("Delta") }
        settle(0.3)
        check(!names().contains("Delta") && library.library.items(in: topology.url).map(\.name) == ["Delta"], "and is there then")
        check(onDisk(sketch?.fileURL)?.clips[0].strokes.count == 2, "with everything in it")
        draw(controller.canvas, [SIMD2(100, 500), SIMD2(400, 560)])
        var saved = false
        sketch?.autosave(withImplicitCancellability: false) { _ in saved = true }
        wait { saved }
        check(library.library.items(in: topology.url).count == 1 && onDisk(topology.url.appendingPathComponent("Delta.sketchpad"))?.clips[0].strokes.count == 3, "where it goes on saving")

        // From a search.
        library.query = "delta"
        settle(0.3)
        check(names() == ["Delta"] && !library.canArrange, "a search has no order to change")
        check(carry("Delta", over: [onto("Analysis")]), "but its files can go to a workspace")
        wait { sketch?.fileURL?.path.contains("/Analysis/") == true }
        check(sketch?.fileURL?.path.contains("/Analysis/") == true, "that was picked")
        library.query = ""
        settle(0.2)

        // To a new one.
        check(carry("Beta", over: [onto("New Workspace…")]), "or to a new one")
        answer("Create", typing: "Knots", in: window)
        wait { library.current?.name == "Knots" && names() == ["Beta"] }
        check(library.current?.name == "Knots" && names() == ["Beta"], "which is named first \(library.current?.name ?? "") \(names())")

        // Names and width.
        let title = "Lecture 12 – Fundamental groups and covering spaces"
        library.create(.sketch, in: controller, name: title)
        wait { names().count == 2 }
        settle(0.5)
        let short = row("Beta"), long = row(title)
        check(long.height > short.height + 5 && long.height < 75, "a long name gets more lines (\(short.height), \(long.height))")
        screenshot(window, "71-long-name")
        func pull(from x: CGFloat, by distance: CGFloat) {
            let y = row("Beta").minY - 30
            mouse(.leftMouseDown, at: NSPoint(x: x, y: y), in: window)
            for i in 1...10 { mouse(.leftMouseDragged, at: NSPoint(x: x + distance * CGFloat(i) / 10, y: y), in: window); settle(0.01) }
            mouse(.leftMouseUp, at: NSPoint(x: x + distance, y: y), in: window)
            settle(0.3)
        }
        let usual = preferences.libraryWidth
        pull(from: usual - 3, by: 110)
        check(preferences.libraryWidth == usual + 110 && row("Beta").width > short.width + 100, "the panel can be pulled wider (\(preferences.libraryWidth))")
        screenshot(window, "72-wide")
        pull(from: usual + 107, by: 900)
        check(preferences.libraryWidth == Preferences.libraryWidths.upperBound, "but not over everything (\(preferences.libraryWidth))")
        let size = window.contentLayoutRect.size
        window.setContentSize(NSSize(width: 900, height: 600))
        settle(0.4)
        check(row("Beta").maxX < 216, "a small window keeps room for the canvas (\(row("Beta").maxX))")
        screenshot(window, "73-small")
        window.setContentSize(size)
        settle(0.3)
        click(at: NSPoint(x: preferences.libraryWidth - 3, y: row("Beta").minY - 30), in: window, clicks: 2)
        check(preferences.libraryWidth == Preferences.usualLibraryWidth, "a double click brings back the usual width")
        check(tap("Beta, ", in: window) && { wait { controller.model.fileURL?.lastPathComponent == "Beta.sketchpad" }; return controller.model.fileURL?.lastPathComponent == "Beta.sketchpad" }(), "a click still opens a file")
    }
}
#endif
