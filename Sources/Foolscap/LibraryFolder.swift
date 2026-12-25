import AppKit
import FoolscapCore

/// Where everything is kept: the question at the very first start, and what to do if the folder can't be opened.
/// macOS itself asks for permission when an app first opens a folder like Documents. A folder that was picked in
/// a panel is allowed at once.
enum LibraryFolder {
    enum Trouble { case missing, forbidden }

    /// Replaced in tests, which can't click through a panel.
    static var choose: (_ message: String, _ prompt: String, _ start: URL?) -> URL? = { message, prompt, start in
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = message
        panel.prompt = prompt
        panel.directoryURL = start
        return panel.runModal() == .OK ? panel.url : nil
    }
    static var openSystemSettings: () -> Void = {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") { NSWorkspace.shared.open(url) }
    }

    /// Nothing was ever kept here. Once there is a library, or a folder was chosen, this is over.
    static func isFirstStart(chosen: String?, standard: URL) -> Bool {
        chosen == nil && !FileManager.default.fileExists(atPath: standard.path)
    }

    static let isFirstStart: Bool = {
        #if DEBUG
        if Harness.folder != nil { return false }
        #endif
        return isFirstStart(chosen: UserDefaults.standard.string(forKey: "libraryRoot"), standard: LibraryModel.defaultRoot)
    }()
    private static var hasWelcomed = false
    /// The question comes before anything makes folders.
    static var isWaiting: Bool { isFirstStart && !hasWelcomed }

    /// Asks where to keep things.
    /// - Parameter use: tries a folder, and says what is wrong with it if it doesn't work.
    static func welcome(standard: URL, use: (URL) -> Error?) {
        hasWelcomed = true
        var folder = standard
        while true {
            let alert = NSAlert()
            alert.messageText = "Welcome to Foolscap"
            alert.informativeText = """
                What you write is saved by itself, as ordinary files in this folder:

                \(short(folder))

                You can change it later in Settings, and add workspaces in other folders. If macOS asks whether Foolscap may use a folder, choose Allow.
                """
            alert.addButton(withTitle: "Start")
            alert.addButton(withTitle: "Choose Another Folder…")
            if alert.runModal() == .alertFirstButtonReturn {
                guard let error = use(folder) else { return }
                let problem = NSAlert()
                problem.alertStyle = .warning
                problem.messageText = "“\(folder.lastPathComponent)” can’t be used"
                problem.informativeText = error.localizedDescription
                problem.runModal()
            } else if let chosen = choose("Choose the folder that holds your workspaces.", "Use This Folder", folder.deletingLastPathComponent()) {
                folder = chosen
            }
        }
    }

    /// Says why the library can't be shown, instead of showing an empty one.
    /// - Returns: whether it can be shown now.
    static func resolve(_ library: LibraryModel) -> Bool {
        while let trouble = library.trouble {
            let alert = NSAlert(), name = library.root.lastPathComponent
            alert.alertStyle = .warning
            switch trouble {
            case .missing:
                alert.messageText = "“\(name)” can’t be found"
                alert.informativeText = "Your workspaces were in \(short(library.root)). If that is on a disk that isn’t connected, connect it and try again."
                alert.addButton(withTitle: "Try Again")
            case .forbidden:
                alert.messageText = "Foolscap may not open “\(name)”"
                alert.informativeText = "Your workspaces are in \(short(library.root)). Allow Foolscap to use that folder in System Settings, under Privacy & Security, Files & Folders. Then open Foolscap again."
                alert.addButton(withTitle: "Open System Settings")
            }
            alert.addButton(withTitle: "Choose Another Folder…")
            alert.addButton(withTitle: "Quit")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                if trouble == .forbidden {
                    openSystemSettings()
                    return false
                }
            case .alertSecondButtonReturn:
                if let chosen = choose("Choose the folder that holds your workspaces.", "Use This Folder", nil) { library.use(root: chosen) }
            default:
                NSApp.terminate(nil)
                return false
            }
        }
        return true
    }

    static func short(_ url: URL) -> String { (url.path as NSString).abbreviatingWithTildeInPath }
}
