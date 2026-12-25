import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

public enum PictureError: LocalizedError {
    case unreadable
    case needsPassword

    public var errorDescription: String? {
        switch self {
        case .unreadable: "It isn't a picture or PDF that can be read."
        case .needsPassword: "It is protected with a password. Save a copy without one in Preview first."
        }
    }
}

/// A picture or PDF exactly as it was added. Every copy on the canvas, every page of a PDF and every
/// step of undo share the same one, so it is held and saved only once. Never changes.
public final class PictureFile: Equatable {
    public enum Kind: String, Codable { case image, pdf }

    /// Follows from the content, so adding the same file twice doesn't store it twice.
    public let id: String
    public let kind: Kind
    public let data: Data

    // Reading and drawing can come from several threads, but only one at a time.
    private let lock = NSLock()
    private var openedDocument: PDFDocument?
    private var openedSource: CGImageSource?
    private var decoded: (side: Int, image: CGImage)?

    /// From a sketch that has been saved. Nothing is read until it is drawn.
    init(id: String, kind: Kind, data: Data) {
        self.id = id
        self.kind = kind
        self.data = data
    }

    /// From outside.
    public convenience init(reading data: Data) throws {
        var data = data, kind = Kind.pdf
        if data.prefix(1024).range(of: Data("%PDF".utf8)) != nil {
            guard let document = PDFDocument(data: data), document.pageCount > 0 || document.isLocked else { throw PictureError.unreadable }
            guard !document.isLocked || document.unlock(withPassword: "") else { throw PictureError.needsPassword }
        } else {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
                let type = CGImageSourceGetType(source) as String?, Self.pixelSize(of: source) != nil
            else { throw PictureError.unreadable }
            kind = .image
            // Formats that don't compress would make sketches needlessly large.
            if ![UTType.png, .jpeg, .heic, .heif, .gif, .webP].map(\.identifier).contains(type), let smaller = Self.png(of: source) { data = smaller }
        }
        self.init(id: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), kind: kind, data: data)
    }

    public static func == (a: PictureFile, b: PictureFile) -> Bool { a === b || a.id == b.id }

    private static func png(of source: CGImageSource) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImageFromSource(destination, source, 0, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Width and height the right way up, and pixels per inch.
    private static func pixelSize(of source: CGImageSource) -> (size: CGSize, density: CGFloat)? {
        guard let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let w = info[kCGImagePropertyPixelWidth] as? CGFloat, let h = info[kCGImagePropertyPixelHeight] as? CGFloat, w >= 1, h >= 1
        else { return nil }
        let isTurned = (info[kCGImagePropertyOrientation] as? Int ?? 1) > 4
        let density = info[kCGImagePropertyDPIWidth] as? CGFloat ?? 72
        return (isTurned ? CGSize(width: h, height: w) : CGSize(width: w, height: h), density >= 36 ? density : 72)
    }

    // Only while holding the lock.
    private var document: PDFDocument? {
        if openedDocument == nil {
            openedDocument = PDFDocument(data: data)
            if openedDocument?.isLocked == true { openedDocument?.unlock(withPassword: "") }
        }
        return openedDocument
    }
    private var source: CGImageSource? {
        if openedSource == nil { openedSource = CGImageSourceCreateWithData(data as CFData, nil) }
        return openedSource
    }

    // MARK: Putting it on the canvas

    /// Canvas units are 150 to the inch, PDF points 72.
    static let unitsPerPoint: CGFloat = 150.0 / 72
    /// How large a point is at 100%, in canvas units.
    static let unitsPerScreenPoint: CGFloat = 1 / 0.6

    /// Every page, or the one image, in its natural size with its corner at zero.
    /// - Parameter onPaper: whether PDF pages are white, or only what is drawn on them.
    public func pictures(onPaper: Bool = true) -> [PlacedPicture] {
        lock.lock()
        defer { lock.unlock() }
        switch kind {
        case .pdf:
            guard let document else { return [] }
            return (0..<document.pageCount).compactMap { i in
                guard let size = document.page(at: i).map(Self.size), size.width >= 1, size.height >= 1 else { return nil }
                return PlacedPicture(file: self, page: i, frame: CGRect(x: 0, y: 0, width: size.width * Self.unitsPerPoint, height: size.height * Self.unitsPerPoint),
                               detail: 0, isOpaque: onPaper)
            }
        case .image:
            guard let source, let (size, density) = Self.pixelSize(of: source) else { return [] }
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let scale = 72 / density * Self.unitsPerScreenPoint
            return [PlacedPicture(file: self, page: 0, frame: CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale),
                            detail: Int(max(size.width, size.height)), isOpaque: info?[kCGImagePropertyHasAlpha] as? Bool != true)]
        }
    }

    /// Size of a PDF page as you see it, in points.
    private static func size(of page: PDFPage) -> CGSize {
        let box = page.bounds(for: .cropBox).size
        return page.rotation % 180 == 0 ? box : CGSize(width: box.height, height: box.width)
    }

    // MARK: Drawing

    /// Draws a page, or the image, into `rect`. The context's vertical axis points up.
    /// - Parameter side: how many pixels the longer side takes up. Images are read no larger than that.
    func draw(page index: Int, onPaper: Bool, in rect: CGRect, side: Int, into context: CGContext) {
        lock.lock()
        defer { lock.unlock() }
        context.saveGState()
        defer { context.restoreGState() }
        switch kind {
        case .pdf:
            if onPaper {
                context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
                context.fill(rect)
            }
            guard let document, index < document.pageCount, let page = document.page(at: index) else { return }
            let size = Self.size(of: page)
            guard size.width > 0, size.height > 0 else { return }
            context.clip(to: rect)
            context.translateBy(x: rect.minX, y: rect.minY)
            context.scaleBy(x: rect.width / size.width, y: rect.height / size.height)
            // Unlike Core Graphics on its own, this includes notes and filled-in forms.
            page.draw(with: .cropBox, to: context)
        case .image:
            guard let image = image(side: side) else { return }
            context.interpolationQuality = .high
            context.draw(image, in: rect)
        }
    }

    /// The image, the right way up, with a longer side of at most `side` pixels.
    private func image(side: Int) -> CGImage? {
        if let decoded, decoded.side == side { return decoded.image }
        guard let source else { return nil }
        let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side, kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
        decoded = image.map { (side, $0) }
        return image
    }

    /// Unpacked images are large. Call it when no more parts of one are going to be drawn.
    func forgetDecoded() {
        lock.lock()
        decoded = nil
        lock.unlock()
    }

    /// For putting into a PDF: with no more detail than can be seen there, and packed as a photo if it is one.
    func imageForPDF(side: Int) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        guard kind == .image, let source, let (size, _) = Self.pixelSize(of: source) else { return nil }
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let type = CGImageSourceGetType(source) as String?, native = Int(max(size.width, size.height))
        let isPhoto = type != UTType.png.identifier && type != UTType.gif.identifier && info?[kCGImagePropertyHasAlpha] as? Bool != true
        // A photo that needs no change goes in as it is.
        if type == UTType.jpeg.identifier, native <= side, (info?[kCGImagePropertyOrientation] as? Int ?? 1) == 1,
            let provider = CGDataProvider(data: data as CFData),
            let image = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) { return image }
        let image = image(side: min(side, native))
        decoded = nil
        guard isPhoto, let image else { return image }
        let packed = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(packed, UTType.jpeg.identifier as CFString, 1, nil) else { return image }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(destination), let provider = CGDataProvider(data: packed) else { return image }
        return CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) ?? image
    }
}

/// A picture, or one page of a PDF, on the canvas. Ink always lies on top.
public struct PlacedPicture: Equatable, Identifiable {
    public let id: UUID
    public let file: PictureFile
    /// Counted from 0.
    public let page: Int
    public var frame: CGRect
    /// The longer side in pixels. 0 for PDF, which is sharp at any size.
    public let detail: Int
    /// Whether nothing shows through. A PDF page is then drawn on white.
    public let isOpaque: Bool
    /// Part of the paper: can't be moved or deleted by accident.
    public var isLocked: Bool

    init(id: UUID = UUID(), file: PictureFile, page: Int, frame: CGRect, detail: Int, isOpaque: Bool, isLocked: Bool = false) {
        self.id = id
        self.file = file
        self.page = page
        self.frame = frame
        self.detail = detail
        self.isOpaque = isOpaque
        self.isLocked = isLocked
    }

    /// The same picture somewhere else, on its own.
    public func copy() -> PlacedPicture {
        PlacedPicture(file: file, page: page, frame: frame, detail: detail, isOpaque: isOpaque, isLocked: isLocked)
    }

    /// Uses the file that is already in the sketch, if it is the same one, rather than holding it twice.
    public func sharingFile(with others: [PlacedPicture]) -> PlacedPicture {
        guard let known = others.first(where: { $0.file == file })?.file, known !== file else { return self }
        return PlacedPicture(id: id, file: known, page: page, frame: frame, detail: detail, isOpaque: isOpaque, isLocked: isLocked)
    }

    /// Whether a line drawn around it takes in the whole picture.
    public func isInside(_ loop: [SIMD2<Float>]) -> Bool {
        [(frame.minX, frame.minY), (frame.maxX, frame.minY), (frame.minX, frame.maxY), (frame.maxX, frame.maxY), (frame.midX, frame.midY)]
            .allSatisfy { x, y in
                var inside = false
                var last = loop.last ?? .zero
                for point in loop {
                    let (a, b) = (CGFloat(point.y), CGFloat(last.y))
                    if (a > y) != (b > y), x < (CGFloat(last.x) - CGFloat(point.x)) * (y - a) / (b - a) + CGFloat(point.x) { inside.toggle() }
                    last = point
                }
                return inside
            }
    }

    /// Draws it where it belongs. The context's vertical axis points down, as on the canvas.
    func draw(side: Int, into context: CGContext) {
        context.saveGState()
        context.translateBy(x: frame.minX, y: frame.maxY)
        context.scaleBy(x: 1, y: -1)
        file.draw(page: page, onPaper: isOpaque, in: CGRect(origin: .zero, size: frame.size), side: side, into: context)
        context.restoreGState()
    }

    /// A small version for overviews, kept for a while.
    func preview(side: Int) -> CGImage? {
        // In steps, so that slightly different sizes share one.
        var step = 128
        while step < side, step < 2048 { step *= 2 }
        if detail > 0 { step = min(step, detail) }
        let key = "\(file.id) \(page) \(isOpaque) \(step)" as NSString
        if let known = Self.previews.object(forKey: key) { return known }
        let longest = max(frame.width, frame.height)
        guard longest > 0 else { return nil }
        let w = max(1, Int(frame.width / longest * CGFloat(step))), h = max(1, Int(frame.height / longest * CGFloat(step)))
        guard let context = CGContext.ink(width: w, height: h) else { return nil }
        file.draw(page: page, onPaper: isOpaque, in: CGRect(x: 0, y: 0, width: w, height: h), side: step, into: context)
        file.forgetDecoded()
        guard let image = context.makeImage() else { return nil }
        Self.previews.setObject(image, forKey: key, cost: w * h * 4)
        return image
    }

    private static let previews: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 48 << 20
        return cache
    }()
}

extension CGContext {
    /// Laid out like the textures that ink is drawn into.
    static func ink(width: Int, height: Int, data: UnsafeMutableRawPointer? = nil) -> CGContext? {
        CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
    }
}

// MARK: Saving

extension CodingUserInfoKey {
    /// The files that pictures refer to, by their ids.
    static let pictureFiles = CodingUserInfoKey(rawValue: "pictureFiles")!
}

extension PlacedPicture: Codable {
    private enum Key: CodingKey { case id, file, page, frame, detail, opaque, locked }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let files = decoder.userInfo[.pictureFiles] as? [String: PictureFile] ?? [:]
        let frame = try c.decode([Double].self, forKey: .frame)
        guard let file = files[try c.decode(String.self, forKey: .file)], frame.count == 4 else { throw ProjectError.damaged }
        // A picture in an odd place can be moved back. A file that doesn't open can't be helped.
        let corner = frame[..<2].map { $0.clamped(to: -Limits.distance...Limits.distance, or: 0) }
        let size = frame[2...].map { $0.clamped(to: 0.01...Limits.distance, or: 100) }
        self.init(id: try c.decode(UUID.self, forKey: .id), file: file, page: max(0, try c.decode(Int.self, forKey: .page)),
                  frame: CGRect(x: corner[0], y: corner[1], width: size[0], height: size[1]),
                  detail: try c.decode(Int.self, forKey: .detail).clamped(to: 0...1_000_000), isOpaque: try c.decode(Bool.self, forKey: .opaque),
                  isLocked: try c.decode(Bool.self, forKey: .locked))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(id, forKey: .id)
        try c.encode(file.id, forKey: .file)
        try c.encode(page, forKey: .page)
        try c.encode([frame.minX, frame.minY, frame.width, frame.height].map(Double.init), forKey: .frame)
        try c.encode(detail, forKey: .detail)
        try c.encode(isOpaque, forKey: .opaque)
        try c.encode(isLocked, forKey: .locked)
    }
}
