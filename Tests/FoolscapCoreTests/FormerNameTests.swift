import FoolscapCore
import Foundation
import Testing

/// The app was called SketchApp once. Nobody should lose anything because of that.
@Suite struct FormerNameTests {
    private let files = FileManager.default

    private func withHome(_ body: (_ home: URL, _ store: UserDefaults) throws -> Void) throws {
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let home = folder.appendingPathComponent("Home")
        try files.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        // With a path for a name, settings are kept there instead of among the real ones.
        let store = try #require(UserDefaults(suiteName: folder.appendingPathComponent("settings").path))
        try body(home, store)
    }

    private func carry(_ settings: [String: Any], _ home: URL, _ store: UserDefaults) {
        FormerName.carryOver(settings: settings, into: store, support: home.appendingPathComponent("Support"),
                             movies: home.appendingPathComponent("Movies"), symbols: ["Sketch symbols.json", "Video symbols.json"])
    }

    @Test func settingsAndSymbolsAreCopied() throws {
        try withHome { home, store in
            let old = home.appendingPathComponent("Support/SketchApp/Sketch symbols.json")
            try files.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("[1]".utf8).write(to: old)
            store.set("mine", forKey: "accent")
            carry(["theme": "chalk", "accent": "old", "libraryRoot": "/Users/ada/Documents/Sketches", "pen": Data([1, 2])], home, store)

            #expect(store.string(forKey: "theme") == "chalk" && store.data(forKey: "pen") == Data([1, 2]))
            #expect(store.string(forKey: "accent") == "mine")
            #expect(store.string(forKey: "libraryRoot") == "/Users/ada/Documents/Sketches")
            let new = home.appendingPathComponent("Support/Foolscap/Sketch symbols.json")
            #expect(try Data(contentsOf: new) == Data("[1]".utf8))
            #expect(files.fileExists(atPath: old.path))

            // Only once: what is changed or removed afterwards stays that way.
            store.removeObject(forKey: "theme")
            try files.removeItem(at: new)
            carry(["theme": "chalk"], home, store)
            #expect(store.string(forKey: "theme") == nil && !files.fileExists(atPath: new.path))
        }
    }

    @Test func aLibraryInTheStandardFolderIsFoundAgain() throws {
        try withHome { home, store in
            let library = home.appendingPathComponent("Movies/SketchApp Library")
            try files.createDirectory(at: library, withIntermediateDirectories: true)
            carry([:], home, store)
            #expect(store.string(forKey: "libraryRoot") == library.path)
        }
    }

    @Test func aNewUserStartsAfresh() throws {
        try withHome { home, store in
            carry([:], home, store)
            #expect(store.string(forKey: "libraryRoot") == nil)
            let made = try files.contentsOfDirectory(atPath: home.path)
            #expect(made.isEmpty)
        }
    }

    @Test func symbolsThatCannotBeCopiedAreTriedAgain() throws {
        try withHome { home, store in
            let old = home.appendingPathComponent("Support/SketchApp/Video symbols.json"), new = home.appendingPathComponent("Support/Foolscap")
            try files.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("[2]".utf8).write(to: old)
            try Data().write(to: new)  // A file where the folder should go.
            carry([:], home, store)
            try files.removeItem(at: new)
            carry([:], home, store)
            #expect(files.fileExists(atPath: new.appendingPathComponent("Video symbols.json").path))
        }
    }

    @Test func videosWithTheOldEndingStayWhatTheyAre() throws {
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let library = Library(root: root)
        let workspace = try library.createWorkspace("Work").url
        let old = workspace.appendingPathComponent("Euler.sketchapp")
        try ProjectFile.write(Project(), to: old)

        #expect(library.items(in: workspace).map(\.name) == ["Euler"] && library.items(in: workspace)[0].kind == .clips)
        #expect(try library.renamedURL(old, to: "Gauss").lastPathComponent == "Gauss.sketchapp")
        // One name, whatever the ending.
        #expect(try library.create(Project(), name: "Euler", in: workspace).lastPathComponent == "Euler 2.foolscap")
        #expect(try library.duplicate(old).lastPathComponent == "Euler copy.foolscap")
    }
}
