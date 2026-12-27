import AppKit
import FoolscapCore
import SwiftUI

/// Workspaces and the sketches and videos in them, as the sidebar shows them. One for the whole app.
final class LibraryModel: ObservableObject {
    static let shared = LibraryModel()

    @Published private(set) var workspaces: [Library.Workspace] = []
    /// Files in the current workspace, or everything matching the search.
    @Published private(set) var items: [Library.Item] = []
    @Published private(set) var current: Library.Workspace?
    @Published var query = "" { didSet { if query != oldValue { refresh() } } }
    /// Whether the files of the current workspace are in an order of their own. `order` is for the others.
    @Published private(set) var isArranged = false
    @Published var order: Library.Order { didSet { UserDefaults.standard.set(order.rawValue, forKey: "libraryOrder"); refresh() } }
    @Published private(set) var renamingItem: String?
    /// The list is in every window, the name is typed in one of them.
    private weak var renamingWindow: EditorWindowController?
    @Published private(set) var thumbnails: [String: Thumbnail] = [:]
    @Published private(set) var root: URL
    /// Workspaces in other folders, also those that can't be reached at the moment.
    private var folders: [LinkedFolder] { didSet { if folders != oldValue { Preferences.write(folders, "linkedFolders") } } }
    @Published private(set) var missing: [LinkedFolder] = []

    struct Thumbnail {
        var modified: Date
        var image: CGImage?
        var paper: InkColor
    }

    private(set) var library: Library
    /// Replaced in tests, so that they never fill the real Trash.
    var discardFile: (URL, @escaping (Error?) -> Void) -> Void = { url, done in
        NSWorkspace.shared.recycle([url]) { _, error in DispatchQueue.main.async { done(error) } }
    }

    private static var isTesting: Bool {
        #if DEBUG
        Harness.folder != nil
        #else
        false
        #endif
    }

    static var defaultRoot: URL {
        #if DEBUG
        // Trying things out must never touch real work.
        if let folder = Harness.folder { return folder.appendingPathComponent("Library") }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Foolscap Debug/Library")
        #else
        // Next to the exported clips, and not one of the folders macOS asks permission for.
        return FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Foolscap Library")
        #endif
    }

    private init() {
        var root = Self.defaultRoot
        // Even if it isn't there: an empty library in another place would look as if everything was lost.
        if let chosen = UserDefaults.standard.string(forKey: "libraryRoot"), !Self.isTesting { root = URL(fileURLWithPath: chosen) }
        else { try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
        self.root = root
        library = Library(root: root)
        folders = Preferences.read("linkedFolders") ?? []
        order = UserDefaults.standard.string(forKey: "libraryOrder").flatMap(Library.Order.init) ?? .created
        locate(elsewhere: true)
        tidy()
        refresh()
    }

    /// What keeps the library from being shown.
    var trouble: LibraryFolder.Trouble? {
        library.isReadable ? nil : FileManager.default.fileExists(atPath: root.path) ? .forbidden : .missing
    }

    /// Files whose last save was cut short by a crash, put right when the app starts. Told once.
    private var rescued: [URL] = []

    private func tidy() {
        rescued = library.tidy { url in
            // Into the Trash rather than away for good, although there is a newer version of each.
            if Self.isTesting || url.lastPathComponent.hasPrefix(".") { try? FileManager.default.removeItem(at: url) }
            else { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }
        }
    }

    /// Points the library at another folder. Nothing is moved.
    func use(root: URL) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        self.root = root
        UserDefaults.standard.set(root.path == Self.defaultRoot.path ? nil : root.path, forKey: "libraryRoot")
        library = Library(root: root)
        locate(elsewhere: true)
        tidy()
        current = nil
        query = ""
        refresh()
    }

    /// The very first start. Tries the folder before anything relies on it.
    static func start(in folder: URL) -> Error? {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            _ = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            guard FileManager.default.isWritableFile(atPath: folder.path) else { throw Library.LibraryError.notWritable(folder.lastPathComponent) }
        } catch { return error }
        if folder.path != defaultRoot.path { UserDefaults.standard.set(folder.path, forKey: "libraryRoot") }
        return nil
    }

    // MARK: Reading

    /// Finds the linked folders.
    private func locate(elsewhere: Bool) {
        var there: [URL] = [], gone: [LinkedFolder] = []
        for i in folders.indices {
            var folder = folders[i]
            let before = folder.path
            guard let url = folder.find(elsewhere: elsewhere) else { gone.append(folder); continue }
            there.append(url)
            guard folder.path != before else { continue }
            folders[i] = folder
            library.linkMoved(from: URL(fileURLWithPath: before), to: url)
            if (current?.id ?? UserDefaults.standard.string(forKey: "workspace")) == before {
                current = nil
                UserDefaults.standard.set(url.path, forKey: "workspace")
            }
        }
        if library.linked != there { library.linked = there }
        if gone != missing { missing = gone }
    }

    /// Reads the folders again. Cheap: names and dates only.
    /// - Parameter elsewhere: whether to look for linked folders that have been moved.
    func refresh(elsewhere: Bool = false) {
        #if DEBUG
        PenActivity.onWork?("library")
        #endif
        locate(elsewhere: elsewhere)
        var found = library.workspaces()
        if found.isEmpty, library.isReadable, (try? library.createWorkspace("General")) != nil { found = library.workspaces() }
        let id = current?.id ?? UserDefaults.standard.string(forKey: "workspace")
        let now = found.first { $0.id == id } ?? found.first
        if found != workspaces { workspaces = found }
        if now != current { current = now }
        let arranged = now.map { library.isArranged($0.url) } ?? false
        if arranged != isArranged { isArranged = arranged }

        let wanted = query.trimmingCharacters(in: .whitespaces)
        let next: [Library.Item] = if wanted.isEmpty {
            now.map { library.arrangedItems(in: $0.url, otherwise: order) } ?? []
        } else {
            found.flatMap { library.arrangedItems(in: $0.url, otherwise: order) }.filter { $0.name.localizedCaseInsensitiveContains(wanted) }
        }
        if next != items {
            items = next
            forgetThumbnailsOfMissingFiles()
        }
    }

    /// After a save in the background, which can fall in the middle of a word.
    func refreshWhenResting() {
        refreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        refreshWork = work
        // Nobody looks at the list between two words, and reading it takes longer the more files there are.
        if PenActivity.hasRested(2) { work.perform() } else { PenActivity.whenResting(after: 0.25, for: 2, work) }
    }
    private var refreshWork: DispatchWorkItem?

    func workspaceName(of item: Library.Item) -> String { item.url.deletingLastPathComponent().lastPathComponent }

    /// Its name, and where it is if another one has the same.
    func title(of workspace: Library.Workspace) -> String {
        guard workspaces.contains(where: { $0.id != workspace.id && $0.name.caseInsensitiveCompare(workspace.name) == .orderedSame }) else { return workspace.name }
        return "\(workspace.name) (\(workspace.url.deletingLastPathComponent().lastPathComponent))"
    }

    func contains(_ url: URL?) -> Bool { url.map { library.workspace(containing: $0) != nil } ?? false }

    private let thumbnailQueue = DispatchQueue(label: "library thumbnails", qos: .utility, autoreleaseFrequency: .workItem)
    private var pending: Set<String> = []

    func requestThumbnail(of item: Library.Item) {
        if let known = thumbnails[item.id], known.modified == item.modified { return }
        guard pending.insert(item.id).inserted, let renderer = EditorModel.sharedRenderer else { return }
        thumbnailQueue.async {
            let project = try? ProjectFile.read(item.url)
            let made = project.map { Thumbnail(modified: item.modified, image: Self.picture(of: $0, renderer), paper: $0.backdropColor) }
            DispatchQueue.main.async {
                self.pending.remove(item.id)
                // Renamed, moved or deleted in the meantime.
                guard FileManager.default.fileExists(atPath: item.url.path) else { return }
                self.thumbnails[item.id] = made ?? Thumbnail(modified: item.modified, image: nil, paper: InkColor(hex: 0x808080))
                // Or saved once more, which nobody asks about again.
                if let now = self.items.first(where: { $0.id == item.id }) { self.requestThumbnail(of: now) }
            }
        }
    }

    private func forgetThumbnailsOfMissingFiles() {
        let listed = Set(items.map(\.id))
        let gone = thumbnails.keys.filter { !listed.contains($0) && !FileManager.default.fileExists(atPath: $0) }
        if !gone.isEmpty { thumbnails = thumbnails.filter { !gone.contains($0.key) } }
    }

    static let thumbnailSize = CGSize(width: 60, height: 40)

    private static func picture(of project: Project, _ renderer: InkRenderer) -> CGImage? {
        let strokes: [Stroke]
        var area: CGRect
        if let frame = project.frame {
            strokes = project.boards.first { $0.clips.contains { !$0.strokes.isEmpty } }?.clips.flatMap(\.strokes) ?? []
            area = CGRect(x: 0, y: 0, width: CGFloat(frame.x), height: CGFloat(frame.y))
        } else {
            strokes = project.clips.flatMap(\.strokes)
            let content = project.contentBounds
            guard !content.isNull else { return nil }
            // The start of the sketch, wide enough to recognise.
            let width = min(max(content.width, 700), 2400) + 80
            area = CGRect(x: content.minX - 40, y: content.minY - 40, width: width, height: width * thumbnailSize.height / thumbnailSize.width)
        }
        guard !strokes.isEmpty || !project.pictures.isEmpty else { return nil }
        let pixels = CGSize(width: thumbnailSize.width * 2, height: thumbnailSize.height * 2)
        let scale = min(pixels.width / area.width, pixels.height / area.height)
        area = CGRect(x: area.midX - pixels.width / scale / 2, y: area.midY - pixels.height / scale / 2, width: pixels.width / scale, height: pixels.height / scale)
        // Thin ink would vanish at this size.
        let bolder = Float(min(4, max(1, 0.12 / scale)))
        let items = strokes.filter { $0.bounds.intersects(area) }.map { InkItem($0.resized(width: $0.width * bolder)) }
        return try? renderer.image(of: items, pictures: project.pictures.filter { $0.frame.intersects(area) }, width: Int(pixels.width), height: Int(pixels.height),
                                   viewport: Viewport(scale: Float(scale), offset: SIMD2(Float(-area.minX * scale), Float(-area.minY * scale))))
    }

    // MARK: Opening and making

    func document(at url: URL) -> ProjectDocument? {
        let path = url.resolvingSymlinksInPath().path
        return NSDocumentController.shared.documents.lazy.compactMap { $0 as? ProjectDocument }
            .first { $0.fileURL?.resolvingSymlinksInPath().path == path }
    }

    /// Shows a file in `window`, or in a new window. A file that is already on screen just comes forward.
    func open(_ url: URL, in window: EditorWindowController?, then: ((ProjectDocument) -> Void)? = nil, failed: (() -> Void)? = nil) {
        func show(_ document: ProjectDocument) {
            if let existing = document.windowControllers.first {
                if existing.window?.isMiniaturized == true { existing.window?.deminiaturize(nil) }
                existing.window?.makeKeyAndOrderFront(nil)
            } else if let window {
                window.show(document)
            } else {
                document.makeWindowControllers()
                document.showWindows()
            }
            if !rescued.isEmpty {
                let names = rescued.map { "“\($0.deletingPathExtension().lastPathComponent)”" }.joined(separator: ", ")
                document.model.say("The app was cut off while saving. \(names) could be rescued.")
                rescued = []
            }
            then?(document)
        }
        if let open = document(at: url) { return show(open) }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: false) { document, _, error in
            if let document = document as? ProjectDocument {
                show(document)
            } else if let failed {
                failed()
            } else if let error {
                self.report(error, "“\(url.deletingPathExtension().lastPathComponent)” can't be opened", in: window)
            }
        }
    }

    @discardableResult
    func create(_ kind: ProjectKind, in window: EditorWindowController?, content: Project? = nil, name: String? = nil,
                then: ((ProjectDocument) -> Void)? = nil) -> URL? {
        query = ""
        do {
            guard let current else { throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: root.path]) }
            let url = try library.create(content ?? Preferences.shared.newProject(kind), name: name ?? (kind == .sketch ? "Sketch" : "Video"), in: current.url)
            refresh()
            open(url, in: window, then: then)
            return url
        } catch {
            report(error, "A new file can't be made", in: window)
            return nil
        }
    }

    /// What to show when the app starts, or when its icon is clicked with no window open.
    func openMostRecent() {
        guard LibraryFolder.resolve(self) else { return }
        if let last = Preferences.shared.lastOpened, FileManager.default.fileExists(atPath: last) {
            let url = URL(fileURLWithPath: last)
            if let home = library.workspace(containing: url) { select(home) }
            return open(url, in: nil)
        }
        let newest = workspaces.flatMap { library.items(in: $0.url, order: .modified) }.max { $0.modified < $1.modified }
        if let newest { open(newest.url, in: nil) } else { create(.clips, in: nil) }
    }

    // MARK: Changing files

    /// Writes pending changes first, so whatever happens to the file next happens to the latest version.
    private func flush(_ document: ProjectDocument?, _ done: @escaping (Error?) -> Void) {
        guard let document, document.hasUnautosavedChanges || document.isDocumentEdited else { return done(nil) }
        document.autosave(withImplicitCancellability: false) { error in DispatchQueue.main.async { done(error) } }
    }

    private func relocate(_ url: URL, to target: URL, in window: EditorWindowController?, then: (() -> Void)? = nil) {
        func finish(_ error: Error?) {
            if let error { report(error, "“\(url.deletingPathExtension().lastPathComponent)” can't be moved", in: window) }
            else { library.itemMoved(from: url, to: target) }
            refresh()
            if error == nil { then?() }
        }
        if let document = document(at: url) {
            flush(document) { error in
                if let error { return finish(error) }
                document.move(to: target) { error in DispatchQueue.main.async { finish(error) } }
            }
        } else {
            finish(Result { try FileManager.default.moveItem(at: url, to: target) }.failure)
        }
    }

    func isRenaming(_ item: Library.Item, in window: EditorWindowController?) -> Bool {
        renamingItem == item.id && renamingWindow === window
    }

    func startRenaming(_ item: Library.Item, in window: EditorWindowController?) {
        renamingWindow = window
        renamingItem = item.id
    }

    /// - Parameter name: nil if it stays as it is.
    func finishRenaming(_ item: Library.Item, as name: String?, in window: EditorWindowController?) {
        // By now it may be the turn of another file.
        if renamingItem == item.id { renamingItem = nil }
        if let name { rename(item, to: name, in: window) }
    }

    func rename(_ item: Library.Item, to name: String, in window: EditorWindowController?) {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, name != item.name else { return }
        do { relocate(item.url, to: try library.renamedURL(item.url, to: name), in: window) }
        catch { report(error, "“\(item.name)” can't be renamed", in: window) }
    }

    func move(_ url: URL, to workspace: Library.Workspace, in window: EditorWindowController?, then: (() -> Void)? = nil) {
        do {
            let kind = Library.kind(of: url) ?? .clips
            let target = try library.freeURL(for: url.deletingPathExtension().lastPathComponent, kind: kind, in: workspace.url)
            relocate(url, to: target, in: window) {
                window?.model.say("Moved to \(workspace.name)")
                then?()
            }
        } catch { report(error, "This can't be moved", in: window) }
    }

    /// Where a file could go.
    func others(than url: URL) -> [Library.Workspace] {
        let home = url.deletingLastPathComponent().path
        return workspaces.filter { $0.url.path != home }
    }

    /// Whether the files in the list can change places. A search shows them from everywhere.
    var canArrange: Bool { query.isEmpty && current != nil }

    /// Puts a file somewhere else in the list, which then stays in the order it has.
    /// - Parameter gap: in front of the file that is there now, or their number for the end.
    func place(_ item: Library.Item, at gap: Int) {
        guard canArrange, let current, let from = items.firstIndex(where: { $0.id == item.id }), (0...items.count).contains(gap) else { return }
        var list = items
        list.remove(at: from)
        list.insert(item, at: gap > from ? gap - 1 : gap)
        guard list != items else { return }
        library.arrange(list, in: current.url)
        withAnimation(.easeOut(duration: 0.15)) { refresh() }
    }

    /// - Parameter order: nil for the order the files were put in.
    func sort(by order: Library.Order?) {
        guard let current else { return }
        if let order {
            library.useArrangement(false, in: current.url)
            self.order = order
        } else {
            if !library.useArrangement(true, in: current.url) { library.arrange(library.items(in: current.url, order: self.order), in: current.url) }
            refresh()
        }
    }

    /// Writes what is still missing in a file, for whoever is about to read it.
    func bringUpToDate(_ url: URL) { flush(document(at: url)) { _ in } }

    func duplicate(_ url: URL, in window: EditorWindowController?) {
        flush(document(at: url)) { error in
            do {
                if let error { throw error }
                let copy = try self.library.duplicate(url)
                self.refresh()
                self.open(copy, in: window)
            } catch { self.report(error, "This can't be duplicated", in: window) }
        }
    }

    func trash(_ url: URL, in window: EditorWindowController?) {
        let name = url.deletingPathExtension().lastPathComponent
        var list = items
        // The only match of a search. Its workspace may well have more.
        if !list.contains(where: { $0.id != url.path }) { list = library.arrangedItems(in: url.deletingLastPathComponent(), otherwise: order) }
        let index = list.firstIndex { $0.id == url.path } ?? 0, rest = list.filter { $0.id != url.path }
        let next = rest.isEmpty ? nil : rest[min(index, rest.count - 1)]
        close([url], replacingWith: next?.url) { error in
            if let error { return self.report(error, "“\(name)” can't be deleted", in: window) }
            self.discardFile(url) { error in
                if let error { self.report(error, "“\(name)” can't be deleted", in: window) }
                self.refresh()
                guard error == nil else { return }
                let open = NSDocumentController.shared.documents.compactMap { $0.windowControllers.first as? EditorWindowController }
                // Its window is gone if the file that would have replaced it already had one.
                (open.first { $0 === window } ?? open.first)?.model.say("“\(name)” is in the Trash")
            }
        }
    }

    /// Closes documents after saving them. Windows showing one get something else to show.
    private func close(_ urls: [URL], replacingWith next: URL?, _ done: @escaping (Error?) -> Void) {
        guard let url = urls.first else { return done(nil) }
        guard let document = document(at: url) else { return close(Array(urls.dropFirst()), replacingWith: next, done) }
        flush(document) { error in
            if let error { return done(error) }
            func finish() {
                document.close()
                self.close(Array(urls.dropFirst()), replacingWith: next, done)
            }
            guard let window = document.windowControllers.first as? EditorWindowController else { return finish() }
            func startAfresh() { if self.create(.sketch, in: window, then: { _ in finish() }) == nil { finish() } }
            if let next, self.document(at: next)?.windowControllers.isEmpty ?? true {
                self.open(next, in: window, then: { _ in finish() }, failed: startAfresh)
            } else if next == nil {
                startAfresh()
            } else {
                finish()  // The replacement already has a window, so this one can go.
            }
        }
    }

    // MARK: Changing workspaces

    func select(_ workspace: Library.Workspace) {
        current = workspace
        UserDefaults.standard.set(workspace.id, forKey: "workspace")
        query = ""
        refresh()
    }

    /// - Parameter place: another folder than the library's own.
    /// - Parameter item: a file to move there.
    func createWorkspace(_ name: String, at place: URL? = nil, moving item: URL? = nil, in window: EditorWindowController?) {
        do {
            let new = try place.map { try library.createWorkspace(name, in: $0) } ?? library.createWorkspace(name)
            if new.isLinked { folders.append(LinkedFolder(new.url)) }
            select(new)
            if let item { move(item, to: new, in: window) }
        } catch { report(error, "The workspace can't be made", in: window) }
    }

    /// Makes a folder that is already there a workspace.
    func link(_ url: URL, in window: EditorWindowController?) {
        do {
            let new = try library.link(url)
            if new.isLinked, !folders.contains(where: { $0.path == new.url.path }) { folders.append(LinkedFolder(new.url)) }
            select(new)
        } catch { report(error, "This folder can't be a workspace", in: window) }
    }

    /// Takes a folder off the list. Its files stay, and stay open.
    func unlink(_ workspace: Library.Workspace, in window: EditorWindowController?) {
        guard workspace.isLinked else { return }
        library.unlink(workspace)
        folders.removeAll { $0.path == workspace.url.path }
        if current?.id == workspace.id { current = nil }
        refresh()
        window?.model.say("“\(workspace.name)” is off the list. Its files are still in \(LibraryFolder.short(workspace.url)).")
    }

    func forget(_ folder: LinkedFolder) {
        folders.removeAll { $0 == folder }
        refresh()
    }

    func rename(_ workspace: Library.Workspace, to name: String, in window: EditorWindowController?) {
        let open = library.items(in: workspace.url).compactMap { document(at: $0.url) }
        func flushAll(_ rest: ArraySlice<ProjectDocument>) {
            guard let document = rest.first else { return finish() }
            flush(document) { error in
                if let error { self.report(error, "“\(workspace.name)” can't be renamed", in: window) } else { flushAll(rest.dropFirst()) }
            }
        }
        func finish() {
            let library = library
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try library.renameWorkspace(workspace, to: name) }
                DispatchQueue.main.async {
                    switch result {
                    case .success(let renamed):
                        if renamed.isLinked {
                            self.folders = self.folders.map { $0.path == workspace.url.path ? LinkedFolder(renamed.url) : $0 }
                            library.linkMoved(from: workspace.url, to: renamed.url)
                        }
                        if self.current?.id == workspace.id { self.select(renamed) } else { self.refresh() }
                    case .failure(let error): self.report(error, "“\(workspace.name)” can't be renamed", in: window)
                    }
                }
            }
        }
        flushAll(open[...])
    }

    func setTint(_ tint: Int, of workspace: Library.Workspace) {
        library.setTint(tint, of: workspace)
        refresh()
    }

    func moveWorkspace(_ workspace: Library.Workspace, by delta: Int) {
        library.moveWorkspace(workspace, by: delta)
        refresh()
    }

    func trash(_ workspace: Library.Workspace, in window: EditorWindowController?) {
        guard !workspace.isLinked, workspaces.count > 1, let other = workspaces.first(where: { $0 != workspace }) else { return }
        let inside = library.items(in: workspace.url).map(\.url)
        select(other)
        close(inside, replacingWith: items.first?.url) { error in
            if let error { return self.report(error, "“\(workspace.name)” can't be deleted", in: window) }
            self.discardFile(workspace.url) { error in
                if let error { self.report(error, "“\(workspace.name)” can't be deleted", in: window) }
                self.refresh()
            }
        }
    }

    // MARK: Work that isn't in the library yet

    /// Gives a draft that has never been saved a file of its own in the current workspace. The draft
    /// itself is only removed by macOS once that file has been written.
    func adopt(_ document: ProjectDocument) {
        guard document.fileURL == nil, let current else { return }
        let kind = document.model.project.kind
        guard let url = try? library.freeURL(for: document.displayName ?? "Untitled", kind: kind, in: current.url) else { return }
        document.save(to: url, ofType: ProjectDocument.typeName(for: kind), for: .saveOperation) { error in
            if let error { document.model.say("Couldn't add this to the library: \(error.localizedDescription)", problem: true) }
            self.refresh()
        }
    }

    // MARK: Problems

    func report(_ error: Error, _ title: String, in window: EditorWindowController?) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        if let window = window?.window { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }
}

/// The way out to Finder. Replaced in tests, so that they don't open windows all over the screen.
enum Finder {
    static var show: ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }
    static var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
}

extension Result where Failure == Error {
    fileprivate var failure: Error? { if case .failure(let error) = self { error } else { nil } }
}
