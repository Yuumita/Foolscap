import CoreGraphics
import Foundation
import Metal
import simd

/// A rectangle of a picture that is ready to be put on screen.
public struct PictureQuad {
    /// nil draws the plain colour.
    var texture: MTLTexture?
    /// Left, top, right and bottom in pixels.
    var rect: SIMD4<Float>
    /// The same in the texture, from 0 to 1.
    var part: SIMD4<Float>
    var tint: SIMD4<Float>
}

/// Turns pictures and PDF pages into textures: only the parts on screen, only as sharp as the zoom asks
/// for, and never while the canvas waits. Until a part is ready, a version made for another zoom stands
/// in, or blank paper. Use it on the main thread. The work itself happens elsewhere.
public final class PictureTiles {
    private struct Page: Hashable {
        var file: String
        var page: Int
        var isOpaque: Bool
    }
    private struct Spot: Hashable {
        var column: Int
        var row: Int
    }
    private struct Key: Hashable {
        var page: Page
        /// How many pixels the longer side of the whole picture has.
        var side: Int
        var spot: Spot
    }
    private final class Tile {
        let texture: MTLTexture
        /// The part of the picture it stands for, and where that lies in the texture, both from 0 to 1.
        let part: CGRect, inside: CGRect
        var lastUsed = 0
        var bytes: Int { texture.width * texture.height * 4 }

        init(texture: MTLTexture, part: CGRect, inside: CGRect) {
            self.texture = texture
            self.part = part
            self.inside = inside
        }
    }

    /// One picture as it lies on the screen, in pixels.
    private struct Placed {
        var picture: PlacedPicture
        var page: Page
        var frame: CGRect
        var side: Int
    }

    private let device: MTLDevice
    /// Called on the main thread when more is ready.
    public var changed: () -> Void = {}
    /// Goes up when more is ready.
    public private(set) var generation = 0

    private var tiles: [Page: [Int: [Spot: Tile]]] = [:]
    private var bytes = 0
    private var round = 0
    /// More than fits on any screen several times over. What was seen last is kept.
    static let mostBytes = 256 << 20
    static let tileSize = 2048

    public init(device: MTLDevice) { self.device = device }

    #if DEBUG
    public var bytesForTesting: Int { bytes }
    public var countForTesting: Int { tiles.values.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } } }
    #endif

    // MARK: What is on screen

    /// - Parameter size: of the screen, in pixels.
    public func quads(for pictures: [PlacedPicture], viewport: Viewport, size: CGSize) -> [PictureQuad] {
        round += 1
        let screen = CGRect(origin: .zero, size: size), placement = InkTransform(scale: viewport.scale, offset: viewport.offset)
        // The next bit in either direction gets ready too, so that scrolling finds it there.
        let near = screen.insetBy(dx: 0, dy: -size.height * 0.6)
        var quads: [PictureQuad] = [], missing: [(Key, PlacedPicture)] = [], later: [(Key, PlacedPicture)] = []
        for picture in pictures {
            let frame = placement.apply(picture.frame)
            guard frame.intersects(near), frame.width >= 1, frame.height >= 1 else { continue }
            let placed = Placed(picture: picture, page: Page(file: picture.file.id, page: picture.page, isOpaque: picture.isOpaque), frame: frame,
                                side: Self.side(for: max(frame.width, frame.height), detail: picture.detail))
            if frame.intersects(screen) { missing += show(placed, on: screen, &quads) }
            for spot in spots(of: placed, side: placed.side, in: near) where tiles[placed.page]?[placed.side]?[spot] == nil {
                later.append((Key(page: placed.page, side: placed.side, spot: spot), picture))
            }
        }
        let known = Set(missing.map(\.0))
        order(missing + later.filter { !known.contains($0.0) })
        tidy()
        return quads
    }

    /// Lets go of pictures that have been deleted.
    public func keepOnly(_ pictures: [PlacedPicture]) {
        let pages = Set(pictures.map { Page(file: $0.file.id, page: $0.page, isOpaque: $0.isOpaque) })
        for (page, sizes) in tiles where !pages.contains(page) {
            bytes -= sizes.values.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.bytes } }
            tiles[page] = nil
        }
    }

    /// Whether everything on screen is as sharp as it should be.
    public var isReady: Bool { lock.withLock { wanted.isEmpty && underway.isEmpty } }

    /// Sizes go up in steps of about 1.4, so that zooming doesn't make everything anew all the time.
    /// Never less than what is shown, and never more than an image has.
    static func side(for shown: CGFloat, detail: Int) -> Int {
        let steps = max(0, (2 * log2(max(shown, 1) / 256) - 0.02).rounded(.up))
        let side = min(32_768, Int((256 * pow(2, steps / 2)).rounded()))
        return detail > 0 ? min(side, detail) : side
    }

    /// The whole picture in pixels, when its longer side has `side` of them.
    private static func pixels(_ size: CGSize, side: Int) -> CGSize {
        let scale = CGFloat(side) / max(size.width, size.height)
        return CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    }

    private func spots(of placed: Placed, side: Int, in area: CGRect) -> [Spot] {
        let whole = Self.pixels(placed.picture.frame.size, side: side), tile = CGFloat(Self.tileSize)
        let seen = placed.frame.intersection(area)
        guard !seen.isNull, seen.width > 0, seen.height > 0 else { return [] }
        func range(_ from: CGFloat, _ to: CGFloat, _ start: CGFloat, _ length: CGFloat, _ pixels: CGFloat) -> ClosedRange<Int> {
            let last = Int((pixels / tile).rounded(.up)) - 1
            let first = max(0, min(last, Int((from - start) / length * pixels / tile)))
            return first...max(first, min(last, Int(((to - start) / length * pixels / tile).rounded(.up)) - 1))
        }
        let columns = range(seen.minX, seen.maxX, placed.frame.minX, placed.frame.width, whole.width)
        let rows = range(seen.minY, seen.maxY, placed.frame.minY, placed.frame.height, whole.height)
        return rows.flatMap { row in columns.map { Spot(column: $0, row: row) } }
    }

    /// Adds what there is of a picture. Returns what is missing.
    private func show(_ placed: Placed, on screen: CGRect, _ quads: inout [PictureQuad]) -> [(Key, PlacedPicture)] {
        let sizes = tiles[placed.page] ?? [:]
        let wanted = spots(of: placed, side: placed.side, in: screen)
        let ready = sizes[placed.side] ?? [:]
        let missing = wanted.filter { ready[$0] == nil }
        func add(_ tile: Tile) {
            tile.lastUsed = round
            let f = placed.frame, p = tile.part, t = tile.inside
            quads.append(PictureQuad(
                texture: tile.texture,
                rect: SIMD4(Float(f.minX + p.minX * f.width), Float(f.minY + p.minY * f.height), Float(f.minX + p.maxX * f.width), Float(f.minY + p.maxY * f.height)),
                part: SIMD4(Float(t.minX), Float(t.minY), Float(t.maxX), Float(t.maxY)), tint: SIMD4(1, 1, 1, 1)))
        }
        if placed.picture.file.kind == .pdf && placed.picture.isOpaque {
            // A white page on white paper would have no edge.
            let f = placed.frame.insetBy(dx: -1, dy: -1)
            quads.append(PictureQuad(texture: nil, rect: SIMD4(Float(f.minX), Float(f.minY), Float(f.maxX), Float(f.maxY)), part: .zero, tint: SIMD4(0, 0, 0, 0.22)))
        }
        if !missing.isEmpty {
            // The closest other size that covers everything on screen.
            let other = sizes.filter { $0.key != placed.side }.sorted { abs(log2(Double($0.key) / Double(placed.side))) < abs(log2(Double($1.key) / Double(placed.side))) }
                .lazy.map { side, tiles in self.spots(of: placed, side: side, in: screen).map { tiles[$0] } }.first { !$0.contains { $0 == nil } }
            if let other {
                other.forEach { add($0!) }
                // With nothing shining through, whatever is ready can go on top. Otherwise it would show twice.
                if !placed.picture.isOpaque { return missing.map { (Key(page: placed.page, side: placed.side, spot: $0), placed.picture) } }
            } else {
                let f = placed.frame, isPaper = placed.picture.file.kind == .pdf && placed.picture.isOpaque
                quads.append(PictureQuad(texture: nil, rect: SIMD4(Float(f.minX), Float(f.minY), Float(f.maxX), Float(f.maxY)), part: .zero,
                                         tint: isPaper ? SIMD4(1, 1, 1, 1) : SIMD4(0.06, 0.06, 0.06, 0.12)))
            }
        }
        for spot in wanted { ready[spot].map(add) }
        return missing.map { (Key(page: placed.page, side: placed.side, spot: $0), placed.picture) }
    }

    /// Lets go of what hasn't been seen for longest.
    private func tidy() {
        guard bytes > Self.mostBytes else { return }
        var all: [(Page, Int, Spot, Tile)] = []
        for (page, sizes) in tiles { for (side, spots) in sizes { for (spot, tile) in spots where tile.lastUsed < round { all.append((page, side, spot, tile)) } } }
        for (page, side, spot, tile) in all.sorted(by: { $0.3.lastUsed < $1.3.lastUsed }) {
            guard bytes > Self.mostBytes * 3 / 4 else { break }
            tiles[page]?[side]?[spot] = nil
            if tiles[page]?[side]?.isEmpty == true { tiles[page]?[side] = nil }
            if tiles[page]?.isEmpty == true { tiles[page] = nil }
            bytes -= tile.bytes
        }
    }

    // MARK: Making more, in the background

    private let queue = DispatchQueue(label: "pictures", qos: .userInitiated)
    private let lock = NSLock()
    private var wanted: [(Key, PlacedPicture)] = []
    /// Being made, or made and on the way to the main thread.
    private var underway: Set<Key> = []
    /// Can't be drawn, so there is no use in trying again.
    private var hopeless: Set<Key> = []
    private var isWorking = false

    /// Replaces what was asked for before: when you have scrolled on, that isn't needed any more.
    private func order(_ keys: [(Key, PlacedPicture)]) {
        let start = lock.withLock {
            wanted = keys.filter { !underway.contains($0.0) && !hopeless.contains($0.0) }
            defer { if !wanted.isEmpty { isWorking = true } }
            return !isWorking && !wanted.isEmpty
        }
        if start { queue.async { [weak self] in self?.work() } }
    }

    private func work() {
        var last: PictureFile?
        while true {
            let next: (Key, PlacedPicture)? = lock.withLock {
                guard !wanted.isEmpty else {
                    isWorking = false
                    return nil
                }
                let next = wanted.removeFirst()
                underway.insert(next.0)
                return next
            }
            if last !== next?.1.file { last?.forgetDecoded() }
            guard let (key, picture) = next else { return }
            last = picture.file
            let tile = autoreleasepool { make(key, of: picture) }
            DispatchQueue.main.async { [weak self] in self?.keep(tile, as: key) }
        }
    }

    private func keep(_ tile: Tile?, as key: Key) {
        lock.withLock {
            underway.remove(key)
            if tile == nil { hopeless.insert(key) }
        }
        guard let tile else { return }
        tile.lastUsed = round
        if let old = tiles[key.page]?[key.side]?[key.spot] { bytes -= old.bytes }
        tiles[key.page, default: [:]][key.side, default: [:]][key.spot] = tile
        bytes += tile.bytes
        generation += 1
        changed()
    }

    private func make(_ key: Key, of picture: PlacedPicture) -> Tile? {
        let whole = Self.pixels(picture.frame.size, side: key.side), step = CGFloat(Self.tileSize)
        let all = CGRect(origin: .zero, size: whole)
        let own = CGRect(x: CGFloat(key.spot.column) * step, y: CGFloat(key.spot.row) * step, width: step, height: step).intersection(all)
        guard !own.isNull, own.width >= 1, own.height >= 1 else { return nil }
        // One pixel of the neighbours, so that no seam shows between them.
        let area = own.insetBy(dx: -1, dy: -1).intersection(all)
        let w = Int(area.width), h = Int(area.height)
        guard let context = CGContext.ink(width: w, height: h) else { return nil }
        // Rows count from the top, but the context's axis points up.
        context.translateBy(x: -area.minX, y: -(whole.height - area.maxY))
        picture.file.draw(page: picture.page, onPaper: picture.isOpaque, in: all, side: key.side, into: context)

        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: InkRenderer.pixelFormat, width: w, height: h, mipmapped: false)
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let pixels = context.data, let texture = device.makeTexture(descriptor: d) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: pixels, bytesPerRow: w * 4)
        func unit(_ r: CGRect, in whole: CGRect) -> CGRect {
            CGRect(x: (r.minX - whole.minX) / whole.width, y: (r.minY - whole.minY) / whole.height, width: r.width / whole.width, height: r.height / whole.height)
        }
        return Tile(texture: texture, part: unit(own, in: all), inside: unit(own, in: area))
    }
}
