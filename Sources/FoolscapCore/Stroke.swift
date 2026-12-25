import CoreGraphics
import Foundation
import simd

/// One raw tablet sample in canvas units. `t` is seconds since the pen touched down.
public struct InkPoint: Equatable {
    public var x: Float
    public var y: Float
    public var p: Float
    public var t: Float

    public init(x: Float, y: Float, p: Float, t: Float) {
        self.x = x
        self.y = y
        self.p = p
        self.t = t
    }

    public var position: SIMD2<Float> { SIMD2(x, y) }
}

public struct InkColor: Codable, Hashable {
    public var r: Float
    public var g: Float
    public var b: Float

    public init(r: Float, g: Float, b: Float) {
        self.r = r
        self.g = g
        self.b = b
    }

    public init(hex: UInt32) {
        self.init(
            r: Float((hex >> 16) & 0xFF) / 255,
            g: Float((hex >> 8) & 0xFF) / 255,
            b: Float(hex & 0xFF) / 255)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        r = try c.decode(Float.self, forKey: .r).clamped(to: 0...1, or: 0)
        g = try c.decode(Float.self, forKey: .g).clamped(to: 0...1, or: 0)
        b = try c.decode(Float.self, forKey: .b).clamped(to: 0...1, or: 0)
    }

    /// Perceived brightness, 0...1.
    public var brightness: Float { 0.299 * r + 0.587 * g + 0.114 * b }

    /// White, grey or black, rather than a colour someone chose for its hue.
    public var isNeutral: Bool { max(r, g, b) - min(r, g, b) < 0.2 }

    /// Black on black or white on white.
    public func isLost(on paper: InkColor) -> Bool { isNeutral && abs(brightness - paper.brightness) < 0.3 }

    /// Plain ink that shows up on `paper`: the strongest black, white or grey in `colors`, or else a standard one.
    public static func neutral(on paper: InkColor, from colors: [InkColor] = []) -> InkColor {
        func contrast(_ color: InkColor) -> Float { abs(color.brightness - paper.brightness) }
        let own = colors.filter { $0.isNeutral && contrast($0) > 0.5 }.max { contrast($0) < contrast($1) }
        return own ?? (paper.brightness < 0.5 ? InkColor(hex: 0xFFFFFF) : InkColor(hex: 0x15171A))
    }

    /// A version that reads well on white paper: white becomes black, pale colours get deeper.
    public var forWhitePaper: InkColor {
        let spread = max(r, g, b) - min(r, g, b)
        if spread < 0.12 && brightness > 0.6 { return InkColor(r: 0.08, g: 0.08, b: 0.1) }
        guard brightness > 0.5 else { return self }
        let k = 0.5 / brightness
        return InkColor(r: r * k, g: g * k, b: b * k)
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1)
    }
}

public enum StrokeKind: String, Codable {
    case pen
    /// Translucent, constant width, always composited underneath pen ink.
    case highlighter
}

public enum Nib: String, Codable, CaseIterable, Identifiable {
    case round
    /// A broad nib held at an angle: thick one way, thin the other.
    case calligraphy

    public var id: String { rawValue }
}

public enum LineStyle: String, Codable, CaseIterable, Identifiable {
    case solid, dashed, dotted

    public var id: String { rawValue }
}

/// An immutable pen stroke. Edits create a new stroke with a new id, so an id always
/// identifies exact content. That makes undo snapshots, caches and "needs re-export" checks trivial.
public final class Stroke: Codable, Identifiable {
    public let id: UUID
    public let kind: StrokeKind
    public let points: [InkPoint]
    public let color: InkColor
    /// Nominal width in canvas units at medium pressure.
    public let width: Float
    /// Jitter smoothing window in seconds. 0 keeps the raw input.
    public let smoothing: Float
    /// 0 = constant width, 1 = full pressure response.
    public let pressureResponse: Float
    public let nib: Nib
    public let lineStyle: LineStyle

    /// Whether the points say when they were drawn. Clips need that to play. Sketches do without: their
    /// points are smoothed for good when the pen lifts, and `t` is 0.
    public let isTimed: Bool
    /// In a clip: there from the first frame, instead of drawing itself when its turn comes.
    public let isFixed: Bool
    private let lock = NSLock()
    private var cachedGeometry: StrokeGeometry?
    private var cachedClock: StrokeClock?

    public init(
        id: UUID = UUID(), kind: StrokeKind = .pen, points: [InkPoint], color: InkColor,
        width: Float, smoothing: Float = 0.02, pressureResponse: Float = 0.6,
        nib: Nib = .round, lineStyle: LineStyle = .solid, isTimed: Bool = true, isFixed: Bool = false
    ) {
        self.isTimed = isTimed
        self.isFixed = isFixed
        self.id = id
        self.kind = kind
        self.points = points
        self.color = color
        self.width = width
        self.smoothing = smoothing
        self.pressureResponse = pressureResponse
        self.nib = nib
        self.lineStyle = lineStyle
    }

    public var opacity: Float { kind == .highlighter ? 0.38 : 1 }

    public var geometry: StrokeGeometry {
        lock.lock()
        defer { lock.unlock() }
        if let cachedGeometry { return cachedGeometry }
        let built = StrokeGeometry(stroke: self)
        cachedGeometry = built
        return built
    }

    public var clock: StrokeClock {
        lock.lock()
        defer { lock.unlock() }
        if let cachedClock { return cachedClock }
        let built = StrokeClock(stroke: self)
        cachedClock = built
        return built
    }

    public var bounds: CGRect { geometry.bounds }

    // MARK: Edits

    private func copy(points: [InkPoint]? = nil, color: InkColor? = nil, width: Float? = nil,
                      lineStyle: LineStyle? = nil, isFixed: Bool? = nil) -> Stroke {
        Stroke(kind: kind, points: points ?? self.points, color: color ?? self.color, width: width ?? self.width,
               smoothing: smoothing, pressureResponse: pressureResponse, nib: nib, lineStyle: lineStyle ?? self.lineStyle,
               isTimed: isTimed, isFixed: isFixed ?? self.isFixed)
    }

    /// The same ink without the memory of how it was written, for sketches.
    public func settled() -> Stroke {
        guard isTimed else { return self }
        let points = StrokeGeometry.settle(points, smoothing: smoothing).map { InkPoint(x: $0.x, y: $0.y, p: $0.p, t: 0) }
        return Stroke(id: id, kind: kind, points: points, color: color, width: width, smoothing: 0,
                      pressureResponse: pressureResponse, nib: nib, lineStyle: lineStyle, isTimed: false, isFixed: isFixed)
    }

    public func recolored(_ color: InkColor) -> Stroke { copy(color: color) }
    /// The same stroke, or a black or white one if it couldn't be seen on `paper`.
    public func visible(on paper: InkColor) -> Stroke { color.isLost(on: paper) ? recolored(.neutral(on: paper)) : self }
    public func resized(width: Float) -> Stroke { copy(width: width) }
    public func restyled(_ style: LineStyle) -> Stroke { copy(lineStyle: style) }
    public func duplicated() -> Stroke { copy() }
    public func fixed(_ isFixed: Bool) -> Stroke { isFixed == self.isFixed ? self : copy(isFixed: isFixed) }

    public func transformed(_ transform: InkTransform) -> Stroke {
        let moved = points.map { point -> InkPoint in
            let q = transform.apply(point.position)
            return InkPoint(x: q.x, y: q.y, p: point.p, t: point.t)
        }
        let stroke = copy(points: moved, width: width * transform.scale)
        if transform.scale == 1 {
            // Only shifted, so its shape needn't be worked out again. Moving pages full of ink relies on this.
            lock.lock()
            stroke.cachedGeometry = cachedGeometry?.shifted(by: transform.offset)
            stroke.cachedClock = cachedClock
            lock.unlock()
        }
        return stroke
    }

    // MARK: Codable (points are packed little-endian Float32s to keep files small)

    private enum CodingKeys: String, CodingKey {
        /// `samples` are x, y, pressure and time, `shape` is the same without the time.
        case id, kind, samples, shape, color, width, smoothing, pressureResponse, nib, lineStyle, fixed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decodeIfPresent(StrokeKind.self, forKey: .kind) ?? .pen
        color = try c.decode(InkColor.self, forKey: .color)
        width = try c.decode(Float.self, forKey: .width).clamped(to: Limits.strokeWidth, or: 7)
        smoothing = try (c.decodeIfPresent(Float.self, forKey: .smoothing) ?? 0.02).clamped(to: 0...1, or: 0.02)
        pressureResponse = try (c.decodeIfPresent(Float.self, forKey: .pressureResponse) ?? 0.6).clamped(to: 0...1, or: 0.6)
        nib = try c.decodeIfPresent(Nib.self, forKey: .nib) ?? .round
        lineStyle = try c.decodeIfPresent(LineStyle.self, forKey: .lineStyle) ?? .solid
        isFixed = try c.decodeIfPresent(Bool.self, forKey: .fixed) ?? false

        isTimed = !c.contains(.shape)
        let key = isTimed ? CodingKeys.samples : .shape, n = isTimed ? 4 : 3
        let data = try c.decode(Data.self, forKey: key)
        guard !data.isEmpty, data.count % (n * 4) == 0 else {
            throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "Stroke points have an invalid length")
        }
        let floats: [Float] = data.withUnsafeBytes { raw in
            (0..<data.count / 4).map {
                Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self)))
            }
        }
        // An impossible point is left out. It is no reason to refuse the whole file.
        let readable = stride(from: 0, to: floats.count, by: n).compactMap { i -> InkPoint? in
            let edge = Float(Limits.distance)
            guard floats[i..<i + n].allSatisfy(\.isFinite), abs(floats[i]) <= edge, abs(floats[i + 1]) <= edge else { return nil }
            return InkPoint(x: floats[i], y: floats[i + 1], p: floats[i + 2].clamped(to: Limits.pressure),
                            t: n == 4 ? floats[i + 3].clamped(to: Limits.strokeTime) : 0)
        }
        points = readable.isEmpty ? [InkPoint(x: 0, y: 0, p: 0, t: 0)] : readable
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(color, forKey: .color)
        try c.encode(width, forKey: .width)
        try c.encode(smoothing, forKey: .smoothing)
        try c.encode(pressureResponse, forKey: .pressureResponse)
        if nib != .round { try c.encode(nib, forKey: .nib) }
        if lineStyle != .solid { try c.encode(lineStyle, forKey: .lineStyle) }
        if isFixed { try c.encode(true, forKey: .fixed) }
        var data = Data(capacity: points.count * (isTimed ? 16 : 12))
        func put(_ value: Float) { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        for point in points {
            put(point.x)
            put(point.y)
            put(point.p)
            if isTimed { put(point.t) }
        }
        try c.encode(data, forKey: isTimed ? .samples : .shape)
    }
}

/// Uniform scale followed by a translation, in canvas units.
public struct InkTransform: Equatable {
    public var scale: Float
    public var offset: SIMD2<Float>

    public init(scale: Float = 1, offset: SIMD2<Float> = .zero) {
        self.scale = scale
        self.offset = offset
    }

    public static let identity = InkTransform()

    /// Scale about a fixed anchor point.
    public static func scaling(_ scale: Float, about anchor: SIMD2<Float>) -> InkTransform {
        InkTransform(scale: scale, offset: anchor * (1 - scale))
    }

    public func apply(_ p: SIMD2<Float>) -> SIMD2<Float> { p * scale + offset }

    public func apply(_ rect: CGRect) -> CGRect {
        let s = CGFloat(scale)
        return CGRect(x: rect.minX * s + CGFloat(offset.x), y: rect.minY * s + CGFloat(offset.y),
                      width: rect.width * s, height: rect.height * s)
    }
}
