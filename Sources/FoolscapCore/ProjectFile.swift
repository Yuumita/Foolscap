import Foundation

/// How a project is laid out on disk.
///
/// Without pictures it is plain JSON. With pictures, they come first, exactly as they were added, and
/// the JSON follows. A picture never changes, so saving can take over everything before the JSON from
/// the previous version without writing it again. That matters: a sketch on top of a textbook would
/// otherwise put the whole book on the disk every few seconds.
///
///     magic | picture files | project as JSON | list of files as JSON | both lengths | magic
public enum ProjectFile {
    private static let magic = Data("SKETCH5\n".utf8)

    /// Where one picture file lies.
    private struct Entry: Codable, Equatable {
        var id: String
        var kind: PictureFile.Kind
        var offset: Int
        var length: Int
    }

    /// The same content always gives the same bytes.
    private static func json(_ content: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // One impossible number must not keep everything else from being saved.
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return try encoder.encode(content)
    }

    /// Everything after the picture files.
    private static func tail(_ project: Project, _ entries: [Entry]) throws -> Data {
        let json = try json(project), list = try self.json(entries)
        var tail = json + list
        for length in [json.count, list.count] { withUnsafeBytes(of: UInt64(length).littleEndian) { tail.append(contentsOf: $0) } }
        return tail + magic
    }

    // MARK: Reading

    private struct Layout {
        var entries: [Entry]
        /// Where the project begins, which is where the last picture ends.
        var project: Range<Int>
    }

    /// - Returns: nil if there are no pictures, and the whole file is JSON.
    private static func layout(of data: Data) throws -> Layout? {
        guard data.count >= magic.count, data.prefix(magic.count) == magic else { return nil }
        let end = data.count - magic.count - 16
        guard end >= magic.count, data.suffix(magic.count) == magic else { throw ProjectError.damaged }
        func length(_ i: Int) -> Int? {
            let at = data.startIndex + end + i * 8
            return Int(exactly: data[at..<at + 8].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
        }
        guard let project = length(0), let list = length(1), list <= end, project <= end - list, end - list - project >= magic.count
        else { throw ProjectError.damaged }
        let start = data.startIndex
        guard let entries = try? JSONDecoder().decode([Entry].self, from: data[start + end - list..<start + end]) else { throw ProjectError.damaged }
        let first = end - list - project
        guard entries.allSatisfy({ $0.offset >= magic.count && $0.length > 0 && $0.length <= first && $0.offset <= first - $0.length })
        else { throw ProjectError.damaged }
        return Layout(entries: entries, project: first..<end - list)
    }

    public static func read(_ data: Data) throws -> Project {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        guard let layout = try layout(of: data) else { return try decoder.decode(Project.self, from: data) }
        let start = data.startIndex
        var files: [String: PictureFile] = [:]
        for entry in layout.entries {
            files[entry.id] = PictureFile(id: entry.id, kind: entry.kind, data: data[start + entry.offset..<start + entry.offset + entry.length])
        }
        decoder.userInfo[.pictureFiles] = files
        return try decoder.decode(Project.self, from: data[start + layout.project.lowerBound..<start + layout.project.upperBound])
    }

    /// Pictures stay on the disk until they are drawn.
    public static func read(_ url: URL) throws -> Project { try read(Data(contentsOf: url, options: .mappedIfSafe)) }

    // MARK: Writing

    private static func files(of project: Project) -> [PictureFile] {
        var seen: Set<String> = []
        return project.pictures.map(\.file).filter { seen.insert($0.id).inserted }
    }

    /// Lists `files` as they lie one after another from `offset` on.
    private static func entries(for files: [PictureFile], from offset: Int) -> [Entry] {
        var offset = offset
        return files.map { file in
            defer { offset += file.data.count }
            return Entry(id: file.id, kind: file.kind, offset: offset, length: file.data.count)
        }
    }

    public static func data(for project: Project) throws -> Data {
        let files = files(of: project)
        guard !files.isEmpty else { return try json(project) }
        var data = magic
        data.reserveCapacity(magic.count + files.reduce(0) { $0 + $1.data.count } + 1 << 20)
        for file in files { data.append(file.data) }
        return data + (try tail(project, entries(for: files, from: magic.count)))
    }

    /// Writes a new file. Nothing may exist at `url` yet.
    /// - Parameter old: the version saved before, if there is one. Pictures in it aren't written again.
    /// - Returns: whether that worked out.
    @discardableResult
    public static func write(_ project: Project, to url: URL, reusing old: URL? = nil) throws -> Bool {
        let files = files(of: project)
        if !files.isEmpty, let old, try extend(old, with: project, files, to: url) { return true }
        try data(for: project).write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        secure(handle)
        return false
    }

    /// The new version is about to take the place of the old one. If the power fails right then, its
    /// content must be on the disk already, or neither version would be.
    private static func secure(_ handle: FileHandle) {
        if fcntl(handle.fileDescriptor, F_BARRIERFSYNC) == -1 { fsync(handle.fileDescriptor) }
    }

    /// On Apple's file system a copy shares its content with the original, and takes no time or space.
    /// So: copy, cut off what comes after the pictures, and write that part anew.
    private static func extend(_ old: URL, with project: Project, _ files: [PictureFile], to url: URL) throws -> Bool {
        guard let data = try? Data(contentsOf: old, options: .mappedIfSafe), let layout = try? layout(of: data) else { return false }
        let kept = Set(layout.entries.map(\.id)), needed = Set(files.map(\.id))
        // Once a picture has been deleted, everything is written out once without it.
        guard kept.isSubset(of: needed), clonefile(old.path, url.path, 0) == 0 else { return false }
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            let added = files.filter { !kept.contains($0.id) }, end = layout.project.lowerBound
            try handle.truncate(atOffset: UInt64(end))
            try handle.seekToEnd()
            for file in added { try handle.write(contentsOf: file.data) }
            try handle.write(contentsOf: tail(project, layout.entries + entries(for: added, from: end)))
            secure(handle)
            return true
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}
