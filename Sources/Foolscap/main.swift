import AppKit
import FoolscapCore

// Before anything reads the settings. Debug builds have settings of their own, and start empty.
if Bundle.main.bundleIdentifier == "local.foolscap" {
    FormerName.carryOver(settings: UserDefaults.standard.persistentDomain(forName: FormerName.identifier) ?? [:], into: .standard,
                         support: .applicationSupportDirectory, movies: .moviesDirectory, symbols: ProjectKind.allCases.map(SymbolStore.fileName))
}

let app = NSApplication.shared
_ = DocumentController()  // The first one becomes the shared one.
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
