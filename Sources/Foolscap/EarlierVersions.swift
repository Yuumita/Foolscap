import AppKit
import FoolscapCore

/// macOS keeps earlier versions of every file as it is saved. This menu lists those of the file in
/// front, the latest first. Choosing one opens it as a file of its own, so nothing is ever replaced.
final class EarlierVersions: NSObject, NSMenuDelegate {
    static let shared = EarlierVersions()
    /// The window whose file the menu is about.
    var window: () -> EditorWindowController? = { nil }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let window = window(), url = window?.model.fileURL
        let versions = url.map(Self.versions) ?? []
        for version in versions.prefix(40) {
            guard let url, let date = version.modificationDate else { continue }
            menu.addItem(ActionItem(title: Self.shown.string(from: date)) { [weak window] in LibraryModel.shared.openCopy(of: version, of: url, in: window) })
        }
        if menu.items.isEmpty {
            let none = NSMenuItem(title: "No earlier versions yet", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
    }

    static func versions(of url: URL) -> [NSFileVersion] {
        (NSFileVersion.otherVersionsOfItem(at: url) ?? []).filter(\.hasLocalContents)
            .sorted { ($0.modificationDate ?? .distantPast) > ($1.modificationDate ?? .distantPast) }
    }

    private static let shown: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    /// For the name of the copy. A file name can't have a colon.
    static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("dMMMjmm")
        return formatter.string(from: date).replacingOccurrences(of: ":", with: ".").replacingOccurrences(of: "\u{202F}", with: " ")
    }
}

extension LibraryModel {
    func openCopy(of version: NSFileVersion, of url: URL, in window: EditorWindowController?) {
        let name = url.deletingPathExtension().lastPathComponent
        do {
            // Next to the file, or in the current workspace if it is from somewhere else.
            guard let workspace = library.workspace(containing: url) ?? current else { throw CocoaError(.fileNoSuchFile) }
            let copy = try library.duplicate(version.url, name: "\(name) (\(EarlierVersions.stamp(version.modificationDate ?? Date())))", in: workspace.url)
            refresh()
            open(copy, in: window, then: { $0.model.say("An earlier version of “\(name)”. The file itself is as it was.") })
        } catch { report(error, "This version can't be opened", in: window) }
    }
}
