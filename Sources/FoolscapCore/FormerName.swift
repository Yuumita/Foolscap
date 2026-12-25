import Foundation

/// This app was called SketchApp up to its version 4.1, and starts again at 0.8 as Foolscap. Whoever used it then finds everything as it was.
/// Settings and symbols are copied, and the library stays in its folder: nothing is moved or removed.
public enum FormerName {
    public static let identifier = "local.sketchapp"
    /// How videos ended. They still open, and keep their name.
    public static let videoExtension = "sketchapp"
    private static let done = "carriedOver"

    /// Runs once, before anything reads the settings.
    /// - Parameters:
    ///   - settings: what the app remembered under its old name, if it was ever used here.
    ///   - symbols: the names of the files to copy from one Application Support folder to the other.
    public static func carryOver(settings: [String: Any], into store: UserDefaults, support: URL, movies: URL, symbols: [String]) {
        guard !store.bool(forKey: done) else { return }
        let files = FileManager.default

        for (key, value) in settings where store.object(forKey: key) == nil { store.set(value, forKey: key) }

        // Nobody chose a folder, so the library is in the standard one, which has the old name.
        let library = movies.appendingPathComponent("SketchApp Library")
        if store.string(forKey: "libraryRoot") == nil, files.fileExists(atPath: library.path),
            !files.fileExists(atPath: movies.appendingPathComponent("Foolscap Library").path) {
            store.set(library.path, forKey: "libraryRoot")
        }

        var isComplete = true
        let new = support.appendingPathComponent("Foolscap", isDirectory: true)
        for name in symbols {
            let old = support.appendingPathComponent("SketchApp/\(name)"), copy = new.appendingPathComponent(name)
            guard files.fileExists(atPath: old.path), !files.fileExists(atPath: copy.path) else { continue }
            do {
                try files.createDirectory(at: new, withIntermediateDirectories: true)
                try files.copyItem(at: old, to: copy)
            } catch { isComplete = false }  // Tried again at the next start.
        }
        if isComplete { store.set(true, forKey: done) }
    }
}
