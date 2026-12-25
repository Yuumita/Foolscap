import AppKit
import Combine
import FoolscapCore
import SwiftUI

/// App-wide appearance, colours and the library folder (⌘,). What belongs to one file is in its
/// settings panel instead.
final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()
    private var subscription: AnyCancellable?

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 560), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Settings"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SettingsView())
        super.init(window: window)
        subscription = Preferences.shared.$colors.receive(on: RunLoop.main).sink { [weak window] _ in
            window?.appearance = NSAppearance(named: Theme.isDark ? .darkAqua : .aqua)
            window?.backgroundColor = NSColor(Preferences.shared.colors.panel)
        }
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    func show() {
        if window?.isVisible != true { window?.center() }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject private var preferences = Preferences.shared
    @ObservedObject private var library = LibraryModel.shared

    enum Page: String, CaseIterable { case appearance, colours, shortcuts, library }
    @State private var page = Page.appearance

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 6) {
                ForEach(Page.allCases, id: \.self) { entry in
                    Button(entry.rawValue.capitalized) { page = entry }
                        .buttonStyle(QuietButtonStyle(prominent: page == entry))
                        .accessibilityAddTraits(page == entry ? .isSelected : [])
                }
            }
            switch page {
            case .appearance: appearance
            case .colours: colours
            case .shortcuts: ShortcutSettings(preferences: preferences)
            case .library: files
            }
            Spacer(minLength: 0)
        }
        .font(Theme.label)
        .padding(22)
        .frame(width: 440, height: 560, alignment: .topLeading)
        .background(Theme.panel)
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        .environment(\.colorScheme, Theme.isDark ? .dark : .light)
    }

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 12) {
                ForEach(InterfaceTheme.allCases) { theme in
                    ThemeCard(theme: theme, isOn: preferences.theme == theme) { preferences.theme = theme }
                }
            }
            Row("Accent") {
                HStack(spacing: 7) {
                    ForEach(Accent.allCases) { accent in
                        Button { preferences.accent = accent } label: {
                            Circle().fill(Color(ThemeColors(preferences.theme, accent).accent)).frame(width: 16, height: 16)
                                .padding(3)
                                .overlay(Circle().strokeBorder(preferences.accent == accent ? Theme.text : .clear, lineWidth: 1.5))
                                .contentShape(.circle)
                        }
                        .buttonStyle(.plain)
                        .help(accent.rawValue.capitalized)
                        .accessibilityLabel(accent.rawValue.capitalized)
                        .accessibilityAddTraits(preferences.accent == accent ? .isSelected : [])
                    }
                }
            }
            Row("Tools") {
                Picker("", selection: $preferences.toolsOnRight) {
                    Text("On the left").tag(false)
                    Text("On the right").tag(true)
                }
            }
            Row("Pen pointer") {
                Picker("", selection: $preferences.pointer) {
                    Text("Dot in the ink colour").tag(PointerStyle.dot)
                    Text("Crosshair").tag(PointerStyle.crosshair)
                    Text("Arrow").tag(PointerStyle.arrow)
                }
            }
            Row("Lines and shapes") {
                Picker("", selection: Binding(get: { preferences.straightens ? preferences.sensitivity : nil }, set: { choice in
                    preferences.straightens = choice != nil
                    if let choice { preferences.sensitivity = choice }
                })) {
                    Text("Straighten large, clear ones").tag(Straighten.Sensitivity?.some(.low))
                    Text("Straighten what I draw").tag(Straighten.Sensitivity?.some(.medium))
                    Text("Straighten small ones too").tag(Straighten.Sensitivity?.some(.high))
                    Text("Leave as drawn").tag(Straighten.Sensitivity?.none)
                }
            }
            Row("Map and pages") {
                Picker("", selection: $preferences.mapPlace) {
                    Text("In the library panel").tag(MapPlace.library)
                    Text("In the settings panel").tag(MapPlace.settings)
                    Text("Hidden").tag(MapPlace.hidden)
                }
            }
            Row("Canvas only (Tab)") {
                Picker("", selection: $preferences.showsFocusBar) {
                    Text("Keeps a small toolbar").tag(true)
                    Text("Hides everything").tag(false)
                }
            }
        }
    }

    private var colours: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                ForEach(0..<Preferences.paletteSize, id: \.self) { i in
                    VStack(spacing: 4) {
                        Button {
                            ColourPanel.shared.open(preferences.palette[i]) { preferences.setColor(i, to: $0) }
                        } label: {
                            RoundedRectangle(cornerRadius: 7).fill(Color(preferences.palette[i]))
                                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.outline))
                                .frame(width: 34, height: 28)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .help("Change this colour")
                        .accessibilityLabel("Colour \(i + 1)")
                        Text("\(i + 1)").font(Theme.small).foregroundStyle(Theme.secondary)
                    }
                }
            }
            HStack(spacing: 6) {
                ForEach(Preferences.readyMadeColorSets) { set in
                    Button(set.name) { preferences.useColorSet(set.id) }
                        .buttonStyle(QuietButtonStyle(prominent: preferences.colorSetID == set.id))
                }
            }
            OwnColorSets(preferences: preferences)
            Text("Click a colour to change it. Changes are kept in a set of your own; the ready-made ones above never change.")
                .font(Theme.small).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text((library.root.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(Theme.secondary)
                Spacer()
                Button("Show") { Finder.open(library.root) }
                Button("Change…") { chooseFolder() }
            }
            .buttonStyle(QuietButtonStyle())
            Text("New workspaces are ordinary folders in here. Changing the folder leaves the old one as it is.")
                .font(Theme.small).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Workspaces in other folders")
                Spacer()
                Button("Add Folder…") { WorkspacePrompt.link(in: nil) }.buttonStyle(QuietButtonStyle())
            }
            .padding(.top, 10)
            Text("Any folder can be one. Removing it only takes it off this list: the folder and its files stay.")
                .font(Theme.small).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(library.workspaces.filter(\.isLinked)) { workspace in
                        linked(LibraryFolder.short(workspace.url), workspace.name) { library.unlink(workspace, in: nil) }
                    }
                    ForEach(library.missing, id: \.path) { folder in
                        linked("\((folder.path as NSString).abbreviatingWithTildeInPath) can’t be found", folder.name) { library.forget(folder) }
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }

    private func linked(_ text: String, _ name: String, remove: @escaping () -> Void) -> some View {
        HStack {
            Text(text).lineLimit(1).truncationMode(.middle).foregroundStyle(Theme.secondary)
            Spacer()
            Button("Remove", action: remove).buttonStyle(QuietButtonStyle()).accessibilityLabel("Remove \(name)")
        }
    }

    private func chooseFolder() {
        if let url = LibraryFolder.choose("Choose the folder that holds your workspaces.", "Use This Folder", library.root) { library.use(root: url) }
    }
}

/// Every single-key shortcut. Click one and press another key.
private struct ShortcutSettings: View {
    @ObservedObject var preferences: Preferences
    @State private var waiting: Command?
    @State private var monitor: Any?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message ?? "Click a shortcut, then press the key you want. ⌫ removes it. These are easy to put on a tablet’s express keys.")
                .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true).frame(height: 32, alignment: .topLeading)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Command.groups, id: \.title) { group in
                        Section(title: group.title) {
                            VStack(spacing: 4) { ForEach(group.commands) { row($0) } }
                        }
                    }
                }
                .padding(.trailing, 12)
            }
            Button("Back to the standard keys") {
                stop()
                preferences.keys = [:]
                message = nil
            }
            .buttonStyle(QuietButtonStyle())
            .disabled(preferences.keys.isEmpty)
        }
        .onDisappear { stop() }
    }

    private func row(_ command: Command) -> some View {
        HStack {
            Text(command.title)
            Spacer()
            let key = preferences.key(for: command)
            Button { waiting == command ? stop() : listen(for: command) } label: {
                Text(waiting == command ? "Press a key" : key.isEmpty ? "None" : key.uppercased())
                    .foregroundStyle(waiting == command ? Theme.onAccent : key.isEmpty ? Theme.secondary : Theme.text)
                    .frame(width: 84, height: 24)
                    .background(waiting == command ? Theme.accent : Theme.raised, in: .rect(cornerRadius: 6))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Shortcut for \(command.title)")
        }
    }

    private func listen(for command: Command) {
        stop()
        waiting = command
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // The command key still does what it always does.
            guard event.modifierFlags.intersection([.command, .control]).isEmpty else { return event }
            take(event, for: command)
            return nil
        }
    }

    private func take(_ event: NSEvent, for command: Command) {
        switch event.keyCode {
        case 53:
            message = nil
            return stop()
        case 51, 117:
            preferences.setKey("", for: command)
            message = "\(command.title) has no key now."
            return stop()
        default: break
        }
        guard let key = event.plainKey, key.count == 1, let c = key.first, c.isLetter || c.isNumber || c.isPunctuation || c.isSymbol else {
            message = "That key can’t be used. Try a letter."
            return
        }
        guard !Command.reserved.contains(key) else {
            message = "“\(key)” always \(c.isNumber ? "picks a colour" : "does the same"). Try a letter."
            return
        }
        let before = preferences.setKey(key, for: command)
        message = "\(command.title) is on \(key.uppercased()) now." + (before.map { " \($0.title) lost it." } ?? "")
        stop()
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        waiting = nil
    }
}

/// The colour sets you made. The current one can be renamed or deleted.
private struct OwnColorSets: View {
    @ObservedObject var preferences: Preferences
    @State private var name = ""
    @FocusState private var naming: Bool

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(preferences.ownColorSets) { set in
                    Button(set.name) { preferences.useColorSet(set.id) }
                        .buttonStyle(QuietButtonStyle(prominent: preferences.colorSetID == set.id))
                }
                Button { preferences.keepColors() } label: { Label("New set", systemImage: "plus") }
                    .buttonStyle(QuietButtonStyle())
                    .help("Keep the colours above as a set of your own")
            }
        }
        .scrollIndicators(.never)
        if preferences.usesOwnColors {
            HStack(spacing: 8) {
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .focused($naming)
                    .padding(.horizontal, 9)
                    .frame(width: 190, height: 28)
                    .background(Theme.raised, in: .rect(cornerRadius: 7))
                    .onSubmit { rename() }
                    .onChange(of: naming) { if !naming { rename() } }
                Spacer()
                Button("Delete This Set") { preferences.deleteColorSet(preferences.colorSetID) }.buttonStyle(QuietButtonStyle())
            }
            .onAppear { name = preferences.colorSet.name }
            .onChange(of: preferences.colorSetID) { before, _ in
                // A name typed just before switching belongs to the set it was typed for.
                preferences.renameColorSet(before, to: name)
                name = preferences.colorSet.name
            }
        }
    }

    private func rename() {
        preferences.renameColorSet(preferences.colorSetID, to: name)
        name = preferences.colorSet.name
    }
}

private struct ThemeCard: View {
    let theme: InterfaceTheme
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        let colors = ThemeColors(theme, Preferences.shared.accent)
        Button(action: action) {
            VStack(spacing: 5) {
                HStack(spacing: 0) {
                    Color(colors.panel).frame(width: 18).overlay(alignment: .top) {
                        VStack(spacing: 3) {
                            Capsule().fill(Color(colors.accent)).frame(width: 9, height: 4)
                            ForEach(0..<3, id: \.self) { _ in Capsule().fill(Color(colors.text).opacity(0.35)).frame(width: 9, height: 3) }
                        }
                        .padding(.top, 7)
                    }
                    Color(colors.surround)
                }
                .frame(width: 70, height: 46)
                .clipShape(.rect(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(isOn ? Theme.accent : Theme.outline, lineWidth: isOn ? 2 : 1))
                Text(theme.rawValue.capitalized).font(Theme.small).foregroundStyle(isOn ? Theme.text : Theme.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(theme.rawValue.capitalized) theme")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
