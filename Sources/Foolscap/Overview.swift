import AppKit
import FoolscapCore
import SwiftUI
import UniformTypeIdentifiers

/// Small pictures of a sketch's pages. Kept apart from the model so that writing only ever redraws the
/// picture of the page you are on.
final class Overview: ObservableObject {
    final class Page: ObservableObject {
        @Published fileprivate(set) var image: CGImage?
        /// What the picture shows, and what it should show.
        fileprivate var content = 0
        fileprivate var wanted = 0
    }

    @Published private(set) var pages: [Page] = []
    private var generation = 0

    static let imageWidth = 170

    /// Whether every picture is up to date.
    var isReady: Bool { pages.allSatisfy { $0.content == $0.wanted } }

    func refresh(_ project: Project, renderer: InkRenderer, on queue: DispatchQueue) {
        guard let size = project.pageSize else {
            if !pages.isEmpty { pages = [] }
            return
        }
        let strokes = project.clips.flatMap(\.strokes)
        let count = project.pages, height = CGFloat(size.y)
        if pages.count != count { pages = (0..<count).map { $0 < pages.count ? pages[$0] : Page() } }

        var onPage = [(strokes: [Stroke], pictures: [PlacedPicture])](repeating: ([], []), count: count)
        func pagesUnder(_ box: CGRect) -> Range<Int> {
            let first = max(0, Int(box.minY / height)), last = min(count - 1, Int((box.maxY - 0.5) / height))
            return first..<max(first, last + 1)
        }
        for stroke in strokes {
            for i in pagesUnder(stroke.bounds) { onPage[i].strokes.append(stroke) }
        }
        for picture in project.pictures { for i in pagesUnder(picture.frame) { onPage[i].pictures.append(picture) } }
        generation += 1
        let current = generation
        let scale = Float(Self.imageWidth) / size.x
        for (i, (strokes, pictures)) in onPage.enumerated() {
            var hasher = Hasher()
            hasher.combine(i)
            hasher.combine(size)
            for stroke in strokes { hasher.combine(stroke.id) }
            for picture in pictures {
                hasher.combine(picture.id)
                hasher.combine([picture.frame.minX, picture.frame.minY, picture.frame.width])
            }
            let content = hasher.finalize(), page = pages[i]
            page.wanted = content
            guard page.content != content else { continue }
            if strokes.isEmpty && pictures.isEmpty {
                page.content = content
                page.image = nil
                continue
            }
            queue.async { [weak self] in
                // Skip pictures that are out of date before they are even drawn.
                guard DispatchQueue.main.sync(execute: { self?.generation == current }) else { return }
                let image = try? renderer.image(
                    of: strokes.map { InkItem($0) }, pictures: pictures, width: Self.imageWidth, height: Int(size.y * scale),
                    viewport: Viewport(scale: scale, offset: SIMD2(0, -Float(i) * size.y * scale)), thinnest: 0.6)
                DispatchQueue.main.async {
                    guard self?.generation == current else { return }
                    page.content = content
                    page.image = image
                }
            }
        }
    }
}

/// The map of an endless sketch, or the pages of one that has them.
struct OverviewPanel: View, Equatable {
    let model: EditorModel
    let page: SIMD2<Float>?
    let backdrop: InkColor
    let width: CGFloat

    init(model: EditorModel, width: CGFloat) {
        self.model = model
        self.width = width
        page = model.project.pageSize
        backdrop = model.project.backdropColor
    }

    // Not rebuilt after every stroke.
    static func == (a: OverviewPanel, b: OverviewPanel) -> Bool { a.model === b.model && a.page == b.page && a.backdrop == b.backdrop && a.width == b.width }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                Text(page == nil ? "Map" : "Pages").font(.system(size: 13, weight: .semibold))
                Spacer()
                if page != nil {
                    IconButton(symbol: "plus", help: "Insert a blank page after this one (⌘Return)", size: 24) {
                        model.insertPage(at: min(model.viewInfo.page ?? 1, model.project.pages))
                    }
                }
                PlaceMenu()
            }
            .frame(height: 24)
            if let size = page {
                PageGrid(model: model, aspect: CGFloat(size.x / size.y), backdrop: backdrop, width: width - 20)
            } else {
                MapHost(model: model)
                    .frame(height: 210)
                    .clipShape(.rect(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.hairline))
                    .help("Click or drag to go there")
                    .accessibilityLabel("Map of the sketch")
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }
}

private struct PlaceMenu: View {
    @ObservedObject private var preferences = Preferences.shared

    var body: some View {
        Menu {
            Picker("Show", selection: $preferences.mapPlace) {
                Text("In the library panel").tag(MapPlace.library)
                Text("In the settings panel").tag(MapPlace.settings)
                Text("Hidden").tag(MapPlace.hidden)
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
                .frame(width: 24, height: 24).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Where to show this")
        .accessibilityLabel("Where to show this")
    }
}

// MARK: Pages

/// What can be done with one page. Used wherever a page can be clicked.
struct PageActions: View {
    let model: EditorModel
    let index: Int
    let count: Int

    var body: some View {
        // The next, still empty page isn't one yet.
        let exists = index < count
        Button("Insert Page Before") { model.insertPage(at: min(index, count)) }
        Button("Insert Page After") { model.insertPage(at: min(index + 1, count)) }
        Button("Duplicate Page") { model.duplicatePage(index) }.disabled(!exists)
        Divider()
        Button("Move Page Earlier") { model.movePage(index, to: index - 1) }.disabled(!exists || index == 0)
        Button("Move Page Later") { model.movePage(index, to: index + 1) }.disabled(index >= count - 1)
        Divider()
        Button("Delete Page") { model.deletePage(index) }.disabled(!exists)
    }
}

private struct PageGrid: View {
    let model: EditorModel
    let aspect: CGFloat
    let backdrop: InkColor
    let width: CGFloat
    @ObservedObject private var overview: Overview
    @ObservedObject private var info: ViewInfo
    @State private var dragged: Int?
    /// Where the dragged page would go: in front of this one.
    @State private var gap: Int?

    init(model: EditorModel, aspect: CGFloat, backdrop: InkColor, width: CGFloat) {
        self.model = model
        self.aspect = aspect
        self.backdrop = backdrop
        self.width = width
        overview = model.overview
        info = model.viewInfo
    }

    var body: some View {
        let count = overview.pages.count
        ScrollViewReader { scroll in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 6) {
                    ForEach(Array(overview.pages.enumerated()), id: \.offset) { i, page in
                        PageTile(page: page, number: i + 1, isCurrent: info.page == i + 1, aspect: aspect, backdrop: backdrop)
                            .overlay(alignment: gap == count && i == count - 1 ? .trailing : .leading) {
                                if gap == i || (gap == count && i == count - 1) {
                                    Capsule().fill(Theme.accent).frame(width: 3).padding(.bottom, 16)
                                        .offset(x: gap == count ? 5.5 : -5.5)
                                }
                            }
                            .onTapGesture { model.window?.canvas.goToPage(i) }
                            .onDrag {
                                dragged = i
                                return NSItemProvider(object: "Page \(i + 1)" as NSString)
                            }
                            .onDrop(of: [.text], delegate: PageDrop(index: i, middle: tileWidth / 2, model: model, dragged: $dragged, gap: $gap))
                            .contextMenu { PageActions(model: model, index: i, count: count) }
                            .accessibilityAddTraits(info.page == i + 1 ? [.isButton, .isSelected] : .isButton)
                            .accessibilityLabel("Page \(i + 1)")
                            .id(i)
                    }
                }
                .padding(.horizontal, 3)
                .padding(.vertical, 2)
            }
            .scrollIndicators(.automatic)
            .onChange(of: info.page) { _, page in
                if let page { withAnimation(.easeOut(duration: 0.15)) { scroll.scrollTo(min(page, count) - 1) } }
            }
            .onAppear { if let page = info.page { scroll.scrollTo(min(page, count) - 1) } }
        }
        // As tall as it needs to be, up to about three rows.
        .frame(height: min(rowHeight * 2.6, rowHeight * CGFloat((count + columns - 1) / columns) + 4))
        .help("Click to go to a page, drag to move it, right-click for more")
    }

    private var columns: Int { aspect > 1 ? max(2, Int(width / 98)) : max(3, Int(width / 65)) }
    private var tileWidth: CGFloat { (width - 6 - 8 * CGFloat(columns - 1)) / CGFloat(columns) }
    private var rowHeight: CGFloat { tileWidth / aspect + 22 }
}

private struct PageTile: View {
    @ObservedObject var page: Overview.Page
    let number: Int
    let isCurrent: Bool
    let aspect: CGFloat
    let backdrop: InkColor

    var body: some View {
        VStack(spacing: 2) {
            Color(backdrop)
                .aspectRatio(aspect, contentMode: .fit)
                .overlay { if let image = page.image { Image(decorative: image, scale: 2).resizable().scaledToFit() } }
                .clipShape(.rect(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(isCurrent ? Theme.accent : Theme.outline, lineWidth: isCurrent ? 2 : 1))
            Text("\(number)").font(Theme.small.monospacedDigit()).foregroundStyle(isCurrent ? Theme.text : Theme.secondary)
        }
        .contentShape(.rect)
    }
}

private struct PageDrop: DropDelegate {
    let index: Int
    let middle: CGFloat
    let model: EditorModel
    @Binding var dragged: Int?
    @Binding var gap: Int?

    func validateDrop(info: DropInfo) -> Bool { dragged != nil }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        // The right half of a page means behind it.
        gap = info.location.x > middle ? index + 1 : index
        return DropProposal(operation: .move)
    }
    func dropExited(info: DropInfo) { gap = nil }
    func performDrop(info: DropInfo) -> Bool {
        guard let from = dragged, let to = gap else { return false }
        dragged = nil
        gap = nil
        let target = to > from ? to - 1 : to
        if target != from { model.movePage(from, to: target) }
        return true
    }
}

// MARK: Map

private struct MapHost: NSViewRepresentable {
    let model: EditorModel
    func makeNSView(context: Context) -> MapView { MapView(model: model) }
    func updateNSView(_ view: MapView, context: Context) { view.update() }
}

/// The whole sketch in miniature, with a frame around what is on screen.
final class MapView: NSView {
    private let model: EditorModel
    private let sheet = CALayer()
    private let picture = CALayer()
    private let here = CAShapeLayer()
    private var drawn: (region: CGRect, scale: CGFloat, revision: Int)?
    private var isDrawing = false
    private var drawWork: DispatchWorkItem?
    /// The version of the ink that `drawWork` is for.
    private var awaited = -1
    private(set) var map: OverviewMap?
    private var shown: Look?
    /// While dragging: what the map showed at the start, and where in the frame it was grabbed.
    private var grab: (content: CGRect, offset: CGPoint)?

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        here.lineWidth = 1.5
        picture.contentsGravity = .resize
        for part in [sheet, picture, here] { layer?.addSublayer(part) }
        model.mapNeedsUpdate = { [weak self] in self?.update() }
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func layout() {
        super.layout()
        update()
    }

    private var canvas: CanvasView? { model.window?.canvas }

    /// Everything the layers depend on.
    private struct Look: Equatable {
        var content: CGRect, visible: CGRect, size: CGSize, region: CGRect?
        var paper: InkColor, surround: InkColor, isEndless: Bool
    }

    func update() {
        guard let canvas, canvas.model === model, bounds.width > 20, bounds.height > 20 else { return }
        let visible = canvas.visibleArea
        guard visible.width > 1, visible.height > 1 else { return }
        let content = grab?.content ?? OverviewMap.content(of: canvas.contentBounds, sheetWidth: canvas.sheetWidth, visible: visible)
        let map = OverviewMap(content: content, visible: visible, size: bounds.size)
        self.map = map
        // Called for every frame of the canvas, so nearly always there is nothing to do.
        let paper = model.project.backdropColor, surround = Preferences.shared.colors.surround
        let look = Look(content: content, visible: visible, size: bounds.size, region: drawn?.region,
                        paper: paper, surround: surround, isEndless: canvas.sheetWidth == nil)
        if look != shown {
            shown = look
            lay(out: map, content: content, visible: visible, look: look)
        }
        drawIfNeeded(map)
    }

    private func lay(out map: OverviewMap, content: CGRect, visible: CGRect, look: Look) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = (look.isEndless ? look.paper : look.surround).cgColor
        sheet.isHidden = look.isEndless
        sheet.backgroundColor = look.paper.cgColor
        // The paper goes on below the last ink.
        sheet.frame = map.toMap(CGRect(x: content.minX, y: content.minY, width: content.width, height: content.height + map.window.height))
        if let drawn { picture.frame = map.toMap(drawn.region) }
        let edge = bounds.insetBy(dx: 1.5, dy: 1.5)
        let frame = map.toMap(visible).intersection(edge)
        here.path = frame.isNull ? nil : CGPath(roundedRect: frame, cornerWidth: min(3, frame.width / 2), cornerHeight: min(3, frame.height / 2), transform: nil)
        let accent = NSColor(srgbRed: 0.25, green: 0.56, blue: 0.95, alpha: 1)
        here.strokeColor = accent.cgColor
        here.fillColor = accent.withAlphaComponent(0.13).cgColor
        CATransaction.commit()
    }

    private func drawIfNeeded(_ map: OverviewMap) {
        guard !isDrawing else { return }
        let needed = map.window.intersection(map.content)
        let isUsable = drawn.map { $0.region.insetBy(dx: -1, dy: -1).contains(needed) && abs($0.scale / map.scale - 1) < 0.04 } ?? false
        guard !isUsable || drawn?.revision != model.revision else { return }
        // Already waiting for the pen to rest.
        if isUsable, let drawWork, !drawWork.isCancelled, awaited == model.revision { return }
        awaited = model.revision
        drawWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.drawWork = nil
            self?.draw()
        }
        drawWork = work
        // New ink can wait for a pause. Scrolling somewhere that hasn't been drawn yet can't.
        if isUsable { PenActivity.whenResting(after: 0.25, work) } else { DispatchQueue.main.async(execute: work) }
    }

    private func draw() {
        guard let map, let renderer = model.renderer, !isDrawing else { return }
        // Some more than is showing, so that scrolling doesn't have to draw it again and again.
        let region = map.window.insetBy(dx: -map.window.width, dy: -map.window.height).intersection(map.content)
        let revision = model.revision, scale = map.scale
        let pixels = scale * 2
        let width = Int((region.width * pixels).rounded(.up)), height = Int((region.height * pixels).rounded(.up))
        guard width > 0, height > 0, width < 8000, height < 8000 else { return }
        let items = model.activeBoard.clips.flatMap(\.strokes).filter { $0.bounds.intersects(region) }.map { InkItem($0) }
        let pictures = model.project.pictures.filter { $0.frame.intersects(region) }
        isDrawing = true
        #if DEBUG
        PenActivity.onWork?("map")
        #endif
        model.thumbnailQueue.async { [weak self] in
            let image = try? renderer.image(
                of: items, pictures: pictures, width: width, height: height,
                viewport: Viewport(scale: Float(pixels), offset: SIMD2(Float(-region.minX * pixels), Float(-region.minY * pixels))), thinnest: 0.6)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isDrawing = false
                self.drawn = (region, scale, revision)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.picture.contents = image
                CATransaction.commit()
                self.update()
            }
        }
    }

    // MARK: Going places

    override func mouseDown(with event: NSEvent) {
        guard let map else { return }
        let point = convert(event.locationInWindow, from: nil)
        let frame = map.toMap(map.visible)
        // Grab the frame where it was hit, or bring its middle to the pointer.
        let offset = frame.contains(point) ? CGPoint(x: point.x - frame.minX, y: point.y - frame.minY) : CGPoint(x: frame.width / 2, y: frame.height / 2)
        grab = (map.content, offset)
        if !frame.contains(point) { drag(to: point) }
    }
    override func mouseDragged(with event: NSEvent) { drag(to: convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) {
        grab = nil
        update()
        model.focusCanvas()
    }
    override func scrollWheel(with event: NSEvent) { canvas?.scrollWheel(with: event) }

    private func drag(to point: CGPoint) {
        guard let map, let grab else { return }
        canvas?.look(at: map.visibleCorner(forFrameAt: CGPoint(x: point.x - grab.offset.x, y: point.y - grab.offset.y)))
        update()
    }
}
