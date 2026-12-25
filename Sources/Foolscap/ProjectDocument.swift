import AppKit
import FoolscapCore

/// Goes by the end of a file's name alone. macOS may still know these files as those of an earlier version.
final class DocumentController: NSDocumentController {
    override func typeForContents(of url: URL) throws -> String {
        if let kind = Library.kind(of: url) { return ProjectDocument.typeName(for: kind) }
        return try super.typeForContents(of: url)
    }
}

/// One file: a video project or a sketch. Both hold a `Project`, see `ProjectFile`.
@objc(ProjectDocument)
final class ProjectDocument: NSDocument {
    let model = EditorModel()

    static func typeName(for kind: ProjectKind) -> String {
        kind == .clips ? "local.foolscap.video" : "local.foolscap.sketch"
    }

    override init() {
        super.init()
        model.undoManager = undoManager
        model.documentName = { [weak self] in
            guard let self else { return "Untitled" }
            return self.fileURL?.deletingPathExtension().lastPathComponent ?? self.displayName ?? "Untitled"
        }
        model.markEdited = { [weak self] in self?.updateChangeCount(.changeDone) }
    }

    override class var autosavesInPlace: Bool { true }

    override var fileURL: URL? {
        didSet {
            let url = fileURL
            let update = { [weak model] in
                if model?.fileURL != url {
                    let isMoved = model?.fileURL != nil
                    model?.fileURL = url
                    // Renamed from the title bar or the File menu, or moved in Finder with its folder, so the list doesn't know yet.
                    if isMoved { DispatchQueue.main.async { LibraryModel.shared.refresh(elsewhere: true) } }
                }
                if model?.window != nil { Preferences.shared.lastOpened = url?.path }
            }
            if Thread.isMainThread { update() } else { DispatchQueue.main.async(execute: update) }
        }
    }

    override func makeWindowControllers() {
        addWindowController(EditorWindowController(document: self))
        // Drafts from before there was a library, and copies macOS makes, get a file like everything else.
        DispatchQueue.main.async { if self.fileURL == nil { LibraryModel.shared.adopt(self) } }
    }

    override func writableTypes(for operation: NSDocument.SaveOperationType) -> [String] {
        [Self.typeName(for: model.project.kind)]
    }

    /// A file keeps the ending it has, also the one videos had before version 0.8.
    override func fileNameExtension(forType typeName: String, saveOperation: NSDocument.SaveOperationType) -> String? {
        if saveOperation != .saveAsOperation, let url = fileURL, let kind = Library.kind(of: url), Self.typeName(for: kind) == typeName { return url.pathExtension }
        return super.fileNameExtension(forType: typeName, saveOperation: saveOperation)
    }

    /// The copy opens in this window, as it does from the list. A file from elsewhere gets its copy in the library.
    override func duplicate(_ sender: Any?) {
        guard let url = fileURL, LibraryModel.shared.contains(url) else { return super.duplicate(sender) }
        LibraryModel.shared.duplicate(url, in: windowControllers.first as? EditorWindowController)
    }

    override func duplicate() throws -> NSDocument {
        let copy = try super.duplicate()
        (copy as? ProjectDocument)?.model.forgetExports()
        return copy
    }

    // Long sketches take a moment to write. Doing that in the background keeps the pen moving.
    override func canAsynchronouslyWrite(to url: URL, ofType typeName: String, for operation: NSDocument.SaveOperationType) -> Bool { true }

    override func write(to url: URL, ofType typeName: String, for operation: NSDocument.SaveOperationType, originalContentsURL: URL?) throws {
        // The main thread waits until unblockUserInteraction, so this snapshot is safe to take. Ink is
        // immutable, so it stays valid while you carry on.
        let project = model.project
        unblockUserInteraction()
        let isReused = try ProjectFile.write(project, to: url, reusing: originalContentsURL)
        #if DEBUG
        savedWithoutRewritingPictures = isReused
        #else
        _ = isReused
        #endif
    }
    #if DEBUG
    private(set) var savedWithoutRewritingPictures = false
    #endif

    private(set) var isSaving = false

    override func data(ofType typeName: String) throws -> Data { try ProjectFile.data(for: model.project) }

    override func save(to url: URL, ofType typeName: String, for operation: NSDocument.SaveOperationType,
                       completionHandler: @escaping (Error?) -> Void) {
        isSaving = true
        #if DEBUG
        PenActivity.onWork?("save begins")
        #endif
        super.save(to: url, ofType: typeName, for: operation) { error in
            completionHandler(error)
            #if DEBUG
            PenActivity.onWork?("save ends")
            #endif
            DispatchQueue.main.async {
                self.isSaving = false
                SavingTrouble.shared.note(self, error)
                LibraryModel.shared.refreshWhenResting()
            }
        }
    }

    /// If saving in the background fails, macOS would ask what to do. When a file or its folder is
    /// locked, one of its answers takes back everything since the last save. So it hears that this
    /// wasn't a good moment, and tries again. The window says what is wrong, see `SavingTrouble`.
    /// Closing and quitting, where someone has to decide, do ask.
    override func autosave(withImplicitCancellability isBackground: Bool, completionHandler: @escaping (Error?) -> Void) {
        guard isBackground else { return super.autosave(withImplicitCancellability: false, completionHandler: completionHandler) }
        super.autosave(withImplicitCancellability: true) { error in
            if let error { SavingTrouble.shared.note(self, error) }
            completionHandler(error == nil ? nil : CocoaError(.userCancelled))
        }
    }

    override func close() {
        super.close()
        SavingTrouble.shared.note(self, nil)
    }

    override func read(from url: URL, ofType typeName: String) throws { try open { try ProjectFile.read(url) } }
    override func read(from data: Data, ofType typeName: String) throws { try open { try ProjectFile.read(data) } }

    private func open(_ read: () throws -> Project) throws {
        do {
            model.load(try read())
        } catch let error as ProjectError {
            throw error
        } catch {
            throw ProjectError.damaged
        }
    }
}
