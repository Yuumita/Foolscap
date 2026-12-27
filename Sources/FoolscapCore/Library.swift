import Foundation

/// The library on disk: a folder of workspaces, each a folder of files, and any other folders you want to
/// work in. Nothing is hidden in a database, so everything can be reached, backed up and repaired with Finder.
public final class Library {
    public struct Workspace: Identifiable, Equatable, Hashable {
        public var url: URL
        /// Index into the interface's tag colours.
        public var tint: Int
        /// Not in the library's own folder, but anywhere else on the disk.
        public var isLinked = false
        public var name: String { url.lastPathComponent }
        /// What it is remembered by.
        public var id: String { isLinked ? url.path : url.lastPathComponent }
    }

    public struct Item: Identifiable, Equatable, Hashable {
        public var url: URL
        public var kind: ProjectKind
        public var created: Date
        public var modified: Date
        public var name: String { url.deletingPathExtension().lastPathComponent }
        public var id: String { url.path }
    }

    public enum Order: String, CaseIterable, Identifiable {
        case created, modified, name
        public var id: String { rawValue }
    }

    public enum LibraryError: LocalizedError {
        case nameTaken(String)
        case badName
        case isLibrary(String)
        case notWritable(String)

        public var errorDescription: String? {
            switch self {
            case .nameTaken(let name): "There is already something called “\(name)” here."
            case .badName: "That name can't be used."
            case .isLibrary(let name): "“\(name)” is the folder that holds your workspaces. Choose another one, or a folder inside it."
            case .notWritable(let name): "Foolscap can't save anything in “\(name)”."
            }
        }
    }

    public let root: URL
    /// Workspaces in other places.
    public var linked: [URL] { didSet { linked = linked.map(Self.plain) } }
    private let files = FileManager.default

    /// The order and colour of workspaces, and the order of files in them. Purely cosmetic: losing this file loses nothing else.
    private struct Notes: Codable {
        var order: [String] = []
        var tints: [String: Int] = [:]
        /// By workspace. Missing in notes from before version 0.10.
        var arrangements: [String: Arrangement]?
    }
    private struct Arrangement: Codable {
        var names: [String]
        /// Kept while the list is sorted in another way, to come back to.
        var isUsed = true
    }
    private var notesURL: URL { root.appendingPathComponent(".library.json") }

    public init(root: URL, linked: [URL] = []) {
        self.root = Self.plain(root)
        self.linked = linked.map(Self.plain)
    }

    /// Without links and trailing slashes, so that paths compare reliably.
    static func plain(_ url: URL) -> URL { URL(fileURLWithPath: url.resolvingSymlinksInPath().path, isDirectory: true) }

    /// Whether macOS lets us look into the folder. It asks the first time for places like Documents.
    public var isReadable: Bool { (try? files.contentsOfDirectory(atPath: root.path)) != nil }

    private func readNotes() -> Notes {
        (try? Data(contentsOf: notesURL)).flatMap { try? JSONDecoder().decode(Notes.self, from: $0) } ?? Notes()
    }

    private func writeNotes(_ notes: Notes) {
        try? JSONEncoder().encode(notes).write(to: notesURL, options: .atomic)
    }

    // MARK: Reading

    public static func fileExtension(for kind: ProjectKind) -> String { kind == .clips ? "foolscap" : "sketchpad" }

    public static func kind(of url: URL) -> ProjectKind? {
        switch url.pathExtension.lowercased() {
        case "foolscap", "sketchapp": .clips  // How videos ended before version 0.8.
        case "sketchpad": .sketch
        default: nil
        }
    }

    public func workspaces() -> [Workspace] {
        let notes = readNotes()
        let folders = (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey],
                                                      options: [.skipsHiddenFiles])) ?? []
        let own = folders.map { Workspace(url: folder($0.lastPathComponent), tint: 0) }
        let others = linked.map { Workspace(url: $0, tint: 0, isLinked: true) }.filter { other in other.url.path != root.path && !own.contains { $0.url.path == other.url.path } }
        return (own + others)
            .compactMap { workspace -> (Workspace, Int, Date)? in
                // Asked anew each time: a URL remembers what it has seen.
                var url = workspace.url
                url.removeAllCachedResourceValues()
                guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .creationDateKey]), values.isDirectory == true else { return nil }
                var workspace = workspace
                workspace.tint = notes.tints[workspace.id] ?? 0
                return (workspace, notes.order.firstIndex(of: workspace.id) ?? .max, values.creationDate ?? .distantPast)
            }
            .sorted { ($0.1, $0.2, $0.0.name) < ($1.1, $1.2, $1.0.name) }
            .map(\.0)
    }

    private func folder(_ name: String) -> URL { root.appendingPathComponent(name, isDirectory: true) }

    public func items(in workspace: URL, order: Order = .created) -> [Item] {
        let keys: Set<URLResourceKey> = [.creationDateKey, .contentModificationDateKey]
        let found = (try? files.contentsOfDirectory(at: workspace, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
        let names = Set(found.map(\.lastPathComponent))
        let items = found.compactMap { url -> Item? in
            guard let kind = Self.kind(of: url) else { return nil }
            // While saving, macOS can keep the old version next to the new one for a moment, as "Name~".
            // Without the new one, it is the only version there is.
            let name = url.deletingPathExtension().lastPathComponent
            if name.hasSuffix("~"), names.contains(name.dropLast() + "." + url.pathExtension) { return nil }
            let values = try? url.resourceValues(forKeys: keys)
            return Item(url: workspace.appendingPathComponent(url.lastPathComponent), kind: kind,
                        created: values?.creationDate ?? .distantPast, modified: values?.contentModificationDate ?? .distantPast)
        }
        return items.sorted { a, b in
            switch order {
            case .created: (b.created, a.name) < (a.created, b.name)
            case .modified: (b.modified, a.name) < (a.modified, b.name)
            case .name: a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }

    // MARK: An order of your own

    private func id(of workspace: URL) -> String {
        workspace.deletingLastPathComponent().path == root.path ? workspace.lastPathComponent : workspace.path
    }

    public func isArranged(_ workspace: URL) -> Bool { readNotes().arrangements?[id(of: workspace)]?.isUsed == true }

    /// The files in the order they were put in, or else sorted by `order`. Files that are new since then come first.
    public func arrangedItems(in workspace: URL, otherwise order: Order) -> [Item] {
        guard let own = readNotes().arrangements?[id(of: workspace)], own.isUsed else { return items(in: workspace, order: order) }
        let places = Dictionary(own.names.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return items(in: workspace).enumerated()
            .sorted { (places[$0.element.url.lastPathComponent] ?? -1, $0.offset) < (places[$1.element.url.lastPathComponent] ?? -1, $1.offset) }
            .map(\.element)
    }

    /// Keeps the files of a workspace in this order from now on.
    public func arrange(_ items: [Item], in workspace: URL) {
        var notes = readNotes()
        notes.arrangements = (notes.arrangements ?? [:]).merging([id(of: workspace): Arrangement(names: items.map(\.url.lastPathComponent))]) { $1 }
        writeNotes(notes)
    }

    /// Goes back to the order the files were put in, or to sorting them.
    /// - Returns: false if they never were put in any.
    @discardableResult
    public func useArrangement(_ isUsed: Bool, in workspace: URL) -> Bool {
        var notes = readNotes()
        guard notes.arrangements?[id(of: workspace)] != nil else { return false }
        notes.arrangements?[id(of: workspace)]?.isUsed = isUsed
        writeNotes(notes)
        return true
    }

    /// A renamed file keeps its place in the list.
    public func itemMoved(from old: URL, to new: URL) {
        let home = id(of: old.deletingLastPathComponent())
        var notes = readNotes()
        guard let i = notes.arrangements?[home]?.names.firstIndex(of: old.lastPathComponent) else { return }
        if new.deletingLastPathComponent().path == old.deletingLastPathComponent().path { notes.arrangements?[home]?.names[i] = new.lastPathComponent }
        else { notes.arrangements?[home]?.names.remove(at: i) }
        writeNotes(notes)
    }

    /// The workspace a file lives in, or nil if it is somewhere else on the disk.
    public func workspace(containing url: URL) -> Workspace? {
        let parent = url.resolvingSymlinksInPath().deletingLastPathComponent()
        return workspaces().first { $0.url.path == parent.path }
    }

    // MARK: Names

    /// Without the invisible joiners that hold some emoji and scripts together, which Foundation counts as well.
    public static let controlCharacters = CharacterSet(charactersIn: "\u{0}"..."\u{1F}").union(CharacterSet(charactersIn: "\u{7F}"..."\u{9F}")).union(.newlines)

    static func clean(_ name: String) throws -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(controlCharacters))
            .joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !cleaned.hasPrefix(".") else { throw LibraryError.badName }
        return cleaned.shortened(to: 120).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isTaken(_ name: String, in folder: URL) -> Bool {
        // Whatever its kind, two things with one name would be confusing, and the disk ignores case.
        let existing = (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
        return existing.contains { file in
            guard !file.hasPrefix(".") else { return false }
            let isItem = Self.kind(of: URL(fileURLWithPath: file)) != nil
            return (isItem ? (file as NSString).deletingPathExtension : file).caseInsensitiveCompare(name) == .orderedSame
        }
    }

    private func freeName(_ base: String, in folder: URL) -> String {
        guard isTaken(base, in: folder) else { return base }
        return (2...).lazy.map { "\(base) \($0)" }.first { !self.isTaken($0, in: folder) }!
    }

    // MARK: Workspaces

    @discardableResult
    public func createWorkspace(_ name: String) throws -> Workspace {
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let name = freeName(try Self.clean(name), in: root)
        try files.createDirectory(at: folder(name), withIntermediateDirectories: false)
        return introduce(Workspace(url: folder(name), tint: 0))
    }

    /// Makes a folder for a new workspace somewhere else, and adds that.
    public func createWorkspace(_ name: String, in place: URL) throws -> Workspace {
        let place = Self.plain(place)
        if place.path == root.path { return try createWorkspace(name) }
        let url = place.appendingPathComponent(freeName(try Self.clean(name), in: place), isDirectory: true)
        try files.createDirectory(at: url, withIntermediateDirectories: false)
        return try link(url)
    }

    /// Makes a folder anywhere on the disk a workspace. Nothing in it is moved or changed.
    @discardableResult
    public func link(_ url: URL) throws -> Workspace {
        let url = Self.plain(url)
        guard url.path != root.path else { throw LibraryError.isLibrary(url.lastPathComponent) }
        if let known = workspaces().first(where: { $0.url.path == url.path }) { return known }
        guard (try? files.contentsOfDirectory(atPath: url.path)) != nil, files.isWritableFile(atPath: url.path) else { throw LibraryError.notWritable(url.lastPathComponent) }
        linked.append(url)
        return introduce(Workspace(url: url, tint: 0, isLinked: true))
    }

    /// Takes a folder off the list. It stays where it is, with everything in it.
    public func unlink(_ workspace: Workspace) {
        guard workspace.isLinked else { return }
        linked.removeAll { $0.path == workspace.url.path }
        var notes = readNotes()
        notes.order.removeAll { $0 == workspace.id }
        notes.tints[workspace.id] = nil
        notes.arrangements?[workspace.id] = nil
        writeNotes(notes)
    }

    /// Follows a linked folder that was moved in Finder, so that it keeps its colour and its place in the list.
    public func linkMoved(from old: URL, to new: URL) {
        // The old one is gone, so nothing more can be found out about it.
        let new = Self.plain(new)
        linked = linked.map { $0.path == old.path ? new : $0 }
        var notes = readNotes()
        notes.order = notes.order.map { $0 == old.path ? new.path : $0 }
        if let tint = notes.tints.removeValue(forKey: old.path) { notes.tints[new.path] = tint }
        if let own = notes.arrangements?.removeValue(forKey: old.path) { notes.arrangements?[new.path] = own }
        writeNotes(notes)
    }

    /// Puts a new workspace at the end of the list, in a colour that isn't used yet.
    private func introduce(_ workspace: Workspace) -> Workspace {
        let others = workspaces().filter { $0.id != workspace.id }, used = Set(others.map(\.tint))
        var notes = readNotes(), workspace = workspace
        notes.order = others.map(\.id) + [workspace.id]
        workspace.tint = (0..<8).first { !used.contains($0) } ?? notes.order.count % 8
        notes.tints[workspace.id] = workspace.tint
        // Of an earlier one with the same name.
        notes.arrangements?[workspace.id] = nil
        writeNotes(notes)
        return workspace
    }

    /// Call it off the main thread while files from the workspace are open: they answer on the main thread.
    /// A linked one has to be put into `linked` under its new name afterwards.
    public func renameWorkspace(_ workspace: Workspace, to name: String) throws -> Workspace {
        let name = try Self.clean(name), place = workspace.url.deletingLastPathComponent()
        guard name != workspace.name else { return workspace }
        if name.caseInsensitiveCompare(workspace.name) != .orderedSame, isTaken(name, in: place) {
            throw LibraryError.nameTaken(name)
        }
        let target = place.appendingPathComponent(name, isDirectory: true), renamed = Workspace(url: target, tint: workspace.tint, isLinked: workspace.isLinked)
        var notes = readNotes()
        notes.order = workspaces().map { $0.id == workspace.id ? renamed.id : $0.id }
        notes.tints[renamed.id] = notes.tints.removeValue(forKey: workspace.id)
        if let own = notes.arrangements?.removeValue(forKey: workspace.id) { notes.arrangements?[renamed.id] = own }
        // Coordinated, so that files open from this folder are told where they went and keep saving there.
        let coordinator = NSFileCoordinator()
        var refused: NSError?
        var failure: Error?
        coordinator.coordinate(writingItemAt: workspace.url, options: .forMoving, writingItemAt: target, options: [], error: &refused) { from, to in
            do {
                try files.moveItem(at: from, to: to)
                coordinator.item(at: from, didMoveTo: to)
            } catch { failure = error }
        }
        if let problem = failure ?? refused { throw problem }
        writeNotes(notes)
        return renamed
    }

    public func setTint(_ tint: Int, of workspace: Workspace) {
        var notes = readNotes()
        notes.tints[workspace.id] = tint
        writeNotes(notes)
    }

    public func moveWorkspace(_ workspace: Workspace, by delta: Int) {
        var ids = workspaces().map(\.id)
        guard let i = ids.firstIndex(of: workspace.id), ids.indices.contains(i + delta) else { return }
        ids.swapAt(i, i + delta)
        var notes = readNotes()
        notes.order = ids
        writeNotes(notes)
    }

    /// Clears away what a crash or a power cut in the middle of saving leaves behind: the version that
    /// was being written, or the one it had just replaced, as "Name.sketchpad.sb-12345-abcdef". If it
    /// is needed because the file itself is missing or damaged, it becomes a file again.
    /// - Parameter discard: gets what isn't needed.
    /// - Returns: files that could be rescued.
    @discardableResult
    public func tidy(olderThan age: TimeInterval = 60, discard: (URL) -> Void) -> [URL] {
        var rescued: [URL] = []
        for workspace in workspaces() {
            for name in (try? files.contentsOfDirectory(atPath: workspace.url.path)) ?? [] {
                let left = workspace.url.appendingPathComponent(name)
                // It may belong to a save that is still going on.
                guard let changed = (try? files.attributesOfItem(atPath: left.path))?[.modificationDate] as? Date, changed.timeIntervalSinceNow < -age else { continue }
                if name.hasPrefix("."), name.hasSuffix(".new") {
                    discard(left)
                    continue
                }
                guard let end = name.range(of: #"\.sb-[0-9a-fA-F]+-[A-Za-z0-9]+$"#, options: .regularExpression) else { continue }
                let original = workspace.url.appendingPathComponent(String(name[..<end.lowerBound]))
                guard let kind = Self.kind(of: original) else { continue }
                if (try? ProjectFile.read(original)) != nil {
                    discard(left)
                } else if (try? ProjectFile.read(left)) != nil {
                    let title = original.deletingPathExtension().lastPathComponent
                    let isMissing = !files.fileExists(atPath: original.path)
                    guard let target = isMissing ? original : try? freeURL(for: title + " (rescued)", kind: kind, in: workspace.url),
                        (try? files.moveItem(at: left, to: target)) != nil else { continue }
                    rescued.append(target)
                }
            }
        }
        return rescued
    }

    // MARK: Items

    /// Where a new file called `name` would go, with a number added if the name is taken.
    public func freeURL(for name: String, kind: ProjectKind, in workspace: URL) throws -> URL {
        workspace.appendingPathComponent(freeName(try Self.clean(name), in: workspace)).appendingPathExtension(Self.fileExtension(for: kind))
    }

    @discardableResult
    public func create(_ project: Project, name: String, in workspace: URL) throws -> URL {
        let url = try freeURL(for: name, kind: project.kind, in: workspace)
        // Under a hidden name at first, so that half a file never shows up, not even if the disk is full.
        let draft = workspace.appendingPathComponent(".\(UUID().uuidString).new")
        do {
            try ProjectFile.write(project, to: draft)
            try files.moveItem(at: draft, to: url)
        } catch {
            try? files.removeItem(at: draft)
            throw error
        }
        return url
    }

    /// Where a file would end up under a new name, after checking that the name is free.
    public func renamedURL(_ item: URL, to name: String) throws -> URL {
        let name = try Self.clean(name)
        let folder = item.deletingLastPathComponent()
        if name.caseInsensitiveCompare(item.deletingPathExtension().lastPathComponent) != .orderedSame, isTaken(name, in: folder) {
            throw LibraryError.nameTaken(name)
        }
        return folder.appendingPathComponent(name).appendingPathExtension(item.pathExtension)
    }

    /// A copy that doesn't share the original's exported files, so neither overwrites the other's clips.
    @discardableResult
    public func duplicate(_ item: URL) throws -> URL {
        try duplicate(item, name: item.deletingPathExtension().lastPathComponent + " copy", in: item.deletingLastPathComponent())
    }

    public func duplicate(_ item: URL, name: String, in workspace: URL) throws -> URL {
        var project = try ProjectFile.read(item)
        project.exportFolder = nil
        project.exports = [:]
        return try create(project, name: name, in: workspace)
    }
}
