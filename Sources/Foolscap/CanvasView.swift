import AppKit
import Metal
import QuartzCore
import FoolscapCore
import os
import simd

/// The writing surface: takes raw tablet input, and draws ink with Metal as it comes in.
final class CanvasView: NSView {
    let model: EditorModel

    private let metalLayer = CAMetalLayer()
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var needsFrame = true

    // View transform, in points. In a video project, zoom 1 fits the whole frame and `pan` is the
    // distance from its centred position. In a sketch, zoom 1 is actual size and `pan` is where the
    // canvas origin sits.
    private var zoom: CGFloat = 1
    private var pan = CGPoint.zero

    let isSketch: Bool
    /// Points per canvas unit at 100% in a sketch. About the size ink has in a video project's window.
    private static let actualSize: CGFloat = 0.6
    private var isPlaced = false
    /// Room above the paper. More while the small toolbar floats there, so that it doesn't cover any ink.
    private var topEdge: CGFloat = 26
    private static let bottomEdge: CGFloat = 26
    /// Space bar held down in a sketch: drag to move around.
    var spaceIsHeld = false { didSet { if spaceIsHeld != oldValue { refreshCursor() } } }

    init(model: EditorModel) {
        self.model = model
        isSketch = model.isSketch
        super.init(frame: .zero)
        wantsLayer = true
        // Selection outlines can be far larger than the view.
        clipsToBounds = true
        layerContentsRedrawPolicy = .never
        model.canvasNeedsDisplay = { [weak self] in self?.setNeedsFrame() }
        model.focusCanvas = { [weak self] in self.map { _ = $0.window?.makeFirstResponder($0) } }
        model.visibleArea = { [weak self] in self?.visibleArea ?? .null }
        setUpOverlays()
        if isSketch { registerForDraggedTypes(EditorModel.draggedTypes) }
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func makeBackingLayer() -> CALayer {
        metalLayer.device = model.renderer?.device
        metalLayer.pixelFormat = InkRenderer.pixelFormat
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metalLayer.framebufferOnly = true
        // Ink goes to the screen the moment it is drawn, about 8 ms later. Waiting for the screen, or
        // for the window's own update, takes about 33 ms: always even, but always behind the pen.
        // The price is that the display link no longer keeps time, see `drawAtOnce`.
        metalLayer.displaySyncEnabled = false
        metalLayer.maximumDrawableCount = 3
        metalLayer.contentsGravity = .topLeft
        metalLayer.isOpaque = true
        return metalLayer
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        if let beforeWaiting { CFRunLoopRemoveObserver(CFRunLoopGetMain(), beforeWaiting, .commonModes) }
        beforeWaiting = nil
        guard window != nil else { return cancelGesture() }
        beforeWaiting = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { [weak self] _, _ in
            self?.drawAtOnce()
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), beforeWaiting, .commonModes)
        let link = displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        resizeDrawable()
        // Otherwise the first text field takes the keyboard and swallows the single-key shortcuts.
        // But not a name that is being typed: the first click of a double click opened this file.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, ((window.firstResponder as? NSText)?.delegate as? NameField.Field) == nil else { return }
            window.makeFirstResponder(self)
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        resizeDrawable()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        resizeDrawable()
    }

    private var backing: CGFloat { window?.backingScaleFactor ?? 2 }

    private func resizeDrawable() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        metalLayer.contentsScale = backing
        metalLayer.drawableSize = CGSize(width: (bounds.width * backing).rounded(), height: (bounds.height * backing).rounded())
        followToolbar()
        placeInitially()
        // Showing or hiding a panel keeps a fitted page fitted.
        if isPlaced, let fit { zoom(to: fit) }
        clampPan()
        updateTrackingAreas()
        cursorLook = nil
        refreshCursor()
        render()
    }

    // MARK: Coordinates

    /// Points per canvas unit.
    var viewScale: CGFloat {
        if isSketch { return zoom * Self.actualSize }
        let frame = model.project.aspect.size
        let fit = min((bounds.width - 52) / CGFloat(frame.x), (bounds.height - topEdge - Self.bottomEdge) / CGFloat(frame.y))
        return max(0.02, fit) * zoom
    }

    /// Halfway down the room there is for a page or a frame.
    private var middle: CGFloat { (bounds.height + topEdge - Self.bottomEdge) / 2 }

    private var origin: CGPoint {
        if isSketch { return pan }
        let frame = model.project.aspect.size
        return CGPoint(
            x: (bounds.width - CGFloat(frame.x) * viewScale) / 2 + pan.x,
            y: middle - CGFloat(frame.y) * viewScale / 2 + pan.y)
    }

    func toCanvas(_ p: CGPoint) -> SIMD2<Float> {
        SIMD2(Float((p.x - origin.x) / viewScale), Float((p.y - origin.y) / viewScale))
    }

    func toView(_ p: SIMD2<Float>) -> CGPoint {
        CGPoint(x: CGFloat(p.x) * viewScale + origin.x, y: CGFloat(p.y) * viewScale + origin.y)
    }

    private func toView(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX * viewScale + origin.x, y: r.minY * viewScale + origin.y,
               width: r.width * viewScale, height: r.height * viewScale)
    }

    private var viewport: Viewport {
        Viewport(scale: Float(viewScale * backing), offset: SIMD2(Float(origin.x * backing), Float(origin.y * backing)))
    }

    var visibleArea: CGRect {
        let a = toCanvas(.zero)
        return CGRect(x: CGFloat(a.x), y: CGFloat(a.y), width: bounds.width / viewScale, height: bounds.height / viewScale)
    }

    // MARK: Zooming and panning

    /// What the view was last fitted to. It stays fitted when the window or its panels change size.
    enum Fit: Int { case width, page, everything }
    private var fit: Fit?

    private var pageSize: CGSize? {
        guard isSketch else { return nil }
        return model.project.pageSize.map { CGSize(width: CGFloat($0.x), height: CGFloat($0.y)) }
    }

    /// Width of the paper, or nil for a sheet that is endless sideways too.
    var sheetWidth: CGFloat? { isSketch ? model.project.sheetWidth.map { CGFloat($0) } : nil }

    /// The space that ink and pictures take up.
    var contentBounds: CGRect {
        if let cached = contentBoundsCache, cached.revision == model.revision { return cached.bounds }
        let ink = model.activeBoard.clips.flatMap(\.strokes).reduce(CGRect.null) { $0.union($1.bounds) }
        let bounds = model.project.pictures.reduce(ink) { $0.union($1.frame) }
        contentBoundsCache = (model.revision, bounds)
        return bounds
    }
    private var contentBoundsCache: (revision: Int, bounds: CGRect)?

    /// Every page there is. One more, still empty, always follows.
    private var pageCount: Int {
        guard let page = pageSize else { return 1 }
        return Project.pages(count: model.project.pageCount, contentBottom: contentBounds.isNull ? 0 : contentBounds.maxY, height: page.height)
    }

    /// One page at a time, like a notebook. The page is `flippedTo`.
    var flips: Bool { pageSize != nil && Preferences.shared.flipsPages }
    private var flippedTo = 0

    /// The page in the middle of the view, counted from 0. `pageCount` means the empty one after the last.
    var currentPage: Int {
        guard let page = pageSize else { return 0 }
        return flips ? min(flippedTo, pageCount) : max(0, min(pageCount, Int((visibleArea.midY / page.height).rounded(.down))))
    }

    /// The heights between which there is ink to see and to work on, when only one page is showing.
    private var shownRows: ClosedRange<CGFloat>? {
        guard flips, let page = pageSize else { return nil }
        return CGFloat(currentPage) * page.height...CGFloat(currentPage + 1) * page.height
    }

    private func isShown(_ box: CGRect, in rows: ClosedRange<CGFloat>?) -> Bool {
        guard let rows else { return true }
        return box.maxY > rows.lowerBound && box.minY < rows.upperBound
    }
    private func isShown(_ stroke: Stroke, in rows: ClosedRange<CGFloat>?) -> Bool { rows == nil || isShown(stroke.bounds, in: rows) }

    /// Pictures you can see, lowest first.
    private var shownPictures: [PlacedPicture] {
        let rows = shownRows
        return model.project.pictures.filter { isShown($0.frame, in: rows) }
    }

    /// Opens a sketch where you left it, or at its start.
    private func placeInitially() {
        guard isSketch, !isPlaced, bounds.width > 200, bounds.height > 100 else { return }
        isPlaced = true
        layout = currentLayout
        guard let path = model.fileURL?.path, let place = Preferences.shared.place(of: path) else { return goToStart() }
        zoom = Self.limited(place[0])
        pan = CGPoint(x: -place[1] * viewScale, y: -place[2] * viewScale)
        if let page = pageSize { flippedTo = max(0, min(pageCount, Int((visibleArea.midY / page.height).rounded(.down)))) }
        if place.count > 3, let fit = Fit(rawValue: Int(place[3])), fit != .everything { zoom(to: fit) }
        clampPan()
    }

    /// Remembers what part of the sketch is on screen.
    func rememberPlace() {
        guard isSketch, isPlaced, let path = model.fileURL?.path else { return }
        let area = visibleArea
        Preferences.shared.remember(place: [zoom, area.minX, area.minY, Double(fit?.rawValue ?? -1)], of: path)
    }

    private struct Layout: Equatable {
        var paper: Paper
        var width: CGFloat?
        var flips: Bool
    }
    private var layout: Layout?
    private var currentLayout: Layout { Layout(paper: model.project.paper, width: sheetWidth, flips: flips) }

    /// Finds its feet again after the paper has changed, or pages have come and gone.
    private func followLayout() {
        followToolbar()
        guard isSketch, isPlaced else { return }
        let now = currentLayout, before = layout
        layout = now
        guard let before, before != now else {
            if pageSize != nil { clampPan() }
            return
        }
        if before.paper == now.paper && before.flips == now.flips {
            // Only the width is being changed.
            if let fit { zoom(to: fit) } else { clampPan() }
            return
        }
        if let page = pageSize { flippedTo = max(0, min(pageCount, Int((visibleArea.midY / page.height).rounded(.down)))) }
        if now.flips { zoom(to: .page) } else if sheetWidth != nil { zoom(to: .width) } else { fit = nil }
        clampPan()
        refreshCursor()
    }

    /// Makes room for the small toolbar, or takes it back.
    private func followToolbar() {
        let edge: CGFloat = model.isFocused && Preferences.shared.showsFocusBar ? 52 : 26
        guard edge != topEdge else { return }
        if sheetWidth != nil { pan.y += edge - topEdge }
        topEdge = edge
    }

    func goToStart() {
        flippedTo = 0
        if flips {
            zoom(to: .page)
        } else if sheetWidth != nil {
            zoom(to: .width)
            pan.y = topEdge
        } else if contentBounds.isNull {
            zoom = 1
            fit = nil
            pan = CGPoint(x: 60, y: 60)
        } else {
            zoom = max(0.35, min(1, (bounds.width - 80) / (contentBounds.width * Self.actualSize)))
            fit = nil
            pan = CGPoint(x: 40 - contentBounds.minX * viewScale, y: 40 - contentBounds.minY * viewScale)
        }
        clampPan()
        refreshCursor()
        setNeedsFrame()
    }

    /// Below the last line of writing, ready to carry on.
    func goToEnd() {
        if flips { return goToPage(pageCount - 1) }
        guard !contentBounds.isNull else { return goToStart() }
        pan.y = bounds.height * 0.6 - contentBounds.maxY * viewScale
        if sheetWidth == nil, contentBounds.width * viewScale < bounds.width { pan.x = 40 - contentBounds.minX * viewScale }
        if fit == .everything { fit = nil }
        clampPan()
        setNeedsFrame()
    }

    /// Shows a page from its top, or from its bottom when leafing backwards.
    func goToPage(_ index: Int, fromBottom: Bool = false) {
        guard let page = pageSize else { return }
        // One past the last is the page you would start next.
        let index = max(0, min(pageCount, index)), height = page.height * viewScale
        flippedTo = index
        if fit == .everything { fit = nil }
        let top = CGFloat(index) * height
        if height + topEdge + Self.bottomEdge <= bounds.height { pan.y = middle - height / 2 - top }
        else if fromBottom { pan.y = bounds.height - Self.bottomEdge - top - height }
        else { pan.y = topEdge - top }
        clampPan()
        setNeedsFrame()
    }

    func stepPage(_ direction: Int, fromBottom: Bool = false) { goToPage(currentPage + direction, fromBottom: fromBottom) }

    /// For when you have scrolled off into the blank: the closest writing, at the same zoom.
    func goToNearestInk() {
        let area = visibleArea
        let boxes = model.activeBoard.clips.flatMap(\.strokes).map(\.bounds) + model.project.pictures.map(\.frame)
        func distance(_ box: CGRect) -> CGFloat { hypot(box.midX - area.midX, box.midY - area.midY) }
        guard let nearest = boxes.min(by: { distance($0) < distance($1) }) else { return }
        pan = CGPoint(x: bounds.midX - nearest.midX * viewScale, y: bounds.midY - nearest.midY * viewScale)
        clampPan()
        setNeedsFrame()
    }

    /// Brings the top of something new into view, zooming out only if it is too wide to fit.
    func show(_ area: CGRect) {
        guard !area.isNull, area.width > 0 else { return }
        if sheetWidth == nil {
            zoom = Self.limited(min(zoom, (bounds.width - 60) / area.width / Self.actualSize))
            pan.x = bounds.midX - area.midX * viewScale
            fit = nil
        } else if fit == .everything { fit = nil }
        pan.y = topEdge - area.minY * viewScale
        clampPan()
        setNeedsFrame()
    }

    /// Puts this point of the canvas in the top left corner.
    func look(at corner: CGPoint) {
        pan = CGPoint(x: -corner.x * viewScale, y: -corner.y * viewScale)
        if fit == .everything { fit = nil }
        clampPan()
        setNeedsFrame()
    }

    func scroll(by delta: CGPoint) {
        pan.x += delta.x
        pan.y += delta.y
        if fit == .everything { fit = nil }
        clampPan()
        setNeedsFrame()
    }

    /// Shifts by a share of the view's height.
    func scrollScreens(_ screens: CGFloat) { scroll(by: CGPoint(x: 0, y: -bounds.height * screens)) }

    /// Scrolls, and turns the page when there is nothing left to scroll to.
    func scrollOrFlip(by delta: CGPoint) {
        let before = pan
        scroll(by: delta)
        if flips, pan == before { stepPage((delta.y == 0 ? delta.x : delta.y) < 0 ? 1 : -1, fromBottom: delta.y > 0) }
    }

    private static let zoomRange: ClosedRange<CGFloat> = 0.01...12
    private static func limited(_ zoom: CGFloat) -> CGFloat { max(zoomRange.lowerBound, min(zoomRange.upperBound, zoom)) }

    private func clampPan() {
        if isSketch {
            // Endless in practice: far enough for years of notes, near enough to keep positions exact.
            let limit = 400_000 * viewScale
            if let sheetWidth {
                let width = sheetWidth * viewScale
                pan.x = width + 40 < bounds.width ? (bounds.width - width) / 2 : max(bounds.width - width - 60, min(60, pan.x))
            } else {
                pan.x = max(-limit, min(limit, pan.x))
            }
            if let page = pageSize {
                let height = page.height * viewScale
                // There is always one more empty page below the last one.
                let first = flips ? currentPage : 0, end = flips ? currentPage + 1 : pageCount + 1
                let highest = topEdge - CGFloat(first) * height, lowest = bounds.height - Self.bottomEdge - CGFloat(end) * height
                if lowest <= highest { pan.y = max(lowest, min(highest, pan.y)) }
                else { pan.y = flips ? (lowest + highest) / 2 : highest }
            } else {
                pan.y = max(-limit, min(sheetWidth == nil ? limit : topEdge, pan.y))
            }
            return
        }
        let frame = model.project.aspect.size
        let slackX = max(0, (CGFloat(frame.x) * viewScale - bounds.width) / 2 + 80)
        let slackY = max(0, (CGFloat(frame.y) * viewScale - bounds.height) / 2 + 80)
        if zoom <= 1.001 { pan = .zero }
        pan.x = max(-slackX, min(slackX, pan.x))
        pan.y = max(-slackY, min(slackY, pan.y))
    }

    func setZoom(_ value: CGFloat, around anchor: CGPoint? = nil) {
        let anchor = anchor ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let fixed = toCanvas(anchor)
        zoom = isSketch ? Self.limited(value) : max(1, min(10, value))
        fit = nil
        let moved = toView(fixed)
        pan.x += anchor.x - moved.x
        pan.y += anchor.y - moved.y
        clampPan()
        refreshCursor()
        setNeedsFrame()
    }

    func zoomBy(_ factor: CGFloat) { setZoom(zoom * factor) }

    /// The most useful fit for this kind of file.
    func zoomToFit() { zoom(to: pageSize != nil ? .page : sheetWidth != nil ? .width : .everything) }

    func zoom(to fit: Fit) {
        guard isSketch else { return setZoom(1) }
        func share(_ length: CGFloat, _ margin: CGFloat, of canvas: CGFloat) -> CGFloat { (length - margin) / max(1, canvas) / Self.actualSize }
        var area = contentBounds
        switch fit {
        case .width:
            // Across the whole width, staying at the same height.
            if let sheetWidth { area = CGRect(x: 0, y: 0, width: sheetWidth, height: 1) }
            guard !area.isNull else { return goToStart() }
            let top = visibleArea.minY
            zoom = Self.limited(min(sheetWidth == nil ? 2 : 4, share(bounds.width, 60, of: area.width)))
            pan = CGPoint(x: bounds.midX - area.midX * viewScale, y: -top * viewScale)
        case .page, .everything:
            if let page = pageSize {
                let whole = fit == .everything && !flips
                area = CGRect(x: 0, y: whole ? 0 : CGFloat(currentPage) * page.height, width: page.width,
                              height: page.height * (whole ? CGFloat(pageCount) : 1))
            } else if let sheetWidth {
                area = CGRect(x: 0, y: 0, width: sheetWidth, height: max(sheetWidth / 2, area.isNull ? 0 : area.maxY))
            }
            guard !area.isNull else { return goToStart() }
            zoom = Self.limited(min(sheetWidth == nil ? 2 : 4, share(bounds.width, 70, of: area.width), share(bounds.height, topEdge + Self.bottomEdge, of: area.height)))
            pan = CGPoint(x: bounds.midX - area.midX * viewScale, y: middle - area.midY * viewScale)
        }
        self.fit = fit
        clampPan()
        refreshCursor()
        setNeedsFrame()
    }
    func zoomToActualSize() { setZoom(1) }

    override func magnify(with event: NSEvent) {
        setZoom(zoom * (1 + event.magnification), around: convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.command) {
            setZoom(zoom * (1 + event.scrollingDeltaY * 0.01), around: point)
        } else {
            // A mouse wheel reports lines rather than points.
            let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
            let delta = CGPoint(x: event.scrollingDeltaX * step, y: event.scrollingDeltaY * step)
            let before = pan
            scroll(by: delta)
            if flips { pullPage(delta, moved: CGPoint(x: pan.x - before.x, y: pan.y - before.y), event) }
        }
    }

    /// How far the fingers have gone on scrolling after the page came to its edge.
    private var pull = CGPoint.zero
    private var hasPulled = false
    private var lastPull: TimeInterval = 0

    /// Scrolling on at the edge of a page turns it: one page per swipe, or per few clicks of a wheel.
    private func pullPage(_ delta: CGPoint, moved: CGPoint, _ event: NSEvent) {
        let isWheel = event.phase.isEmpty && event.momentumPhase.isEmpty
        if event.phase.contains(.began) || (isWheel && event.timestamp - lastPull > 0.35) {
            pull = .zero
            hasPulled = false
        }
        lastPull = event.timestamp
        // The fingers have left: what still rolls on must not turn pages.
        guard event.momentumPhase.isEmpty, !hasPulled else { return }
        pull.x += delta.x - moved.x
        pull.y += delta.y - moved.y
        let distance = abs(pull.y) >= abs(pull.x) ? pull.y : pull.x
        guard abs(distance) > (isWheel ? 20 : 70) else { return }
        hasPulled = true
        stepPage(distance < 0 ? 1 : -1, fromBottom: distance > 0 && distance == pull.y)
    }

    override func otherMouseDragged(with event: NSEvent) {
        scroll(by: CGPoint(x: event.deltaX, y: event.deltaY))
    }

    // MARK: Frame loop

    func setNeedsFrame() {
        needsFrame = true
        link?.isPaused = false
    }

    @objc private func tick(_ link: CADisplayLink) {
        let elapsed = lastTick == 0 ? 0 : min(0.1, link.timestamp - lastTick)
        lastTick = link.timestamp
        if model.transport.isPlaying {
            model.advance(by: elapsed)
            needsFrame = true
        }
        straightenIfHeld()
        #if DEBUG
        onTick?(link.timestamp, link.targetTimestamp, needsFrame)
        #endif
        if needsFrame {
            if hasNewInk { drawAtOnce() } else { renderWhenPossible() }
        } else if gesture == nil {
            link.isPaused = true
            lastTick = 0
        }
    }

    /// What the pen does is drawn as soon as its samples have been taken in, up to 120 times a second.
    /// The display link is no use for that: with frames going straight to the screen it comes anything
    /// from 8 to 40 ms after the last time, and the ink would move in just such uneven steps.
    private func drawAtOnce() {
        guard needsFrame, hasNewInk, !drawIsPlanned else { return }
        let now = CACurrentMediaTime()
        // A very long stroke takes longer to draw. Leave time to take in what the pen does.
        var wait = lastRender + max(0.008, min(0.016, renderCost * 3)) - now
        // While the screen still has the last ones, another would only queue up behind them.
        if wait < 0.0005, framesUnderway.withLock({ $0 }) >= 2 {
            if now - lastRender < 0.04 {
                wait = 0.001
            } else {
                // Some frames are never reported, such as those of a window that has just been covered.
                framesUnderway.withLock { $0 = 0 }
            }
        }
        guard wait >= 0.0005 else { return renderWhenPossible() }
        drawIsPlanned = true
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.schedule(deadline: .now() + wait, leeway: .nanoseconds(0))
        timer.setEventHandler { [weak self] in
            self?.inkTimer = nil
            self?.drawIsPlanned = false
            self?.drawAtOnce()
        }
        inkTimer = timer
        timer.resume()
    }

    /// Asks the screen for a picture to draw in, and draws once it is there. When the Mac is busy that can
    /// take a tenth of a second. Waiting for it elsewhere means that the pen is still followed, and that
    /// the picture shows where the pen is by then.
    private func renderWhenPossible() {
        guard !drawableIsAwaited else { return }
        drawableIsAwaited = true
        drawableQueue.async { [weak self, metalLayer] in
            let drawable = metalLayer.nextDrawable()
            DispatchQueue.main.async {
                guard let self else { return }
                self.drawableIsAwaited = false
                guard self.needsFrame else { return }
                // None came. The next refresh of the screen tries again.
                guard let drawable else { return self.lastRender = CACurrentMediaTime() }
                self.render(into: drawable)
            }
        }
    }
    private let drawableQueue = DispatchQueue(label: "drawables", qos: .userInteractive, autoreleaseFrequency: .workItem)
    private var drawableIsAwaited = false
    private var beforeWaiting: CFRunLoopObserver?
    private var inkTimer: DispatchSourceTimer?
    private var drawIsPlanned = false
    /// Whether the pen did something since the last frame.
    private var hasNewInk = false
    private var lastRender: CFTimeInterval = 0
    private var renderCost: CFTimeInterval = 0
    /// Frames sent off that aren't on screen yet.
    private let framesUnderway = OSAllocatedUnfairLock(initialState: 0)

    // MARK: Drawing

    private var base: InkRenderer.Target?
    private var frameTarget: InkRenderer.Target?
    private var player: PerformancePlayer?

    private struct BaseKey: Equatable {
        var rows: ClosedRange<CGFloat>?
        var revision: Int
        var viewport: Viewport
        var erasing: Set<UUID>
        var transforming: Bool
        var completed: Int?
        var writesFixed = false
    }
    private var baseKey: BaseKey?

    private struct PictureKey: Equatable {
        var rows: ClosedRange<CGFloat>?
        var revision: Int
        var viewport: Viewport
        var transform: InkTransform
        var generation: Int
    }
    private var pictureKey: PictureKey?
    private var pictureLayer: MTLTexture?
    private var pictureTiles: PictureTiles?
    private var pictureCount = 0

    /// Pictures are on a layer of their own, which only changes when they do or when you move around.
    /// While you write, they cost next to nothing. Without any, there is no layer.
    private func drawPictures(_ renderer: InkRenderer, width: Int, height: Int, commands: MTLCommandBuffer) throws -> MTLTexture? {
        guard !model.project.pictures.isEmpty else {
            pictureLayer = nil
            pictureTiles = nil
            pictureKey = nil
            return nil
        }
        let tiles = pictureTiles ?? PictureTiles(device: renderer.device)
        if pictureTiles == nil {
            pictureTiles = tiles
            tiles.changed = { [weak self] in self?.setNeedsFrame() }
        }
        if pictureLayer?.width != width || pictureLayer?.height != height {
            pictureLayer = try renderer.makePictureLayer(width: width, height: height)
            pictureKey = nil
        }
        if model.project.pictures.count < pictureCount { tiles.keepOnly(model.project.pictures) }
        pictureCount = model.project.pictures.count
        let key = PictureKey(rows: shownRows, revision: model.revision, viewport: viewport, transform: transform, generation: tiles.generation)
        if let pictureLayer, key != pictureKey {
            let pictures = shownPictures.map { transform != .identity && model.selection.contains($0.id) ? $0.transformed(transform) : $0 }
            renderer.draw(tiles.quads(for: pictures, viewport: viewport, size: CGSize(width: width, height: height)), into: pictureLayer, commands: commands)
            pictureKey = key
        }
        return pictureLayer
    }
    private var playerKey: BaseKey?

    private var isDark: Bool { model.project.hasDarkBackdrop }

    #if DEBUG
    /// One frame's way to the screen. Times in seconds since startup, like those of events.
    struct FrameTrace {
        var input: TimeInterval, began: TimeInterval, waited: TimeInterval, cpu: TimeInterval
        var gpu: TimeInterval = 0, shown: TimeInterval = 0
    }
    /// Called from any thread, once a frame is on screen.
    var onFrame: ((FrameTrace) -> Void)?
    /// Called for every refresh of the screen, with the time it is for and whether anything was drawn.
    var onTick: ((TimeInterval, TimeInterval, Bool) -> Void)?
    /// When the newest pen sample that has been drawn was made.
    private var newestInput: TimeInterval = 0
    #endif

    /// Frames can come for minutes without any event in between, and only events clear up behind themselves.
    /// - Parameter drawable: the picture to draw in. Without one it waits for the screen, for when the view must not lag behind its window.
    private func render(into drawable: CAMetalDrawable? = nil) { autoreleasepool { drawFrame(into: drawable) } }

    private func drawFrame(into ready: CAMetalDrawable?) {
        let began = CACurrentMediaTime()
        lastRender = began
        defer { renderCost = CACurrentMediaTime() - began }
        followLayout()
        needsFrame = false
        hasNewInk = false
        guard let renderer = model.renderer, window != nil, metalLayer.drawableSize.width > 1 else { return }
        let width = Int(metalLayer.drawableSize.width), height = Int(metalLayer.drawableSize.height)
        do {
            if base?.width != width || base?.height != height || base == nil {
                base = try renderer.makeTarget(width: width, height: height)
                frameTarget = try renderer.makeTarget(width: width, height: height)
                player = try PerformancePlayer(renderer: renderer, width: width, height: height)
                baseKey = nil
                playerKey = nil
            }
            #if DEBUG
            let asked = CACurrentMediaTime()
            var waited: TimeInterval = 0
            #endif
            guard let base, let frameTarget, let player, let commands = renderer.queue.makeCommandBuffer(),
                let drawable = ready ?? metalLayer.nextDrawable(), drawable.texture.width == width, drawable.texture.height == height
            else {
                needsFrame = true
                return
            }

            #if DEBUG
            waited = CACurrentMediaTime() - asked
            #endif

            let playing = model.transport.isPlaying
            if playing, let time = model.transport.time {
                let performance = model.activePerformance
                let key = BaseKey(revision: model.revision, viewport: viewport, erasing: [], transforming: false)
                if key != playerKey {
                    player.reset()
                    playerKey = key
                }
                try player.draw(performance, at: time, viewport: viewport, into: frameTarget, commands: commands)
            } else {
                let key = BaseKey(
                    rows: shownRows, revision: model.revision, viewport: viewport, erasing: erasing,
                    transforming: transform != .identity, completed: model.transport.time.map { model.activeTiming.completed(at: $0) },
                    writesFixed: model.writesFixed)
                let region = key == baseKey ? nil : regionToRedraw(from: baseKey, to: key)
                let scene = editingScene(withSettled: key != baseKey, within: region)
                if key != baseKey {
                    try renderer.draw(scene.settled, into: base, viewport: viewport, clear: true, region: region, commands: commands)
                    baseKey = key
                    model.touched = nil
                    #if DEBUG
                    if region == nil { redraws.all += 1 } else { redraws.spot += 1 }
                    #endif
                }
                renderer.copy(base, to: frameTarget, commands: commands)
                try renderer.draw(scene.live, into: frameTarget, viewport: viewport, clear: false, commands: commands)
            }
            var style = backdropStyle(playing: playing)
            style.ring = eraserRing
            ringIsShown = style.ring != nil
            let pictures = try drawPictures(renderer, width: width, height: height, commands: commands)
            renderer.present(frameTarget, pictures: pictures, over: style, viewport: viewport, to: drawable.texture, commands: commands)
            #if DEBUG
            if let onFrame, gesture != nil || ringIsShown {
                let trace = FrameTrace(input: newestInput, began: began, waited: waited, cpu: CACurrentMediaTime() - began)
                drawable.addPresentedHandler { shown in
                    var trace = trace
                    trace.shown = shown.presentedTime
                    trace.gpu = commands.gpuEndTime - commands.gpuStartTime
                    onFrame(trace)
                }
            }
            #endif
            framesUnderway.withLock { $0 += 1 }
            drawable.addPresentedHandler { [framesUnderway] _ in framesUnderway.withLock { $0 = max(0, $0 - 1) } }
            commands.present(drawable)
            commands.commit()
            #if DEBUG
            framesDrawn += 1
            #endif
        } catch {
            model.say("The canvas can't be drawn: \(error.localizedDescription)", problem: true)
        }
        updateOverlays()
        updateViewInfo()
        model.mapNeedsUpdate()
    }

    #if DEBUG
    /// Draws once, right now, for timing.
    func drawForTiming() { render() }
    private(set) var framesDrawn = 0
    var showsRingNow: Bool { ringIsShown }
    /// Whether all pictures on screen are as sharp as they get.
    var picturesAreReady: Bool { !needsFrame && pictureTiles?.isReady == true }
    var fadedStrokes: Int { erasing.count }
    /// How often all settled ink was drawn again, and how often only one spot of it.
    private(set) var redraws = (all: 0, spot: 0)
    /// The largest difference between the settled ink as it is, drawn spot by spot, and all of it drawn afresh. 0...255.
    func worstLeftover() -> Int? {
        guard let renderer = model.renderer, let base, gesture == nil, baseKey?.revision == model.revision, let commands = renderer.queue.makeCommandBuffer(),
              let fresh = try? renderer.makeTarget(width: base.width, height: base.height) else { return nil }
        try? renderer.draw(editingScene(withSettled: true).settled, into: fresh, viewport: viewport, clear: true, commands: commands)
        let row = base.width * 4, size = row * base.height
        let buffers = [base, fresh].compactMap { target -> MTLBuffer? in
            guard let buffer = renderer.device.makeBuffer(length: size, options: .storageModeShared), let blit = commands.makeBlitCommandEncoder() else { return nil }
            blit.copy(from: target.texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: base.width, height: base.height, depth: 1),
                      to: buffer, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: size)
            blit.endEncoding()
            return buffer
        }
        commands.commit()
        commands.waitUntilCompleted()
        guard buffers.count == 2, commands.error == nil else { return nil }
        let a = buffers[0].contents().assumingMemoryBound(to: UInt8.self), b = buffers[1].contents().assumingMemoryBound(to: UInt8.self)
        if memcmp(a, b, size) == 0 { return 0 }
        return (0..<size).reduce(0) { max($0, abs(Int(a[$1]) - Int(b[$1]))) }
    }
    /// As if the screen never reported back about frames it was given.
    func loseTrackOfFrames() { framesUnderway.withLock { $0 = 99 } }
    #endif

    private func updateViewInfo() {
        let info = model.viewInfo
        let percent = Int((zoom * 100).rounded())
        let fit = isSketch ? fit : zoom <= 1.001 ? .page : nil
        let page = pageSize == nil ? nil : currentPage + 1, pages = pageCount
        // Between pages there is always a way back. On an endless sheet you can get lost.
        let isLost = isSketch && page == nil && !contentBounds.isNull && !contentBounds.intersects(visibleArea)
        guard info.percent != percent || info.fit != fit || info.page != page || info.pageCount != pages || info.isLost != isLost else { return }
        // Not straight away: this can run while SwiftUI is laying out the window.
        DispatchQueue.main.async {
            if info.percent != percent { info.percent = percent }
            if info.fit != fit { info.fit = fit }
            if info.page != page { info.page = page }
            if info.pageCount != pages { info.pageCount = pages }
            if info.isLost != isLost { info.isLost = isLost }
        }
    }

    private func backdropStyle(playing: Bool) -> BackdropStyle {
        let project = model.project
        var style = BackdropStyle(
            surround: Preferences.shared.colors.surround, paper: project.backdropColor,
            guide: isDark ? InkColor(hex: 0xFFFFFF) : InkColor(hex: 0x203040),
            guideStrength: (isDark ? 0.13 : 0.16) * project.guideStrength,
            // While playing you see exactly what will be exported.
            guides: playing ? .none : project.guides, spacing: project.guideSpacing,
            frame: isSketch ? SIMD2(project.sheetWidth ?? 1, project.pageSize?.y ?? 1e9) : project.aspect.size,
            layout: !isSketch ? .frame : sheetWidth == nil ? .endless : .pages)
        if let page = pageSize {
            let height = Float(page.height), end = Float(pageCount) * height
            if !flips {
                style.paperRange = (0, end, height)
            } else {
                let top = Float(currentPage) * height
                style.paperRange = currentPage < pageCount ? (top, top + height, 0) : (top, top, height)
            }
        }
        return style
    }

    /// If all that happened is that ink came or went, or that the eraser touched more of it, only the surroundings need drawing.
    private func regionToRedraw(from old: BaseKey?, to new: BaseKey) -> CGRect? {
        guard var same = old else { return nil }
        if new.revision != same.revision {
            guard let touched = model.touched, touched.from == same.revision, touched.to == new.revision, !touched.area.isNull,
                  new.completed == nil, new.erasing.isEmpty, same.erasing.isSubset(of: touched.gone) else { return nil }
            same.revision = new.revision
            same.erasing = []
            return same == new ? touched.area : nil
        }
        guard new.erasing.isSuperset(of: same.erasing) else { return nil }
        let touched = new.erasing.subtracting(same.erasing)
        same.erasing = new.erasing
        guard same == new, !touched.isEmpty else { return nil }
        let region = erasable.reduce(CGRect.null) { touched.contains($1.stroke.id) ? $0.union($1.bounds) : $0 }
        return region.isNull ? nil : region
    }

    /// What to draw while editing. `settled` ink is cached between frames, `live` ink is redrawn.
    /// With `region`, settled ink that doesn't reach into it is left out.
    private func editingScene(withSettled: Bool, within region: CGRect? = nil) -> (settled: [InkItem], live: [InkItem]) {
        var settled: [InkItem] = []
        var live: [InkItem] = []
        let time = model.transport.time
        let moving = transform != .identity
        let dim: Float = model.dimsOtherClips ? 0.32 : 1

        // With nothing moving and no playhead, only the cached ink and the stroke under the pen matter.
        let clips = withSettled || moving || time != nil ? model.activeBoard.clips : []
        // While writing fixed ink, the ink that draws itself steps back, to tell the two apart.
        let animatedAlpha: Float = model.writesFixed && time == nil ? 0.32 : 1
        let rows = shownRows
        let near = region.map { InkRenderer.surroundings(of: $0, at: viewport.scale) }
        for clip in clips {
            let isActive = clip.id == model.activeClipID
            let done = isActive ? time.map { model.activeTiming.completed(at: $0) } : nil
            // Fixed ink lies underneath the rest, as in the finished clip.
            var order = Array(clip.strokes.enumerated())
            if clip.strokes.contains(where: \.isFixed) { order = order.filter(\.element.isFixed) + order.filter { !$0.element.isFixed } }
            for (i, stroke) in order {
                guard isShown(stroke, in: rows) else { continue }
                if let near, !moving, time == nil, !stroke.bounds.intersects(near) { continue }
                let isSelected = model.selection.contains(stroke.id)
                if isSelected && moving {
                    live.append(InkItem(stroke, transform: transform))
                    continue
                }
                var alpha: Float = isSelected ? 1 : !isActive ? dim : stroke.isFixed ? 1 : animatedAlpha
                if let done, let time, i >= done, !stroke.isFixed {
                    alpha = isSelected ? 0.5 : 0.13
                    if i == done, let reveal = model.activeTiming.reveal(of: i, stroke: stroke, at: time) {
                        live.append(InkItem(stroke, reveal: reveal))
                    }
                }
                if erasing.contains(stroke.id) { alpha *= 0.15 }
                settled.append(InkItem(stroke, alpha: alpha))
            }
        }
        if case .drawing(let drawing) = gesture { live.append(InkItem(drawing.stroke())) }
        if case .shaping(let shape) = gesture { live += shapeStrokes(shape).map { InkItem($0) } }
        return (settled, live)
    }

    // MARK: Overlays (selection, lasso, erased spots)

    private let lassoLayer = CAShapeLayer()
    private let selectionLayer = CAShapeLayer()
    private let handleLayer = CAShapeLayer()
    private let gapLayer = CAShapeLayer()
    /// Shows how far down a sketch you are.
    private let scrollerLayer = CAShapeLayer()
    private var pointer: CGPoint?

    private func setUpOverlays() {
        let blue = NSColor(srgbRed: 0.42, green: 0.74, blue: 1, alpha: 1)
        for shape in [scrollerLayer, gapLayer, lassoLayer, selectionLayer, handleLayer] {
            shape.fillColor = nil
            shape.lineWidth = 1.25
            shape.actions = ["path": NSNull(), "position": NSNull(), "bounds": NSNull(), "hidden": NSNull(),
                             "strokeColor": NSNull(), "contentsScale": NSNull()]
            layer?.addSublayer(shape)
        }
        lassoLayer.strokeColor = blue.cgColor
        lassoLayer.fillColor = blue.withAlphaComponent(0.08).cgColor
        lassoLayer.lineDashPattern = [5, 4]
        selectionLayer.strokeColor = blue.withAlphaComponent(0.8).cgColor
        selectionLayer.lineDashPattern = [4, 3]
        handleLayer.fillColor = NSColor.white.cgColor
        handleLayer.strokeColor = blue.cgColor
        gapLayer.lineDashPattern = [2, 4]
        gapLayer.lineCap = .round
        scrollerLayer.lineCap = .round
        scrollerLayer.lineWidth = 4
    }

    private func updateOverlays() {
        let playing = model.transport.isPlaying
        // Setting anything, even to what it was, makes the whole window update itself. While the pen is
        // moving that would happen on every frame, so `show` and `tint` only pass on what is different.
        for shape in [scrollerLayer, gapLayer, lassoLayer, selectionLayer, handleLayer] where shape.contentsScale != backing {
            shape.contentsScale = backing
        }
        updateScroller()

        if case .lasso(let points) = gesture, points.count > 1 {
            let path = CGMutablePath()
            path.addLines(between: points.map(toView))
            path.closeSubpath()
            lassoLayer.show(path)
        } else {
            lassoLayer.show(nil)
        }

        if let box = selectionBox, !playing {
            let rect = toView(transform.apply(box)).insetBy(dx: -8, dy: -8)
            selectionLayer.show(CGPath(rect: rect, transform: nil))
            let handles = CGMutablePath()
            for corner in model.selectionIsLocked ? [] : corners(of: rect) {
                handles.addEllipse(in: CGRect(x: corner.x - 4.5, y: corner.y - 4.5, width: 9, height: 9))
            }
            handleLayer.show(handles)
        } else {
            selectionLayer.show(nil)
            handleLayer.show(nil)
        }

        // Show the spots where new ink will take over an erased stroke's place in the order.
        let spots = CGMutablePath()
        // The order of strokes doesn't show in a sketch, so neither do its gaps.
        if !playing && !isSketch && !model.gaps.isEmpty {
            let clipsHere = Set(model.activeBoard.clips.map(\.id))
            for gap in model.gaps where clipsHere.contains(gap.clipID) && !gap.isFilled && gap.next != nil {
                let rect = toView(gap.region).insetBy(dx: -6, dy: -6)
                spots.addRoundedRect(in: rect, cornerWidth: min(8, rect.width / 2), cornerHeight: min(8, rect.height / 2))
            }
        }
        gapLayer.tint((isDark ? NSColor.white : NSColor.black).withAlphaComponent(0.4).cgColor)
        gapLayer.show(spots.isEmpty ? nil : spots)
    }

    private func updateScroller() {
        guard isSketch, !flips, !contentBounds.isNull || pageSize != nil else { return scrollerLayer.show(nil) }
        let area = visibleArea
        var top = min(contentBounds.minY, area.minY), bottom = max(contentBounds.maxY, area.maxY)
        if sheetWidth != nil { top = 0 }
        if let page = pageSize { bottom = CGFloat(pageCount + 1) * page.height }
        let track = bounds.height - 16
        let share = area.height / max(bottom - top, 1)
        guard share < 0.98, track > 60 else { return scrollerLayer.show(nil) }
        let length = max(28, track * share)
        let start = 8 + (track - length) * max(0, min(1, (area.minY - top) / max(bottom - top - area.height, 1)))
        let path = CGMutablePath()
        path.move(to: CGPoint(x: bounds.width - 7, y: start + 2))
        path.addLine(to: CGPoint(x: bounds.width - 7, y: start + length - 2))
        scrollerLayer.show(path)
        // It sits beside the paper if there is room, otherwise on top of it.
        let isBeside = sheetWidth.map { toView(SIMD2(Float($0), 0)).x < bounds.width - 10 } ?? false
        let onDark = isBeside ? Preferences.shared.colors.surround.brightness < 0.5 : isDark
        scrollerLayer.tint((onDark ? NSColor.white : NSColor.black).withAlphaComponent(0.28).cgColor)
    }

    /// Drawn with the ink rather than as a layer on top. Layers go to the screen with the rest of the
    /// window, which takes longer and holds up the ink too when it happens for every step of the pen.
    private var eraserRing: BackdropStyle.Ring? {
        guard let pointer, showsEraserRing else { return nil }
        return BackdropStyle.Ring(
            center: SIMD2(Float(pointer.x * backing), Float(pointer.y * backing)),
            radius: model.pen.eraserRadius * Float(viewScale * backing), thickness: Float(1.25 * backing),
            color: InkColor(hex: isDark && !isOnWhitePage(pointer) ? 0xFFFFFF : 0x000000), opacity: 0.75)
    }

    private func isOnWhitePage(_ viewPoint: CGPoint) -> Bool {
        guard !model.project.pictures.isEmpty else { return false }
        let p = toCanvas(viewPoint)
        return shownPictures.contains { $0.file.kind == .pdf && $0.isOpaque && $0.frame.contains(CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))) }
    }
    private var ringIsShown = false

    private var showsEraserRing: Bool {
        if case .erasing = gesture { return true }
        return gesture == nil && (model.tool == .eraser || penIsFlipped) && !model.transport.isPlaying
    }

    private func corners(of r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
         CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
    }

    private var selectionBox: CGRect? {
        guard !model.selection.isEmpty else { return nil }
        let box = model.selectedPictures.reduce(model.selectedStrokes.reduce(CGRect.null) { $0.union($1.bounds) }) { $0.union($1.frame) }
        return box.isNull ? nil : box
    }

    // MARK: Cursor

    override func resetCursorRects() {
        let look = currentCursorLook
        if look != cursorLook || cursor == nil {
            cursorLook = look
            cursor = Self.cursor(look)
        }
        addCursorRect(bounds, cursor: cursor ?? .arrow)
    }

    /// Only if it would look different. This is called for every change to the file, and making a new one takes a moment.
    func refreshCursor() {
        if currentCursorLook != cursorLook { window?.invalidateCursorRects(for: self) }
    }

    private enum CursorLook: Equatable {
        case closedHand, openHand, crosshair, arrow
        case dot(diameter: CGFloat, color: InkColor, opacity: CGFloat, dark: Bool)
    }
    private var cursorLook: CursorLook?
    private var cursor: NSCursor?

    private var currentCursorLook: CursorLook {
        if case .panning = gesture { return .closedHand }
        if spaceIsHeld { return .openHand }
        switch model.tool {
        case .hand: return .openHand
        case .select, .shape: return .crosshair
        case .eraser: return .dot(diameter: 3, color: InkColor(hex: isDark ? 0xFFFFFF : 0x000000), opacity: 1, dark: isDark)
        case .pen, .highlighter:
            switch Preferences.shared.pointer {
            case .crosshair: return .crosshair
            case .arrow: return .arrow
            case .dot: break
            }
            let width = model.tool == .pen ? model.pen.width : model.pen.highlighterWidth
            return .dot(diameter: max(3, min(60, CGFloat(width) * viewScale)), color: model.color, opacity: model.tool == .pen ? 1 : 0.5, dark: isDark)
        }
    }

    private static func cursor(_ look: CursorLook) -> NSCursor {
        switch look {
        case .closedHand: .closedHand
        case .openHand: .openHand
        case .crosshair: .crosshair
        case .arrow: .arrow
        case .dot(let diameter, let c, let opacity, let dark):
            dotCursor(diameter: diameter, color: NSColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: opacity), dark: dark)
        }
    }

    private static func dotCursor(diameter: CGFloat, color: NSColor, dark: Bool) -> NSCursor {
        let size = diameter + 4
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let dot = NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2))
            color.setFill()
            dot.fill()
            (dark ? NSColor.black : NSColor.white).withAlphaComponent(0.6).setStroke()
            dot.lineWidth = 1
            dot.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: size / 2, y: size / 2))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { hover(event) }
    override func mouseEntered(with event: NSEvent) { hover(event) }
    override func mouseExited(with event: NSEvent) {
        pointer = nil
        if gesture == nil { Self.wantsEverySample(false) }
        moveRing()
    }

    private func hover(_ event: NSEvent) {
        pointer = convert(event.locationInWindow, from: nil)
        Self.wantsEverySample(true)
        #if DEBUG
        newestInput = event.timestamp
        #endif
        moveRing()
    }

    /// Without the eraser, nothing on the canvas follows the pointer.
    private func moveRing() {
        guard ringIsShown || showsEraserRing else { return }
        hasNewInk = true
        setNeedsFrame()
    }

    // MARK: Pen input

    private enum Gesture {
        case drawing(LiveStroke)
        case erasing(last: SIMD2<Float>)
        case lasso([SIMD2<Float>])
        case moving(from: SIMD2<Float>)
        case scaling(anchor: SIMD2<Float>, from: SIMD2<Float>)
        case shaping(ShapeDrag)
        case panning(last: CGPoint)
    }
    private struct ShapeDrag: Equatable {
        var from: SIMD2<Float>
        var to: SIMD2<Float>
        var isRegular = false
    }
    private var gesture: Gesture? {
        didSet { if PenActivity.isDown != (gesture != nil) { PenActivity.isDown = gesture != nil } }
    }
    /// Strokes the eraser has touched, until the pen lifts.
    private var erasing: Set<UUID> = []
    /// All it could touch, looked up once per stroke of the eraser.
    private var erasable: [(stroke: Stroke, bounds: CGRect)] = []
    private var transform = InkTransform.identity
    private var penIsFlipped = false

    var isBusy: Bool { gesture != nil }

    /// Whether macOS passes on every sample the tablet has, or merges them. Changing this waits for
    /// another process, mostly briefly but now and then for a tenth of a second. So it happens when the
    /// pointer comes and goes, not at the start and end of every stroke.
    private static func wantsEverySample(_ wanted: Bool) {
        guard getsEverySample != wanted else { return }
        getsEverySample = wanted
        NSEvent.isMouseCoalescingEnabled = !wanted
    }
    private static var getsEverySample = false

    override func tabletProximity(with event: NSEvent) {
        penIsFlipped = event.isEnteringProximity && event.pointingDeviceType == .eraser
        if event.isEnteringProximity { model.penMonitor.isTablet = true }
        moveRing()
    }

    /// Tablet drivers deliver pressure on ordinary mouse events. A mouse or trackpad has none worth
    /// using, so it writes at a steady medium pressure.
    private func pressure(of event: NSEvent) -> Float {
        switch event.subtype {
        case .tabletPoint:
            if !model.penMonitor.isTablet { model.penMonitor.isTablet = true }
            return event.pressure
        case .touch:
            return 0.5
        default:
            return event.pressure > 0 && event.pressure < 1 ? event.pressure : 0.5
        }
    }

    override func mouseDown(with event: NSEvent) { begin(event, erase: penIsFlipped) }
    override func mouseDragged(with event: NSEvent) { move(event) }
    override func mouseUp(with event: NSEvent) { end(event) }
    // The pen's side button usually arrives as a right click: hold it to erase without switching tools.
    override func rightMouseDown(with event: NSEvent) { begin(event, erase: true) }
    override func rightMouseDragged(with event: NSEvent) { move(event) }
    override func rightMouseUp(with event: NSEvent) { end(event) }

    private func begin(_ event: NSEvent, erase: Bool) {
        window?.makeFirstResponder(self)
        guard gesture == nil, model.renderer != nil else { return }
        #if DEBUG
        newestInput = event.timestamp
        #endif
        if model.transport.isPlaying { model.seek(nil) }
        Self.wantsEverySample(true)
        let viewPoint = convert(event.locationInWindow, from: nil)
        let point = toCanvas(viewPoint)
        pointer = viewPoint

        if spaceIsHeld || (model.tool == .hand && !erase) {
            gesture = .panning(last: viewPoint)
            refreshCursor()
        } else if erase || model.tool == .eraser {
            gesture = .erasing(last: point)
            let rows = shownRows
            erasable = model.activeBoard.clips.flatMap(\.strokes).filter { isShown($0, in: rows) }.map { ($0, $0.bounds) }
            eraseAlong(from: point, to: point)
        } else if model.tool == .select {
            beginSelecting(at: viewPoint, point: point, event: event)
        } else if model.tool == .shape {
            if let shownRows, !shownRows.contains(CGFloat(point.y)) { return }
            let start = snapped(point, event)
            gesture = .shaping(ShapeDrag(from: start, to: start, isRegular: event.modifierFlags.contains(.shift)))
        } else {
            // With one page showing, what is written above or below it would vanish at once.
            if let shownRows, !shownRows.contains(CGFloat(point.y)) { return }
            let marker = model.tool == .highlighter
            let live = LiveStroke(
                kind: marker ? .highlighter : .pen, color: model.color,
                width: marker ? model.pen.highlighterWidth : model.pen.width,
                smoothing: model.pen.smoothing, pressureResponse: model.pen.pressureResponse,
                nib: marker ? .round : model.pen.nib, lineStyle: marker ? .solid : model.pen.lineStyle,
                start: point, pressure: pressure(of: event), time: event.timestamp)
            live.isLine = event.modifierFlags.contains(.shift)
            gesture = .drawing(live)
        }
        hasNewInk = true
        setNeedsFrame()
    }

    private func move(_ event: NSEvent) {
        #if DEBUG
        newestInput = event.timestamp
        #endif
        let viewPoint = convert(event.locationInWindow, from: nil)
        let point = toCanvas(viewPoint)
        pointer = viewPoint
        switch gesture {
        case .drawing(let live):
            let p = pressure(of: event)
            live.add(point, pressure: p, time: event.timestamp, stillness: Float(2.5 / viewScale))
            if event.modifierFlags.contains(.shift) { live.isLine = true }
            if model.showsInspector { model.penMonitor.feel(p, at: event.timestamp) }
        case .erasing(let last):
            eraseAlong(from: last, to: point)
            gesture = .erasing(last: point)
        case .lasso(var points):
            if let last = points.last, simd_distance(last, point) * Float(viewScale) > 2 {
                points.append(point)
                gesture = .lasso(points)
            }
        case .moving(let start):
            var offset = point - start
            if event.modifierFlags.contains(.shift) {
                if abs(offset.x) > abs(offset.y) { offset.y = 0 } else { offset.x = 0 }
            }
            transform = InkTransform(offset: offset)
        case .scaling(let anchor, let start):
            let from = simd_distance(start, anchor)
            let along = simd_dot(point - anchor, simd_normalize(start - anchor))
            transform = .scaling(max(0.1, min(10, along / max(from, 1))), about: anchor)
        case .shaping(var shape):
            shape.to = snapped(point, event)
            shape.isRegular = event.modifierFlags.contains(.shift)
            gesture = .shaping(shape)
        case .panning(let last):
            gesture = .panning(last: viewPoint)
            scroll(by: CGPoint(x: viewPoint.x - last.x, y: viewPoint.y - last.y))
        case nil:
            return
        }
        hasNewInk = true
        setNeedsFrame()
    }

    /// The shape under the pen. Drawn again on every frame, but only worked out when the pen has moved.
    private var shapeCache: (drag: ShapeDrag, kind: ShapeKind, strokes: [Stroke])?

    private func shapeStrokes(_ shape: ShapeDrag) -> [Stroke] {
        if let cached = shapeCache, cached.drag == shape, cached.kind == model.shape { return cached.strokes }
        let strokes = model.shape == .graph
            ? model.graphStrokes(from: shape.from, to: shape.to)
            : model.shape.strokes(from: shape.from, to: shape.to, regular: shape.isRegular, color: model.color,
                                  width: model.pen.width, lineStyle: model.pen.lineStyle, options: model.shapeOptions)
        shapeCache = (shape, model.shape, strokes)
        return strokes
    }

    private func snapped(_ point: SIMD2<Float>, _ event: NSEvent) -> SIMD2<Float> {
        model.snapsToGuides != event.modifierFlags.contains(.command) ? model.project.snapped(point) : point
    }

    private func end(_ event: NSEvent) {
        guard let finished = gesture else { return }
        defer { shapeCache = nil }
        let point = toCanvas(convert(event.locationInWindow, from: nil))
        gesture = nil
        switch finished {
        case .drawing(let live):
            // Lift-off reports zero pressure, so only its position and time are used.
            live.add(point, pressure: nil, time: event.timestamp, stillness: Float(2.5 / viewScale))
            model.penMonitor.feel(0, at: nil)
            if live.isLine { model.commit(live.stroke()) } else { model.write(live.stroke(), unit: Float(1 / viewScale)) }
        case .erasing:
            let ids = erasing
            erasing = []
            erasable = []
            model.erase(ids)
        case .lasso(let points):
            finishLasso(points, adding: event.modifierFlags.contains(.shift))
        case .moving, .scaling:
            let applied = transform
            transform = .identity
            model.transformSelection(applied)
        case .shaping(let shape):
            // A tap isn't a shape.
            if simd_distance(shape.from, shape.to) * Float(viewScale) > 5 {
                if model.shape == .graph { model.commitGraph(from: shape.from, to: shape.to) }
                else { model.commit(shapeStrokes(shape), name: "Draw \(model.shape.title.capitalized)") }
            }
        case .panning:
            refreshCursor()
        }
        hasNewInk = true
        setNeedsFrame()
    }

    /// Drops whatever the pen is doing, without committing it.
    func cancelGesture() {
        guard gesture != nil else { return }
        gesture = nil
        shapeCache = nil
        erasing = []
        erasable = []
        transform = .identity
        refreshCursor()
        setNeedsFrame()
    }

    private func straightenIfHeld() {
        guard case .drawing(let live) = gesture, live.shouldStraighten(now: ProcessInfo.processInfo.systemUptime) else { return }
        live.isLine = true
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        setNeedsFrame()
    }

    private func eraseAlong(from a: SIMD2<Float>, to b: SIMD2<Float>) {
        let radius = model.pen.eraserRadius, reach = CGFloat(radius) + 1
        let swept = CGRect(x: CGFloat(min(a.x, b.x)), y: CGFloat(min(a.y, b.y)), width: CGFloat(abs(a.x - b.x)), height: CGFloat(abs(a.y - b.y)))
            .insetBy(dx: -reach, dy: -reach)
        for i in erasable.indices where erasable[i].bounds.intersects(swept) {
            let stroke = erasable[i].stroke
            if !erasing.contains(stroke.id), stroke.geometry.touches(from: a, to: b, radius: radius) { erasing.insert(stroke.id) }
        }
    }

    // MARK: Selecting

    private func beginSelecting(at viewPoint: CGPoint, point: SIMD2<Float>, event: NSEvent) {
        if let box = selectionBox, !model.selectionIsLocked {
            let rect = toView(box).insetBy(dx: -8, dy: -8)
            let points = corners(of: rect)
            if let i = points.firstIndex(where: { hypot($0.x - viewPoint.x, $0.y - viewPoint.y) < 14 }) {
                let c = corners(of: box).map { SIMD2(Float($0.x), Float($0.y)) }
                gesture = .scaling(anchor: c[(i + 2) % 4], from: c[i])
                return
            }
            if rect.contains(viewPoint), !event.modifierFlags.contains(.shift) {
                gesture = .moving(from: point)
                return
            }
        }
        gesture = .lasso([point])
    }

    private func finishLasso(_ points: [SIMD2<Float>], adding: Bool) {
        if points.count < 4 {
            // A tap: pick the stroke under the pen.
            let reach = Float(9 / viewScale), rows = shownRows
            var best: (id: UUID, clip: UUID, distance: Float)?
            for clip in model.activeBoard.clips {
                for stroke in clip.strokes where stroke.bounds.insetBy(dx: -CGFloat(reach), dy: -CGFloat(reach))
                    .contains(CGPoint(x: CGFloat(points[0].x), y: CGFloat(points[0].y))) && isShown(stroke, in: rows)
                {
                    let d = stroke.geometry.distance(to: points[0])
                    if d < reach, d < best?.distance ?? .infinity { best = (stroke.id, clip.id, d) }
                }
            }
            if let best {
                model.select([best.id], adding: adding)
                return
            }
            // Then the topmost picture. A locked one is paper: tapping it is tapping beside the ink, unless
            // there was nothing to let go of.
            let p = CGPoint(x: CGFloat(points[0].x), y: CGFloat(points[0].y))
            let picture = shownPictures.last { $0.frame.contains(p) }
            if let picture, !picture.isLocked || (!adding && model.selection.isEmpty) {
                model.select([picture.id], adding: adding)
            } else if !adding {
                model.clearSelection()
            }
            return
        }
        let rows = shownRows
        let hits = model.activeBoard.clips.flatMap(\.strokes).filter { isShown($0, in: rows) && $0.geometry.fraction(inside: points) >= 0.5 }
        let ids = hits.map(\.id) + shownPictures.filter { !$0.isLocked && $0.isInside(points) }.map(\.id)
        if ids.isEmpty && !adding { model.clearSelection() } else { model.select(Set(ids), adding: adding) }
    }

    func nudgeSelection(dx: Float, dy: Float) {
        model.transformSelection(InkTransform(offset: SIMD2(dx, dy)), coalescing: "nudge")
    }

    // MARK: Edit menu

    @objc func copy(_ sender: Any?) { model.copySelection() }
    @objc func cut(_ sender: Any?) {
        model.copySelection()
        model.deleteSelection()
    }
    @objc func paste(_ sender: Any?) { model.paste() }
    @objc func delete(_ sender: Any?) { model.deleteSelection() }
    @objc func duplicateInk(_ sender: Any?) { model.duplicateSelection() }
    override func selectAll(_ sender: Any?) {
        let rows = shownRows
        model.selectAll(where: { isShown($0, in: rows) }, pictures: shownPictures)
    }
}

// MARK: Dropping pictures and PDFs

extension CanvasView {
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { EditorModel.hasPictures(sender.draggingPasteboard) ? .copy : [] }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        window?.makeKeyAndOrderFront(nil)
        return drop(sender.draggingPasteboard, at: convert(sender.draggingLocation, from: nil))
    }

    func drop(_ board: NSPasteboard, at viewPoint: CGPoint) -> Bool {
        let p = toCanvas(viewPoint)
        return model.addPictures(from: board, at: CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)))
    }
}

extension CanvasView: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(copy(_:)), #selector(cut(_:)), #selector(delete(_:)), #selector(duplicateInk(_:)):
            !model.selection.isEmpty
        case #selector(paste(_:)): model.canPaste
        default: true
        }
    }
}

private extension CAShapeLayer {
    func show(_ new: CGPath?) { if path != new { path = new } }
    func tint(_ new: CGColor) { if strokeColor != new { strokeColor = new } }
}
