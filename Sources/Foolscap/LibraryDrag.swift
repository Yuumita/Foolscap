import AppKit
import FoolscapCore
import SwiftUI

/// A file being dragged from the library: to another place in the list, to another workspace, or out to another app.
/// One for the whole app, because the list shows up in every window.
final class LibraryDrag: NSObject, ObservableObject, NSDraggingSource {
    static let shared = LibraryDrag()

    enum Target: Equatable {
        /// In front of the file with this number, or behind the last one.
        case gap(Int)
        case workspace(String)
        case newWorkspace
    }

    @Published private(set) var item: Library.Item?
    /// Where it would go if it was dropped now.
    @Published var target: Target?

    /// Replaced in tests, which have no mouse button to hold down.
    static var carry: (NSView, NSDraggingItem, NSEvent) -> Void = { $0.beginDraggingSession(with: [$1], event: $2, source: LibraryDrag.shared) }

    func begin(_ item: Library.Item, from view: NSView, with event: NSEvent) {
        // Another app would get the file as it is on the disk.
        LibraryModel.shared.bringUpToDate(item.url)
        let dragged = NSDraggingItem(pasteboardWriter: item.url as NSURL)
        let drawn = MainActor.assumeIsolated {
            let renderer = ImageRenderer(content: DraggedFile(item: item, image: LibraryModel.shared.thumbnails[item.id]?.image))
            renderer.scale = view.window?.backingScaleFactor ?? 2
            return renderer.nsImage
        }
        let image = drawn ?? NSWorkspace.shared.icon(forFile: item.url.path), p = view.convert(event.locationInWindow, from: nil)
        dragged.setDraggingFrame(NSRect(x: p.x - 20, y: p.y - image.size.height / 2, width: image.size.width, height: image.size.height), contents: image)
        self.item = item
        Self.carry(view, dragged, event)
    }

    func end() {
        item = nil
        target = nil
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Other apps only ever get a copy, so nothing leaves the library by accident.
        context == .withinApplication ? .move : .copy
    }

    // ⌘ or ⌥ would ask for something else than a move, and nothing would take the file.
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) { end() }

    fileprivate func drop(in window: EditorWindowController?) -> Bool {
        guard let item, let target else { return false }
        let library = LibraryModel.shared
        end()
        switch target {
        case .gap(let gap): library.place(item, at: gap)
        case .workspace(let id):
            guard let workspace = library.workspaces.first(where: { $0.id == id }) else { return false }
            library.move(item.url, to: workspace, in: window)
        case .newWorkspace:
            // Once the drag is over.
            DispatchQueue.main.async { WorkspacePrompt.create(moving: item.url, in: window) }
        }
        return true
    }
}

/// What hangs on the pointer.
private struct DraggedFile: View {
    let item: Library.Item
    let image: CGImage?

    var body: some View {
        HStack(spacing: 6) {
            if let image { Image(decorative: image, scale: 4).clipShape(.rect(cornerRadius: 3)) }
            else { Image(systemName: item.kind == .sketch ? "scribble.variable" : "film") }
            Text(item.name).lineLimit(1).truncationMode(.middle)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: 220)
        .fixedSize()
        .background(Theme.panel, in: .rect(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.outline))
    }
}

/// Somewhere a file from the library can be dropped.
class LibraryDropView: NSView {
    /// What a drop here means, given how far down it is, from 0 to 1.
    var target: ((CGFloat) -> LibraryDrag.Target?)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override var isFlipped: Bool { true }
    private var editor: EditorWindowController? { window?.windowController as? EditorWindowController }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let drag = LibraryDrag.shared
        guard drag.item != nil else { return [] }
        scrollAlong(sender.draggingLocation)
        let next = target?(convert(sender.draggingLocation, from: nil).y / max(1, bounds.height))
        if next != drag.target { drag.target = next }
        return next == nil ? [] : .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { LibraryDrag.shared.target = nil }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { LibraryDrag.shared.drop(in: editor) }

    /// Goes on through a long list while the file is held at its edge. This is called again and again, also if the mouse rests.
    private func scrollAlong(_ location: NSPoint) {
        guard let scroll = enclosingScrollView, let content = scroll.documentView else { return }
        let area = scroll.convert(scroll.bounds, to: nil), clip = scroll.contentView
        let step: CGFloat = location.y > area.maxY - 24 ? -7 : location.y < area.minY + 24 ? 7 : 0
        let most = max(0, content.frame.height - clip.bounds.height)
        let y = min(most, max(0, clip.bounds.origin.y + (content.isFlipped ? step : -step)))
        guard step != 0, y != clip.bounds.origin.y else { return }
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
        scroll.reflectScrolledClipView(clip)
    }
}

/// An invisible place to drop a file, behind or on top of something visible.
struct LibraryDropArea: NSViewRepresentable {
    let target: (CGFloat) -> LibraryDrag.Target?
    func makeNSView(context: Context) -> LibraryDropView { LibraryDropView() }
    func updateNSView(_ view: LibraryDropView, context: Context) { view.target = target }
}

/// Click, ⌘-click, double-click, right-click and drag, without the delay SwiftUI adds to tell them apart.
struct RowHandle: NSViewRepresentable {
    let item: Library.Item
    /// They get the window that was clicked in. While it is about to show another file, the row doesn't know it.
    var onClick: (EditorWindowController?, _ inNewWindow: Bool) -> Void
    var onDoubleClick: (EditorWindowController?) -> Void
    var menu: (EditorWindowController?) -> NSMenu

    func makeNSView(context: Context) -> HandleView { HandleView() }
    func updateNSView(_ view: HandleView, context: Context) {
        view.actions = self
        let item = item
        view.target = { height in
            let library = LibraryModel.shared
            guard library.canArrange, let i = library.items.firstIndex(where: { $0.id == item.id }) else { return nil }
            return .gap(height < 0.5 ? i : i + 1)
        }
    }

    final class HandleView: LibraryDropView {
        fileprivate var actions: RowHandle?
        private var pressed: NSEvent?
        private var editor: EditorWindowController? { window?.windowController as? EditorWindowController }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            pressed = event.clickCount == 2 ? nil : event
            if event.clickCount == 2 { actions?.onDoubleClick(editor) }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = pressed, let actions,
                hypot(event.locationInWindow.x - start.locationInWindow.x, event.locationInWindow.y - start.locationInWindow.y) > 4 else { return }
            pressed = nil
            LibraryDrag.shared.begin(actions.item, from: self, with: event)
        }

        // Only now is it clear that this isn't a drag.
        override func mouseUp(with event: NSEvent) {
            guard let start = pressed else { return }
            pressed = nil
            actions?.onClick(editor, start.modifierFlags.contains(.command))
        }

        override func menu(for event: NSEvent) -> NSMenu? { actions?.menu(editor) }
    }
}

/// The other workspaces, below the list for as long as a file is being dragged.
struct WorkspaceTargets: View {
    @ObservedObject var library: LibraryModel
    @ObservedObject private var drag = LibraryDrag.shared

    init(library: LibraryModel) { self.library = library }

    var body: some View {
        if let item = drag.item {
            let others = library.others(than: item.url)
            VStack(alignment: .leading, spacing: 2) {
                Text("Move to").font(Theme.small).foregroundStyle(Theme.secondary).padding(.horizontal, 6).padding(.bottom, 2)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(others) { workspace in
                            row(.workspace(workspace.id), library.title(of: workspace)) { Circle().fill(Theme.tint(workspace.tint)).frame(width: 9, height: 9) }
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .frame(height: min(CGFloat(others.count), 6.5) * 32)
                row(.newWorkspace, "New Workspace…") { Image(systemName: "plus").font(.system(size: 10, weight: .semibold)) }
            }
            .padding(8)
            .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        }
    }

    private func row(_ target: LibraryDrag.Target, _ title: String, @ViewBuilder icon: () -> some View) -> some View {
        let isHere = drag.target == target
        return HStack(spacing: 8) {
            icon().frame(width: 12)
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .foregroundStyle(isHere ? Theme.onAccent : Theme.text)
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(isHere ? Theme.accent : Theme.raised, in: .rect(cornerRadius: 7))
        .overlay(LibraryDropArea { _ in target })
        .accessibilityElement(children: .combine)
    }
}
