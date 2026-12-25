import AppKit
import FoolscapCore
import SwiftUI

/// Transport and stroke lane on top, the strip of clips below.
struct TimelinePanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                PlayControls(model: model, transport: model.transport)
                FixedInk(model: model)
                StrokeLane(model: model, transport: model.transport)
                ZoomMenu(model: model)
                LengthField(model: model)
                ExportButton(model: model)
            }
            .padding(.horizontal, 12)
            .padding(.top, 9)
            .padding(.bottom, 7)
            ClipStrip(model: model)
        }
    }
}

private struct PlayControls: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var transport: Transport

    var body: some View {
        HStack(spacing: 2) {
            IconButton(symbol: "backward.end.fill", help: "Go to the start (Home)", size: 28) { model.seek(0) }
            IconButton(
                symbol: transport.isPlaying ? "pause.fill" : "play.fill",
                help: "Play this clip (Space). ⇧Space plays the whole board.", size: 32
            ) { model.togglePlay() }
            IconButton(symbol: "forward.end.fill", help: "Go to the end and keep writing there (End)", size: 28) { model.seek(nil) }
            HStack(spacing: 3) {
                Text(seconds(transport.time ?? model.activeTiming.duration)).foregroundStyle(Theme.text)
                Text("/ \(seconds(model.activeTiming.duration)) s").foregroundStyle(Theme.secondary)
            }
            .font(Theme.digits)
            .frame(width: 104, alignment: .leading)
            .padding(.leading, 6)
        }
        .disabled(model.activeClip.strokes.isEmpty)
    }
}

/// Ink that is there from the first frame, like axes or a printed formula, while the rest draws itself.
private struct FixedInk: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        let count = model.activeClip.strokes.filter(\.isFixed).count
        HStack(spacing: 2) {
            IconButton(symbol: model.writesFixed ? "pin.fill" : "pin",
                       help: "Write fixed ink\(Preferences.shared.keyHint(.fixed)). It is there from the start of the clip, instead of drawing itself.",
                       isOn: model.writesFixed) {
                model.clearSelection()
                model.toggleFixed()
            }
            if count > 0 {
                Button { model.selectAll(where: \.isFixed) } label: {
                    Text("\(count) fixed").font(Theme.digits).foregroundStyle(Theme.secondary).fixedSize()
                        .padding(.horizontal, 4).frame(height: 28).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Select the fixed ink of this clip")
            }
        }
    }
}

/// Every stroke that draws itself in the active clip as a block, in the order and with the length it plays.
private struct StrokeLane: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var transport: Transport

    var body: some View {
        GeometryReader { geometry in
            let timing = model.activeTiming
            let strokes = model.activeClip.strokes
            let scale = timing.duration > 0 ? geometry.size.width / timing.duration : 0
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6).fill(Theme.lane)
                if strokes.allSatisfy(\.isFixed) {
                    Text(strokes.isEmpty ? "Write on the canvas. Each stroke lands here, with the pauses taken out."
                         : "All ink in this clip is fixed. What you write with the pin off draws itself and lands here.")
                        .lineLimit(1)
                        .font(Theme.small).foregroundStyle(.white.opacity(0.6)).padding(.leading, 10)
                }
                Canvas { context, size in
                    for (entry, stroke) in zip(timing.entries, strokes) where !stroke.isFixed {
                        let isSelected = model.selection.contains(stroke.id)
                        let rect = CGRect(
                            x: entry.start * scale, y: isSelected ? 3 : 7,
                            width: max(1.5, entry.duration * scale - 0.75), height: size.height - (isSelected ? 6 : 14))
                        let isDark = stroke.color.r + stroke.color.g + stroke.color.b < 0.6
                        context.fill(
                            Path(roundedRect: rect, cornerRadius: min(2.5, rect.width / 2)),
                            with: .color(isDark ? .gray : Color(stroke.color).opacity(isSelected ? 1 : 0.72)))
                    }
                }
                if let time = transport.time {
                    Rectangle().fill(Theme.accent).frame(width: 2)
                        .offset(x: min(geometry.size.width - 2, time * scale - 1))
                }
            }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { drag in
                    guard scale > 0 else { return }
                    model.seek(drag.location.x / scale)
                })
        }
        .frame(height: 32)
        .accessibilityLabel("Stroke timeline")
        .help("Drag to scrub. Write while the playhead is in the middle and the new ink is inserted there.")
    }
}

/// Shows how long the writing takes. Type a number to make it last exactly that long.
private struct LengthField: View {
    @ObservedObject var model: EditorModel
    @State private var text = ""
    @FocusState private var focused: Bool

    private var isFixed: Bool { model.activeClip.fixedDuration != nil }

    var body: some View {
        HStack(spacing: 5) {
            Text("Length").font(Theme.label).foregroundStyle(Theme.secondary)
            TextField("0.00", text: $text)
                .textFieldStyle(.plain)
                .font(Theme.digits)
                .foregroundStyle(isFixed ? Theme.accent : Theme.text)
                .multilineTextAlignment(.trailing)
                .frame(width: 40)
                .focused($focused)
                .onSubmit {
                    apply()
                    sync()
                    model.focusCanvas()
                }
                .onExitCommand {
                    sync()
                    model.focusCanvas()
                }
            Text("s").font(Theme.label).foregroundStyle(Theme.secondary)
            if isFixed {
                Button { model.setFixedDuration(nil) } label: {
                    Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(Theme.accent)
                        .frame(width: 16, height: 20).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("This length is fixed. Click to go back to the natural length.")
                .accessibilityLabel("Release fixed length")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(Theme.raised, in: .rect(cornerRadius: 7))
        .help("Type the seconds this writing should take, e.g. to match your narration")
        .disabled(model.activeClip.strokes.isEmpty)
        .onAppear(perform: sync)
        .onChange(of: model.activeTiming.duration) { if !focused { sync() } }
        .onChange(of: model.activeClipID) { sync() }
        .onChange(of: focused) {
            guard !focused else { return }
            // Clicking on the canvas keeps what was typed, as Return does. Esc doesn't.
            if text != seconds(model.activeTiming.duration) { apply() }
            sync()
        }
    }

    private func sync() { text = seconds(model.activeTiming.duration) }

    private func apply() {
        if let value = Double(text.replacingOccurrences(of: ",", with: ".")), value > 0 {
            model.setFixedDuration(value)
        }
    }
}

private struct ExportButton: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        let count = model.clipsToExport.count
        if model.isExporting {
            Button { model.cancelExport() } label: {
                HStack(spacing: 8) {
                    ProgressView(value: model.exportProgress).frame(width: 60)
                    Text("Cancel")
                }
            }
            .buttonStyle(QuietButtonStyle())
        } else if count > 0 {
            Button(count == 1 ? "Export 1 clip" : "Export \(count) clips") { model.exportChanged() }
                .buttonStyle(QuietButtonStyle(prominent: true))
                .help("Export everything that changed since the last export (⌘E)")
        } else {
            Button("Show in Finder") { model.revealExports() }
                .buttonStyle(QuietButtonStyle())
                .disabled(model.project.exports.isEmpty)
        }
    }
}

// MARK: Clip strip

private struct ClipStrip: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(Array(model.project.boards.enumerated()), id: \.element.id) { i, board in
                        if i > 0 {
                            Rectangle().fill(Theme.hairline).frame(width: 1, height: 96).padding(.horizontal, 6)
                        }
                        ForEach(board.clips) { clip in
                            ClipCard(model: model, clip: clip, board: board).id(clip.id)
                        }
                    }
                    VStack(spacing: 6) {
                        Button { model.newClip() } label: { Label("Clip", systemImage: "plus").frame(width: 68) }
                            .help("New clip on this board" + Preferences.shared.keyHint(.newClip))
                        Button { model.newBoard() } label: { Label("Board", systemImage: "plus.rectangle").frame(width: 68) }
                            .help("New clip on a blank board" + Preferences.shared.keyHint(.newClip).replacingOccurrences(of: "(", with: "(⇧"))
                    }
                    .buttonStyle(QuietButtonStyle())
                    .padding(.top, 10)
                    .padding(.leading, 4)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }
            .scrollIndicators(.never)
            .onChange(of: model.activeClipID) { _, id in
                withAnimation(.easeOut(duration: 0.2)) { scroll.scrollTo(id) }
            }
        }
        .frame(height: 118)
    }
}

private struct ClipCard: View {
    @ObservedObject var model: EditorModel
    let clip: Clip
    let board: Board

    private var isActive: Bool { model.activeClipID == clip.id }
    private var status: ClipStatus { model.status[clip.id] ?? .empty }

    var body: some View {
        let size = model.project.aspect.size
        let height: CGFloat = 80
        let width = max(84, height * CGFloat(size.x / size.y))
        VStack(alignment: .leading, spacing: 4) {
            ZStack {
                Color(model.project.backdropColor)
                if let image = model.thumbnails[clip.id] {
                    Image(decorative: image, scale: 2).resizable().scaledToFit()
                }
            }
            .frame(width: width, height: height)
            .overlay(alignment: .bottom) {
                if case .rendering(let progress) = status {
                    Rectangle().fill(Theme.accent).frame(width: width * progress, height: 3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .clipShape(.rect(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isActive ? Theme.accent : Theme.hairline, lineWidth: isActive ? 2 : 1))

            HStack(spacing: 5) {
                if model.renamingClip == clip.id {
                    NameField(
                        name: clip.name, font: .systemFont(ofSize: 11), color: Theme.text,
                        onEnd: { typed in
                            // By now it may be the turn of another clip.
                            if model.renamingClip == clip.id { model.renamingClip = nil }
                            if let typed { model.rename(clip.id, to: typed) }
                        }, returnKeyboard: { model.focusCanvas() })
                } else {
                    Text(clip.name).foregroundStyle(isActive ? Theme.text : Theme.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                statusMark
                if !clip.strokes.isEmpty {
                    Text(String(format: "%.1f s", model.duration(of: clip))).foregroundStyle(Theme.secondary).monospacedDigit()
                }
            }
            .font(Theme.small)
            .frame(width: width, height: 15)
        }
        .overlay {
            if model.renamingClip != clip.id {
                ClipHandle(
                    file: { if case .ready(let url) = status { url } else { nil } },
                    onClick: { model.activate(clip.id) },
                    onDoubleClick: { model.renamingClip = clip.id },
                    onDragWithoutFile: {
                        guard !clip.strokes.isEmpty else { return }
                        model.export([clip])
                        model.say("Exporting \(clip.name). Drag it again when the check mark appears.")
                    },
                    menu: makeMenu)
            }
        }
        .help(helpText)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(clip.name)\(isActive ? ", active" : "")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.activate(clip.id) }
    }

    @ViewBuilder private var statusMark: some View {
        switch status {
        case .ready:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.good).font(.system(size: 10))
                .accessibilityLabel("Exported")
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.bad).font(.system(size: 10))
                .accessibilityLabel("Export failed")
        case .changed where model.project.exports[clip.id] != nil:
            Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Theme.accent).font(.system(size: 9))
                .accessibilityLabel("Changed since export")
        default:
            EmptyView()
        }
    }

    private var helpText: String {
        switch status {
        case .ready: "Exported. Drag this into your editor."
        case .failed(let message): message
        case .changed where model.project.exports[clip.id] != nil: "Changed since it was last exported"
        default: "Double-click to rename"
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, enabled: Bool = true, _ action: @escaping () -> Void) {
            let item = ActionItem(title: title, action: action)
            item.isEnabled = enabled
            menu.addItem(item)
        }
        menu.autoenablesItems = false
        let index = board.clips.firstIndex { $0.id == clip.id } ?? 0
        let hasInk = !clip.strokes.isEmpty
        add("Rename") { model.renamingClip = clip.id }
        add("Export", enabled: hasInk) { model.export([clip]) }
        add("Save Finished Frame as PNG…", enabled: hasInk) { model.exportStill(clip.id) }
        if case .ready(let url) = status {
            add("Show in Finder") { Finder.show([url]) }
        }
        menu.addItem(.separator())
        add("Move Left", enabled: index > 0) { model.moveClip(clip.id, by: -1) }
        add("Move Right", enabled: index < board.clips.count - 1) { model.moveClip(clip.id, by: 1) }
        add("Merge with Previous", enabled: index > 0) { model.mergeWithPrevious(clip.id) }
        menu.addItem(.separator())
        add("Delete Clip", enabled: model.canDelete(clip.id)) { model.deleteClip(clip.id) }
        return menu
    }
}

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(title: String, action: @escaping () -> Void) {
        run = action
        super.init(title: title, action: #selector(runAction), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("Not used") }

    // Not called "perform": every object already has a method of that name, and the menu would call that one.
    @objc private func runAction() { run() }
}

/// Click, rename, right-click, and drag the exported movie out to another app. AppKit, because video
/// editors want a plain file on the drag pasteboard, which SwiftUI's drag doesn't guarantee.
private struct ClipHandle: NSViewRepresentable {
    var file: () -> URL?
    var onClick: () -> Void
    var onDoubleClick: () -> Void
    var onDragWithoutFile: () -> Void
    var menu: () -> NSMenu

    func makeNSView(context: Context) -> HandleView { HandleView() }
    func updateNSView(_ view: HandleView, context: Context) { view.actions = self }

    final class HandleView: NSView, NSDraggingSource {
        var actions: ClipHandle?
        private var pressed: NSEvent?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            pressed = event
            if event.clickCount == 2 { actions?.onDoubleClick() } else { actions?.onClick() }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = pressed, let actions,
                hypot(event.locationInWindow.x - start.locationInWindow.x, event.locationInWindow.y - start.locationInWindow.y) > 7
            else { return }
            pressed = nil
            guard let url = actions.file() else {
                actions.onDragWithoutFile()
                return
            }
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            let p = convert(event.locationInWindow, from: nil)
            item.setDraggingFrame(NSRect(x: p.x - 24, y: p.y - 24, width: 48, height: 48), contents: icon)
            beginDraggingSession(with: [item], event: start, source: self)
        }

        override func mouseUp(with event: NSEvent) { pressed = nil }

        override func menu(for event: NSEvent) -> NSMenu? {
            actions?.onClick()
            return actions?.menu()
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            // Copy or link only: the exported file must stay where the project expects it.
            [.copy, .link, .generic]
        }
    }
}
