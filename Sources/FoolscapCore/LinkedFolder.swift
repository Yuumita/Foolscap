import Foundation

/// A workspace that isn't in the library's own folder. Remembered in a way that finds it again after it
/// was moved or renamed in Finder.
public struct LinkedFolder: Codable, Equatable {
    /// Where it was last seen.
    public private(set) var path: String
    private var bookmark: Data?

    public init(_ url: URL) {
        path = Library.plain(url).path
        bookmark = try? url.bookmarkData()
    }

    public var name: String { (path as NSString).lastPathComponent }

    /// Where the folder is now, or nil if it can't be reached: deleted, in the Trash, or on a disk that isn't connected.
    /// - Parameter elsewhere: whether to look for it on the whole disk if it isn't where it was.
    public mutating func find(elsewhere: Bool = true) -> URL? {
        if Self.isFolder(path) { return URL(fileURLWithPath: path, isDirectory: true) }
        var isStale = false
        guard elsewhere, let bookmark, let found = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &isStale) else { return nil }
        let now = Library.plain(found)
        guard Self.isFolder(now.path), !now.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" }) else { return nil }
        self = LinkedFolder(now)
        return now
    }

    private static func isFolder(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
    }
}
