import AppKit
import FoolscapCore
import SwiftUI

/// Files that can't be saved at the moment, because the disk is full, for instance. Every window says
/// so until it works again, because the file in question may not be the one you are looking at.
final class SavingTrouble: ObservableObject {
    static let shared = SavingTrouble()

    struct Entry: Identifiable {
        let id: ObjectIdentifier
        weak var document: ProjectDocument?
        let name: String
        let reason: String
    }
    @Published private(set) var entries: [Entry] = [] { didSet { keepTrying() } }
    private var next: Timer?

    private func keepTrying() {
        next?.invalidate()
        next = entries.isEmpty ? nil : Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            self?.tryAgain()
            self?.keepTrying()
        }
    }

    /// After every attempt to save.
    func note(_ document: ProjectDocument, _ error: Error?) {
        if !Thread.isMainThread { return DispatchQueue.main.async { self.note(document, error) } }
        if let error = error as NSError?, error.domain == NSCocoaErrorDomain, error.code == NSUserCancelledError { return }
        let id = ObjectIdentifier(document)
        guard let error else {
            if entries.contains(where: { $0.id == id }) { entries.removeAll { $0.id == id } }
            return
        }
        let entry = Entry(id: id, document: document, name: document.model.documentName(), reason: Self.reason(error as NSError))
        if let i = entries.firstIndex(where: { $0.id == id }) { entries[i] = entry } else { entries.append(entry) }
    }

    /// Without the name of the file, which macOS puts into every sentence.
    private static func reason(_ error: NSError) -> String {
        var cause = error
        while let deeper = cause.userInfo[NSUnderlyingErrorKey] as? NSError { cause = deeper }
        switch (cause.domain, Int32(cause.code)) {
        case (NSPOSIXErrorDomain, ENOSPC), (NSPOSIXErrorDomain, EDQUOT), (NSPOSIXErrorDomain, EFBIG): return "The disk is full."
        case (NSPOSIXErrorDomain, EACCES), (NSPOSIXErrorDomain, EPERM): return "Foolscap isn't allowed to write there, or the file is locked."
        case (NSPOSIXErrorDomain, EROFS): return "The disk can only be read."
        default: return error.localizedFailureReason ?? error.localizedDescription
        }
    }

    func tryAgain() {
        for document in entries.compactMap(\.document) where !document.isSaving { document.autosave(withImplicitCancellability: false) { _ in } }
    }

    /// Puts it somewhere else for the time being. The file itself is still saved as soon as that works.
    func saveCopy(of document: ProjectDocument, in window: NSWindow?) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(document.model.documentName()).\(Library.fileExtension(for: document.model.project.kind))"
        panel.message = "Choose a place that can be written to, such as another disk."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ProjectFile.data(for: document.model.project).write(to: url, options: .atomic)
            document.model.say("Saved a copy in \(url.deletingLastPathComponent().lastPathComponent)")
        } catch { LibraryModel.shared.report(error, "The copy can't be saved", in: window?.windowController as? EditorWindowController) }
    }
}

struct SavingTroubleView: View {
    @ObservedObject private var trouble = SavingTrouble.shared
    let model: EditorModel

    var body: some View {
        if let entry = trouble.entries.first {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 15)).foregroundStyle(Theme.bad)
                VStack(alignment: .leading, spacing: 2) {
                    Text(trouble.entries.count == 1 ? "“\(entry.name)” can't be saved right now" : "\(trouble.entries.count) files can't be saved right now")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("\(entry.reason) Keep Foolscap open: everything is still here, and it is saved as soon as that works.")
                        .font(Theme.small).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Button("Try Again") { trouble.tryAgain() }.buttonStyle(QuietButtonStyle())
                Button("Save a Copy…") { entry.document.map { trouble.saveCopy(of: $0, in: model.window?.window) } }.buttonStyle(QuietButtonStyle())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: 620)
            .background(Theme.panel, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.bad.opacity(0.7)))
        }
    }
}
