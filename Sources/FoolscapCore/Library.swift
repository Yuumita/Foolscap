import Foundation

/// The library on disk: a folder of workspaces, each a folder of files. Nothing is hidden in a
/// database, so everything can be reached, backed up and repaired with Finder.
public final class Library {
    public struct Workspace: Identifiable, Equatable, Hashable {
        public var url: URL
        /// Index into the interface's tag colours.
        public var tint: Int
        public var name: String { url.lastPathComponent }
        public var id: String { url.lastPathComponent }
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

        public var errorDescription: String? {
            switch self {
            case .nameTaken(let name): "There is already something called “\(name)” here."
            case .badName: "That name can't be used."
            }
        }
    }

    public let root: URL
    private let files = FileManager.default

    /// The order and colour of workspaces. Purely cosmetic: losing this file loses nothing else.
    private struct Notes: Codable {
        var order: [String] = []
        var tints: [String: Int] = [:]
    }
    private var notesURL: URL { root.appendingPathComponent(".library.json") }

    public init(root: URL) {
        // Without links and trailing slashes, so that paths compare reliably.
        self.root = URL(fileURLWithPath: root.resolvingSymlinksInPath().path, isDirectory: true)
    }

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
        case "foolscap", FormerName.videoExtension: .clips
        case "sketchpad": .sketch
        default: nil
        }
    }

    public func workspaces() -> [Workspace] {
        let notes = readNotes()
        let folders = (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey],
                                                      options: [.skipsHiddenFiles])) ?? []
        return folders
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map { url -> (Workspace, Int, Date) in
                let name = url.lastPathComponent
                let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return (Workspace(url: folder(name), tint: notes.tints[name] ?? 0), notes.order.firstIndex(of: name) ?? .max, created)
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
        var notes = readNotes()
        notes.order = workspaces().map(\.name) + [name]
        let used = Set(workspaces().map(\.tint))
        notes.tints[name] = (0..<8).first { !used.contains($0) } ?? notes.order.count % 8
        try files.createDirectory(at: folder(name), withIntermediateDirectories: false)
        writeNotes(notes)
        return Workspace(url: folder(name), tint: notes.tints[name] ?? 0)
    }

    /// Call it off the main thread while files from the workspace are open: they answer on the main thread.
    public func renameWorkspace(_ workspace: Workspace, to name: String) throws -> Workspace {
        let name = try Self.clean(name)
        guard name != workspace.name else { return workspace }
        if name.caseInsensitiveCompare(workspace.name) != .orderedSame, isTaken(name, in: root) {
            throw LibraryError.nameTaken(name)
        }
        var notes = readNotes()
        notes.order = workspaces().map { $0.name == workspace.name ? name : $0.name }
        notes.tints[name] = notes.tints.removeValue(forKey: workspace.name)
        // Coordinated, so that files open from this folder are told where they went and keep saving there.
        let coordinator = NSFileCoordinator()
        var refused: NSError?
        var failure: Error?
        coordinator.coordinate(writingItemAt: workspace.url, options: .forMoving, writingItemAt: folder(name), options: [], error: &refused) { from, to in
            do {
                try files.moveItem(at: from, to: to)
                coordinator.item(at: from, didMoveTo: to)
            } catch { failure = error }
        }
        if let problem = failure ?? refused { throw problem }
        writeNotes(notes)
        return Workspace(url: folder(name), tint: workspace.tint)
    }

    public func setTint(_ tint: Int, of workspace: Workspace) {
        var notes = readNotes()
        notes.tints[workspace.name] = tint
        writeNotes(notes)
    }

    public func moveWorkspace(_ workspace: Workspace, by delta: Int) {
        var names = workspaces().map(\.name)
        guard let i = names.firstIndex(of: workspace.name), names.indices.contains(i + delta) else { return }
        names.swapAt(i, i + delta)
        var notes = readNotes()
        notes.order = names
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
