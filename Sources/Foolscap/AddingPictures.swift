import AppKit
import FoolscapCore
import UniformTypeIdentifiers

/// Getting pictures and PDFs into a sketch: chosen from a panel, dropped on the canvas or pasted.
extension EditorModel {
    static let pictureTypes: [UTType] = [.pdf, .image]
    /// What other apps offer when the picture isn't a file, best first. A PDF is sharp at any size.
    private static let looseTypes: [NSPasteboard.PasteboardType] = [.pdf, .png, .init(UTType.jpeg.identifier), .init(UTType.heic.identifier), .tiff]
    static let draggedTypes: [NSPasteboard.PasteboardType] =
        [.fileURL] + looseTypes + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }

    /// Something to add, read later and away from the main thread.
    private struct Source {
        var name: String
        var read: () throws -> Data
        /// PDF files are sheets of paper. A formula copied from another app is only the formula.
        var isFile = true
    }

    private static func files(on board: NSPasteboard) -> [URL] {
        board.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: pictureTypes.map(\.identifier),
        ]) as? [URL] ?? []
    }

    static func hasPictures(_ board: NSPasteboard) -> Bool {
        if !files(on: board).isEmpty { return true }
        // Copied files that aren't pictures still come with a picture of their icon.
        guard board.availableType(from: [.fileURL]) == nil else { return false }
        return board.availableType(from: looseTypes) != nil || board.canReadObject(forClasses: [NSFilePromiseReceiver.self])
    }

    /// - Returns: whether there is anything to add.
    @discardableResult
    func addPictures(from board: NSPasteboard, at spot: CGPoint? = nil) -> Bool {
        guard isSketch else { return false }
        let files = Self.files(on: board)
        if !files.isEmpty {
            addPictures(files, at: spot)
            return true
        }
        guard board.availableType(from: [.fileURL]) == nil else { return false }
        if let type = board.availableType(from: Self.looseTypes), let data = board.data(forType: type) {
            add([Source(name: "The picture", read: { data }, isFile: false)], at: spot)
            return true
        }
        // Photos and Mail only write the file once it has been dropped.
        guard let promises = board.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !promises.isEmpty else { return false }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        for promise in promises {
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: queue) { url, error in
                let result = Result { () throws -> Data in
                    if let error { throw error }
                    defer { try? FileManager.default.removeItem(at: url) }
                    return try Data(contentsOf: url)
                }
                DispatchQueue.main.async { self.add([Source(name: url.lastPathComponent, read: { try result.get() })], at: spot) }
            }
        }
        return true
    }

    func addPictures(_ urls: [URL], at spot: CGPoint? = nil) {
        add(urls.map { url in Source(name: url.lastPathComponent) { try Data(contentsOf: url) } }, at: spot)
    }

    func choosePictures() {
        guard isSketch else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.pictureTypes
        panel.allowsMultipleSelection = true
        panel.message = "Choose pictures or PDFs to write on"
        panel.prompt = "Add"
        let finish = { [weak self] (response: NSApplication.ModalResponse) in
            if response == .OK { self?.addPictures(panel.urls) }
        }
        if let window = window?.window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
    }

    private func add(_ sources: [Source], at spot: CGPoint?) {
        DispatchQueue.global(qos: .userInitiated).async {
            var added: [[PlacedPicture]] = [], problem: String?
            for source in sources {
                do {
                    let pictures = try PictureFile(reading: source.read()).pictures(onPaper: source.isFile)
                    if pictures.isEmpty { throw PictureError.unreadable }
                    added.append(pictures)
                } catch { problem = "“\(source.name)” can't be added. \(error.localizedDescription)" }
            }
            DispatchQueue.main.async { [weak self] in
                if !added.isEmpty { self?.place(added, at: spot) }
                if let problem { self?.say(problem, problem: true) }
            }
        }
    }

    private func place(_ sets: [[PlacedPicture]], at spot: CGPoint?) {
        guard isSketch else { return }
        let canvas = window?.canvas, visible = visibleArea(), page = canvas?.currentPage ?? 0
        var sheets: [PlacedPicture] = [], loose: [PlacedPicture] = []
        for set in sets { if Project.areSheets(set) { sheets += set } else { loose += set } }

        var place = CGRect.null, selected: [UUID] = []
        change(sheets.isEmpty ? (loose.count == 1 ? "Add Picture" : "Add Pictures") : "Add PDF") { project, _ in
            // Dark ink on white pages, rather than white ink that can't be seen on them.
            if !sheets.isEmpty, project.contentBounds.isNull, project.hasDarkBackdrop {
                project.setBackdrop(.white, custom: nil, colors: Preferences.shared.palette)
            }
            // Nothing on it yet, so its pages may as well be those of the PDF.
            if !sheets.isEmpty, project.pageSize != nil, project.pages == 1, project.contentBounds.isNull { project.usePages(of: sheets) }
            place = project.add(sheets: sheets, page: page, spot: spot, visible: visible)
            selected = project.add(loose: loose, spot: spot, visible: visible)
        }
        keepInkVisible()
        if !loose.isEmpty {
            tool = .select
            select(Set(selected))
        } else {
            clearSelection()
        }
        guard !place.isNull else { return }
        if isPaged { canvas?.goToPage(Int(place.minY / CGFloat(project.pageSize!.y))) } else { canvas?.show(place) }
        let isLost = color.isLost(on: InkColor(hex: 0xFFFFFF))
        say(isLost ? "Pick a darker ink. This one can't be seen on white pages."
            : sheets.count == 1 ? "Page added. Write right on top of it." : "\(sheets.count) pages added. Write right on top of them.")
    }

    // MARK: Locking

    var selectionIsLocked: Bool { selectedPictures.contains(where: \.isLocked) }

    func lockSelection(_ isLocked: Bool) {
        let ids = selection
        change(isLocked ? "Lock Picture" : "Unlock Picture") { project, _ in
            for i in project.pictures.indices where ids.contains(project.pictures[i].id) { project.pictures[i].isLocked = isLocked }
        }
        if isLocked { clearSelection() }
        say(isLocked ? "Locked. Tap it with Select to unlock it." : "Unlocked. It can be moved, resized and deleted.")
    }
}

extension LibraryModel {
    /// A sketch with one page for each page of a PDF.
    func createSketch(fromPDF url: URL, in window: EditorWindowController?, then: ((ProjectDocument) -> Void)? = nil) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { () throws -> [PlacedPicture] in
                let file = try PictureFile(reading: Data(contentsOf: url))
                guard file.kind == .pdf else { throw PictureError.unreadable }
                return file.pictures()
            }
            DispatchQueue.main.async {
                do {
                    let sheets = try result.get()
                    var project = Preferences.shared.newProject(.sketch)
                    project.usePages(of: sheets)
                    if project.hasDarkBackdrop { project.setBackdrop(.white, custom: nil) }
                    project.add(sheets: sheets, page: 0, spot: nil, visible: .null)
                    self.create(.sketch, in: window, content: project, name: url.deletingPathExtension().lastPathComponent, then: then)
                } catch { self.report(error, "“\(url.lastPathComponent)” can't be opened", in: window) }
            }
        }
    }

    func chooseSketchPDF(in window: EditorWindowController?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.message = "Choose a PDF. The new sketch gets a page for each of its pages."
        panel.prompt = "Create Sketch"
        let finish = { (response: NSApplication.ModalResponse) in
            if response == .OK, let url = panel.url { self.createSketch(fromPDF: url, in: window) }
        }
        if let window = window?.window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
    }
}
