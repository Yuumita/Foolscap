import AppKit
import FoolscapCore
import SwiftUI

/// Workspaces, and the sketches and videos inside the current one.
struct LibrarySidebar: View, Equatable {
    @ObservedObject var library = LibraryModel.shared
    let model: EditorModel
    let openURL: URL?

    init(model: EditorModel) {
        self.model = model
        openURL = model.fileURL
    }

    // Not rebuilt after every stroke.
    static func == (a: LibrarySidebar, b: LibrarySidebar) -> Bool { a.model === b.model && a.openURL == b.openURL }

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceSwitcher(library: library, model: model)
            HStack(spacing: 6) {
                NewButton(title: "Sketch", symbol: "scribble.variable", help: "New sketch: an endless page (⇧⌘N)") {
                    library.create(.sketch, in: model.window)
                }
                NewButton(title: "Video", symbol: "film", help: "New video: boards and clips (⌘N)") {
                    library.create(.clips, in: model.window)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
            SearchField(library: library, model: model).padding(.horizontal, 10).padding(.bottom, 6)
            list
            WorkspaceTargets(library: library)
            if let openURL, !library.contains(openURL) { OutsideNote(library: library, model: model, url: openURL) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var list: some View {
        if library.items.isEmpty {
            VStack(spacing: 6) {
                Spacer()
                Text(library.query.isEmpty ? "Nothing in here yet" : "No matches").font(Theme.label)
                if library.query.isEmpty {
                    Text("Start a sketch or a video above.").font(Theme.small)
                }
                Spacer()
            }
            .foregroundStyle(Theme.secondary)
            .frame(maxWidth: .infinity)
        } else {
            ScrollViewReader { scroll in
                GeometryReader { area in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(library.items) { item in
                                ItemRow(library: library, model: model, item: item, isOpen: item.url.path == openURL?.path).id(item.id)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 10)
                        .frame(minHeight: area.size.height, alignment: .top)
                        // Below the last file.
                        .background(LibraryDropArea { _ in library.canArrange ? .gap(library.items.count) : nil })
                    }
                    .scrollIndicators(.never)
                }
                .onChange(of: openURL) { _, url in
                    if let url { withAnimation(.easeOut(duration: 0.2)) { scroll.scrollTo(url.path) } }
                }
            }
        }
    }
}

private struct NewButton: View {
    let title: String
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                Text(title)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(Theme.raised, in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel("New \(title.lowercased())")
    }
}

private struct WorkspaceSwitcher: View {
    @ObservedObject var library: LibraryModel
    let model: EditorModel

    var body: some View {
        Menu {
            ForEach(library.workspaces) { workspace in
                Toggle(isOn: Binding(get: { workspace == library.current }, set: { _ in library.select(workspace) })) { Text(library.title(of: workspace)) }
            }
            ForEach(library.missing, id: \.path) { folder in
                Menu("“\(folder.name)” can’t be found") {
                    Button("Remove from This List") { library.forget(folder) }
                    // It may be on a disk that has just been connected.
                    Button("Look Again") { library.refresh(elsewhere: true) }
                }
            }
            Divider()
            Button("New Workspace…") { WorkspacePrompt.create(in: model.window) }
            Button("Add Folder as Workspace…") { WorkspacePrompt.link(in: model.window) }
            if let current = library.current {
                Button("Rename “\(current.name)”…") { WorkspacePrompt.rename(current, in: model.window) }
                Menu("Colour") {
                    ForEach(Array(Theme.tints.enumerated()), id: \.offset) { i, tint in
                        Toggle(tint.name, isOn: Binding(get: { current.tint == i }, set: { _ in library.setTint(i, of: current) }))
                    }
                }
                Button("Move Up in This List") { library.moveWorkspace(current, by: -1) }.disabled(library.workspaces.first == current)
                Button("Move Down in This List") { library.moveWorkspace(current, by: 1) }.disabled(library.workspaces.last == current)
                Button("Show in Finder") { Finder.open(current.url) }
                Divider()
                if current.isLinked { Button("Remove “\(current.name)” from This List") { library.unlink(current, in: model.window) } }
                else { Button("Delete “\(current.name)”…") { WorkspacePrompt.delete(current, in: model.window) }.disabled(library.workspaces.count < 2) }
            }
            Divider()
            Picker("Sort By", selection: Binding(get: { library.isArranged ? nil : library.order }, set: { library.sort(by: $0) })) {
                Text("Newest First").tag(Library.Order?.some(.created))
                Text("Last Changed").tag(Library.Order?.some(.modified))
                Text("Name").tag(Library.Order?.some(.name))
                Text("My Order").tag(Library.Order?.none)
            }
        } label: {
            HStack(spacing: 8) {
                Circle().fill(Theme.tint(library.current?.tint ?? 0)).frame(width: 10, height: 10)
                Text(library.current.map(library.title) ?? "No workspace").font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.secondary)
            }
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 12)
            .frame(height: 40)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help("Switch workspace, or make a new one")
        .accessibilityLabel("Workspace: \(library.current?.name ?? "none")")
    }
}

private struct SearchField: View {
    @ObservedObject var library: LibraryModel
    let model: EditorModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").font(.system(size: 10)).foregroundStyle(Theme.secondary)
            TextField("Find in all workspaces", text: $library.query)
                .textFieldStyle(.plain)
                .font(Theme.label)
                .focused($focused)
                .onExitCommand {
                    library.query = ""
                    model.focusCanvas()
                }
            if !library.query.isEmpty {
                Button { library.query = ""; model.focusCanvas() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(Theme.raised, in: .rect(cornerRadius: 7))
    }
}

private struct ItemRow: View {
    @ObservedObject var library: LibraryModel
    @ObservedObject private var drag = LibraryDrag.shared
    /// Weak, because the list keeps rows around, and with them a file that was closed long ago.
    private(set) weak var model: EditorModel?
    let item: Library.Item
    let isOpen: Bool
    @State private var hovering = false

    init(library: LibraryModel, model: EditorModel, item: Library.Item, isOpen: Bool) {
        self.library = library
        self.model = model
        self.item = item
        self.isOpen = isOpen
    }

    private var isRenaming: Bool { library.isRenaming(item, in: model?.window) }

    var body: some View {
        HStack(spacing: 9) {
            thumbnail
            VStack(alignment: .leading, spacing: 2) {
                if isRenaming {
                    NameField(name: item.name, font: .systemFont(ofSize: 12, weight: .medium), color: Theme.text,
                              onEnd: { library.finishRenaming(item, as: $0, in: model?.window) }, returnKeyboard: { model?.focusCanvas() })
                        .frame(height: 15)
                } else {
                    Text(item.name).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text)
                        .lineLimit(3).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 4) {
                    Image(systemName: item.kind == .sketch ? "scribble.variable" : "film").font(.system(size: 9))
                    Text(library.query.isEmpty ? Self.when(item.modified) : library.workspaceName(of: item)).lineLimit(1)
                }
                .font(Theme.small)
                .foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(5)
        .background(isOpen ? Theme.accent.opacity(0.2) : hovering ? Theme.raised : .clear, in: .rect(cornerRadius: 8))
        .overlay(alignment: .leading) {
            if isOpen { Capsule().fill(Theme.accent).frame(width: 3, height: 26).offset(x: -1) }
        }
        .opacity(drag.item?.id == item.id ? 0.4 : 1)
        .overlay(alignment: .top) { if drag.target == .gap(place) { gap.offset(y: -2.5) } }
        .overlay(alignment: .bottom) { if place == library.items.count - 1, drag.target == .gap(place + 1) { gap.offset(y: 2.5) } }
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .overlay {
            if !isRenaming {
                RowHandle(item: item, onClick: { window, inNewWindow in library.open(item.url, in: inNewWindow ? nil : window) },
                          onDoubleClick: { library.startRenaming(item, in: $0) }, menu: makeMenu)
            }
        }
        .task(id: item) { library.requestThumbnail(of: item) }
        .help("\(item.name)\n\(isOpen ? "Double-click to rename" : "⌘-click opens a second window"), drag to move")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.name), \(item.kind == .sketch ? "sketch" : "video")\(isOpen ? ", open" : "")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { library.open(item.url, in: model?.window) }
    }

    private var place: Int { drag.item == nil ? -1 : library.items.firstIndex { $0.id == item.id } ?? -1 }
    /// Where a dragged file would go.
    private var gap: some View { Capsule().fill(Theme.accent).frame(height: 3).padding(.horizontal, 4).allowsHitTesting(false) }

    private var thumbnail: some View {
        let known = library.thumbnails[item.id]
        return ZStack {
            Color(known?.paper ?? InkColor(hex: 0x2A2E33))
            if let image = known?.image { Image(decorative: image, scale: 2) }
        }
        .frame(width: LibraryModel.thumbnailSize.width, height: LibraryModel.thumbnailSize.height)
        .clipShape(.rect(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.hairline))
    }

    private static let dayAndTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    private static func when(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened) : dayAndTime.string(from: date)
    }

    private func makeMenu(in window: EditorWindowController?) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, enabled: Bool = true, to target: NSMenu, _ action: @escaping () -> Void) {
            let entry = ActionItem(title: title, action: action)
            entry.isEnabled = enabled
            target.addItem(entry)
        }
        // A file is only ever in one window, so there is nothing left to open here.
        add("Open", enabled: !isOpen, to: menu) { library.open(item.url, in: window) }
        add("Open in New Window", enabled: !isOpen, to: menu) { library.open(item.url, in: nil) }
        menu.addItem(.separator())
        add("Rename", to: menu) { library.startRenaming(item, in: window) }
        add("Duplicate", to: menu) { library.duplicate(item.url, in: window) }
        menu.addItem(.separator())
        let move = NSMenuItem(title: "Move to", action: nil, keyEquivalent: ""), submenu = NSMenu(), others = library.others(than: item.url)
        submenu.autoenablesItems = false
        for workspace in others { add(library.title(of: workspace), to: submenu) { library.move(item.url, to: workspace, in: window) } }
        if !others.isEmpty { submenu.addItem(.separator()) }
        add("New Workspace…", to: submenu) { WorkspacePrompt.create(moving: item.url, in: window) }
        move.submenu = submenu
        menu.addItem(move)
        let place = library.items.firstIndex { $0.id == item.id } ?? 0
        add("Move Up", enabled: library.canArrange && place > 0, to: menu) { library.place(item, at: place - 1) }
        add("Move Down", enabled: library.canArrange && place < library.items.count - 1, to: menu) { library.place(item, at: place + 2) }
        menu.addItem(.separator())
        add("Show in Finder", to: menu) { Finder.show([item.url]) }
        menu.addItem(.separator())
        add("Move to Trash", to: menu) { library.trash(item.url, in: window) }
        return menu
    }
}

/// Shown for a file opened from somewhere else on the disk.
private struct OutsideNote: View {
    @ObservedObject var library: LibraryModel
    let model: EditorModel
    let url: URL

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("“\(url.deletingPathExtension().lastPathComponent)” is not in a workspace.")
                .font(Theme.small).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            if let current = library.current {
                Button("Move it to \(current.name)") { library.move(url, to: current, in: model.window) }.buttonStyle(QuietButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }
}

/// The few questions workspaces need, as sheets.
enum WorkspacePrompt {
    /// - Parameter item: a file to move there.
    static func create(moving item: URL? = nil, in window: EditorWindowController?) {
        let library = LibraryModel.shared
        ask("New workspace", "It becomes a folder in \(LibraryFolder.short(library.root)), unless you choose another place.", initial: "", button: "Create",
            other: ("Other Place…", { name in
                // Once the sheet is gone.
                DispatchQueue.main.async {
                    guard let place = LibraryFolder.choose("Choose where the folder “\(name)” goes.", "Create Here", nil) else { return }
                    library.createWorkspace(name, at: place, moving: item, in: window)
                }
            }), in: window) { library.createWorkspace($0, moving: item, in: window) }
    }

    /// Any folder on the disk, with whatever is in it.
    static func link(in window: EditorWindowController?) {
        guard let folder = LibraryFolder.choose("Choose a folder. Its sketches and videos show up in Foolscap, and nothing is moved.", "Add as Workspace", nil) else { return }
        LibraryModel.shared.link(folder, in: window)
    }

    static func rename(_ workspace: Library.Workspace, in window: EditorWindowController?) {
        ask("Rename workspace", workspace.isLinked ? "The folder \(LibraryFolder.short(workspace.url)) is renamed too." : "", initial: workspace.name, button: "Rename", in: window) {
            LibraryModel.shared.rename(workspace, to: $0, in: window)
        }
    }

    static func delete(_ workspace: Library.Workspace, in window: EditorWindowController?) {
        // Whatever is in there, not only sketches and videos.
        let count = (try? FileManager.default.contentsOfDirectory(at: workspace.url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles).count) ?? 0
        let alert = NSAlert()
        alert.messageText = "Delete “\(workspace.name)”?"
        alert.informativeText = count == 0 ? "It is empty." : "It moves to the Trash together with the \(count == 1 ? "file" : "\(count) files") in it."
        alert.addButton(withTitle: "Move to Trash").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        present(alert, in: window) { LibraryModel.shared.trash(workspace, in: window) }
    }

    private static func ask(_ title: String, _ detail: String, initial: String, button: String,
                            other: (title: String, action: (String) -> Void)? = nil, in window: EditorWindowController?,
                            _ done: @escaping (String) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        let field = NSTextField(string: initial)
        field.placeholderString = "Name"
        field.frame = NSRect(x: 0, y: 0, width: 230, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        if let other { alert.addButton(withTitle: other.title) }
        alert.window.initialFirstResponder = field
        func named(_ action: @escaping (String) -> Void) -> () -> Void {
            { if !field.stringValue.trimmingCharacters(in: .whitespaces).isEmpty { action(field.stringValue) } }
        }
        present(alert, in: window, third: other.map { named($0.action) }, named(done))
    }

    private static func present(_ alert: NSAlert, in window: EditorWindowController?, third: (() -> Void)? = nil, _ confirmed: @escaping () -> Void) {
        func answer(_ response: NSApplication.ModalResponse) {
            if response == .alertFirstButtonReturn { confirmed() } else if response == .alertThirdButtonReturn { third?() }
        }
        if let window = window?.window { alert.beginSheetModal(for: window, completionHandler: answer) } else { answer(alert.runModal()) }
    }
}
