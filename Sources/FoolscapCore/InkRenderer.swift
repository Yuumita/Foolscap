import CoreGraphics
import Foundation
import Metal
import simd

public enum InkError: LocalizedError {
    case noGPU
    case outOfMemory
    case gpu(String)

    public var errorDescription: String? {
        switch self {
        case .noGPU: "This Mac has no compatible graphics processor (Apple silicon is required)."
        case .outOfMemory: "There isn't enough graphics memory for a picture of this size."
        case .gpu(let message): "The graphics processor reported a problem: \(message)"
        }
    }
}

/// One stroke, or part of one, to put on screen.
public struct InkItem {
    public var stroke: Stroke
    public var alpha: Float
    public var reveal: Reveal?
    public var transform: InkTransform

    public init(_ stroke: Stroke, alpha: Float = 1, reveal: Reveal? = nil, transform: InkTransform = .identity) {
        self.stroke = stroke
        self.alpha = alpha
        self.reveal = reveal
        self.transform = transform
    }
}

/// Maps canvas units to pixels.
public struct Viewport: Equatable {
    public var scale: Float
    public var offset: SIMD2<Float>

    public init(scale: Float, offset: SIMD2<Float> = .zero) {
        self.scale = scale
        self.offset = offset
    }
}

public struct BackdropStyle {
    public var surround: InkColor
    public var paper: InkColor
    public var guide: InkColor
    public var guideStrength: Float
    public var guides: Guides
    public var spacing: Float
    /// The video frame, or one page.
    public var frame: SIMD2<Float>
    public var layout: Layout
    /// With pages: the heights between which there is paper, and how much spare paper follows, shown paler.
    public var paperRange: (top: Float, bottom: Float, spare: Float) = (0, 1e9, 0)

    /// A circle around the eraser, in pixels.
    public struct Ring: Equatable {
        public var center: SIMD2<Float>
        public var radius: Float
        public var thickness: Float
        public var color: InkColor
        public var opacity: Float

        public init(center: SIMD2<Float>, radius: Float, thickness: Float, color: InkColor, opacity: Float) {
            self.center = center
            self.radius = radius
            self.thickness = thickness
            self.color = color
            self.opacity = opacity
        }
    }
    public var ring: Ring?

    public enum Layout: Float {
        case frame = 0
        case endless = 1
        /// Pages below one another, all as wide as `frame`.
        case pages = 2
    }

    public init(surround: InkColor, paper: InkColor, guide: InkColor, guideStrength: Float,
                guides: Guides, spacing: Float, frame: SIMD2<Float>, layout: Layout = .frame) {
        self.surround = surround
        self.paper = paper
        self.guide = guide
        self.guideStrength = guideStrength
        self.guides = guides
        self.spacing = spacing
        self.frame = frame
        self.layout = layout
    }
}

/// Draws ink on the GPU. The canvas, the preview, the thumbnails and the exported video all go
/// through this one class, so what you see is what lands in the file.
///
/// Each stroke is a union of analytic capsules accumulated in a coverage buffer that lives only in
/// tile memory, then tinted onto a transparent, premultiplied target.
public final class InkRenderer {
    public let device: MTLDevice
    public let queue: MTLCommandQueue

    private let capsules: MTLRenderPipelineState
    private let resolveOver: MTLRenderPipelineState
    private let resolveUnder: MTLRenderPipelineState
    private let wipe: MTLRenderPipelineState
    private let backdrop: MTLRenderPipelineState
    private let backdropWithPictures: MTLRenderPipelineState
    private let picture: MTLRenderPipelineState
    /// One white pixel, for plain areas.
    private let blank: MTLTexture
    private let flatten: MTLRenderPipelineState
    private let straighten: MTLRenderPipelineState

    public static let pixelFormat = MTLPixelFormat.bgra8Unorm

    public static func make() throws -> InkRenderer {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsFamily(.apple7),
            let queue = device.makeCommandQueue()
        else { throw InkError.noGPU }
        return try InkRenderer(device: device, queue: queue)
    }

    private init(device: MTLDevice, queue: MTLCommandQueue) throws {
        self.device = device
        self.queue = queue
        let library = try device.makeLibrary(source: inkShaderSource, options: nil)

        func inkPipeline(_ vertex: String, _ fragment: String, _ configure: (MTLRenderPipelineDescriptor) -> Void) throws
            -> MTLRenderPipelineState
        {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            d.colorAttachments[0].pixelFormat = Self.pixelFormat
            d.colorAttachments[1].pixelFormat = .r8Unorm
            configure(d)
            return try device.makeRenderPipelineState(descriptor: d)
        }

        capsules = try inkPipeline("capsule_vertex", "capsule_fragment") { d in
            d.colorAttachments[0].writeMask = []
            let c = d.colorAttachments[1]!
            c.isBlendingEnabled = true
            c.rgbBlendOperation = .max
            c.alphaBlendOperation = .max
            c.sourceRGBBlendFactor = .one
            c.destinationRGBBlendFactor = .one
        }
        func blend(_ c: MTLRenderPipelineColorAttachmentDescriptor, _ source: MTLBlendFactor, _ destination: MTLBlendFactor) {
            c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = source
            c.sourceAlphaBlendFactor = source
            c.destinationRGBBlendFactor = destination
            c.destinationAlphaBlendFactor = destination
        }
        resolveOver = try inkPipeline("rect_vertex", "resolve_fragment") { d in
            blend(d.colorAttachments[0], .one, .oneMinusSourceAlpha)
        }
        resolveUnder = try inkPipeline("rect_vertex", "resolve_fragment") { d in
            blend(d.colorAttachments[0], .oneMinusDestinationAlpha, .one)
        }

        // Nothing is blended, so this leaves the plain colour it is given.
        wipe = try inkPipeline("rect_vertex", "resolve_fragment") { _ in }

        func screenPipeline(_ fragment: String, hasPictures: Bool? = nil) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: "screen_vertex")
            if var hasPictures {
                // Without pictures, nothing is spent on them.
                let constants = MTLFunctionConstantValues()
                constants.setConstantValue(&hasPictures, type: .bool, index: 0)
                d.fragmentFunction = try library.makeFunction(name: fragment, constantValues: constants)
            } else {
                d.fragmentFunction = library.makeFunction(name: fragment)
            }
            d.colorAttachments[0].pixelFormat = Self.pixelFormat
            return try device.makeRenderPipelineState(descriptor: d)
        }
        backdrop = try screenPipeline("backdrop_fragment", hasPictures: false)
        backdropWithPictures = try screenPipeline("backdrop_fragment", hasPictures: true)
        flatten = try screenPipeline("flatten_fragment")
        straighten = try screenPipeline("straighten_fragment")

        let quad = MTLRenderPipelineDescriptor()
        quad.vertexFunction = library.makeFunction(name: "picture_vertex")
        quad.fragmentFunction = library.makeFunction(name: "picture_fragment")
        quad.colorAttachments[0].pixelFormat = Self.pixelFormat
        blend(quad.colorAttachments[0], .one, .oneMinusSourceAlpha)
        picture = try device.makeRenderPipelineState(descriptor: quad)
        let pixel = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.pixelFormat, width: 1, height: 1, mipmapped: false)
        pixel.storageMode = .shared
        guard let blank = device.makeTexture(descriptor: pixel) else { throw InkError.outOfMemory }
        blank.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt8](repeating: 255, count: 4), bytesPerRow: 4)
        self.blank = blank
    }

    // MARK: Targets

    /// A transparent, premultiplied picture that ink can be added to.
    public final class Target {
        public let texture: MTLTexture
        fileprivate let coverage: MTLTexture
        public var width: Int { texture.width }
        public var height: Int { texture.height }

        fileprivate init(texture: MTLTexture, coverage: MTLTexture) {
            self.texture = texture
            self.coverage = coverage
        }
    }

    public func makeTarget(width: Int, height: Int, cpuReadable: Bool = false) throws -> Target {
        let d = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.pixelFormat, width: max(1, width), height: max(1, height), mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = cpuReadable ? .shared : .private
        guard let texture = device.makeTexture(descriptor: d) else { throw InkError.outOfMemory }
        return try makeTarget(wrapping: texture)
    }

    /// Lets ink be drawn straight into an existing texture, such as a video frame.
    public func makeTarget(wrapping texture: MTLTexture, sharingCoverageOf other: Target? = nil) throws -> Target {
        if let other, other.width == texture.width, other.height == texture.height {
            return Target(texture: texture, coverage: other.coverage)
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: texture.width, height: texture.height, mipmapped: false)
        d.usage = [.renderTarget]
        d.storageMode = .memoryless
        guard let coverage = device.makeTexture(descriptor: d) else { throw InkError.outOfMemory }
        return Target(texture: texture, coverage: coverage)
    }

    // MARK: Ink

    private struct Batch {
        var color: SIMD4<Float>
        var rect: SIMD4<Float>
        var offset: SIMD2<Float>
        var viewport: SIMD2<Float>
        var scale: Float
        var thinnest: Float
    }

    private struct Run {
        var color: InkColor
        var alpha: Float
        var kind: StrokeKind
        var transform: InkTransform
        var bounds: CGRect
        var start: Int
        var count: Int
    }

    /// The area whose strokes are needed to draw `region` again at `scale` pixels per unit.
    public static func surroundings(of region: CGRect, at scale: Float) -> CGRect {
        let margin = CGFloat(8 / max(scale, 0.001))
        return region.insetBy(dx: -margin, dy: -margin)
    }

    /// Adds strokes to a target, in order. `clear` starts from a fully transparent picture.
    /// `thinnest` is the least radius in pixels, so that ink stays visible in tiny overviews.
    /// With `region`, in canvas units, only that part of the picture is touched: cleared if asked to, and
    /// drawn again. Pass every stroke that reaches into `surroundings(of:at:)`, because soft edges take it
    /// a little further than asked.
    public func draw(
        _ items: [InkItem], into target: Target, viewport: Viewport, clear: Bool, region: CGRect? = nil, thinnest: Float = 0,
        commands: MTLCommandBuffer
    ) throws {
        // A long sketch has far more ink than fits on screen. Skip what can't be seen.
        let whole = CGRect(x: 0, y: 0, width: target.width, height: target.height)
        let part = region.map {
            InkTransform(scale: viewport.scale, offset: viewport.offset).apply($0).insetBy(dx: -2, dy: -2).integral.intersection(whole)
        }
        if let part, part.isNull || part.width < 1 || part.height < 1 { return }
        let screen = part ?? whole
        let placement = InkTransform(scale: viewport.scale, offset: viewport.offset)
        let items = items.filter {
            $0.alpha > 0 && placement.apply($0.transform.apply($0.stroke.bounds)).insetBy(dx: -2, dy: -2).intersects(screen)
        }
        var runs: [Run] = []
        var total = 0
        for item in items { total += (item.reveal?.node ?? item.stroke.geometry.nodes.count) + 2 }

        var buffer: MTLBuffer?
        if total > 0 {
            guard let made = device.makeBuffer(length: total * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared)
            else { throw InkError.outOfMemory }
            buffer = made
            let nodes = made.contents().bindMemory(to: SIMD4<Float>.self, capacity: total)
            var cursor = 0

            for item in items {
                let g = item.stroke.geometry
                let start = cursor
                if let reveal = item.reveal, reveal.node < g.nodes.count - 1 {
                    for i in 0...reveal.node { nodes[cursor + i] = g.nodes[i] }
                    cursor += reveal.node + 1
                    var tip = g.nodes[reveal.node] + (g.nodes[reveal.node + 1] - g.nodes[reveal.node]) * reveal.fraction
                    tip.w = 0
                    nodes[cursor] = tip
                    cursor += 1
                } else if case let step = Int(min(8, 0.5 / (viewport.scale * item.transform.scale))), step > 1 {
                    // Zoomed far out, nodes are much denser than pixels. Chain ends are always kept.
                    for i in g.nodes.indices
                    where i % step == 0 || g.nodes[i].w < 0.5 || (i > 0 && g.nodes[i - 1].w < 0.5) {
                        nodes[cursor] = g.nodes[i]
                        cursor += 1
                    }
                } else {
                    g.nodes.withUnsafeBufferPointer { (nodes + cursor).update(from: $0.baseAddress!, count: $0.count) }
                    cursor += g.nodes.count
                }

                let bounds = item.transform.apply(g.bounds)
                let alpha = item.alpha * item.stroke.opacity
                // Neighbouring pen strokes of one colour are simply one bigger union, which also keeps
                // dimmed ink an even tone where strokes cross. Highlighter strokes do build up.
                if var run = runs.last, item.stroke.kind == .pen, run.kind == .pen, run.alpha == alpha,
                    run.color == item.stroke.color, run.transform == item.transform
                {
                    run.bounds = run.bounds.union(bounds)
                    run.count = cursor - run.start
                    runs[runs.count - 1] = run
                } else {
                    runs.append(Run(color: item.stroke.color, alpha: alpha, kind: item.stroke.kind,
                                    transform: item.transform, bounds: bounds, start: start, count: cursor - start))
                }
            }
        }

        guard clear || !runs.isEmpty else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target.texture
        pass.colorAttachments[0].loadAction = clear && part == nil ? .clear : .load
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[1].texture = target.coverage
        pass.colorAttachments[1].loadAction = .clear
        pass.colorAttachments[1].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[1].storeAction = .dontCare
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { throw InkError.outOfMemory }
        defer { encoder.endEncoding() }
        let size = SIMD2(Float(target.width), Float(target.height))
        if let part {
            encoder.setScissorRect(MTLScissorRect(x: Int(part.minX), y: Int(part.minY), width: Int(part.width), height: Int(part.height)))
            if clear {
                var all = Batch(color: .zero, rect: SIMD4(0, 0, size.x, size.y), offset: .zero, viewport: size, scale: 1, thinnest: 0)
                encoder.setVertexBytes(&all, length: MemoryLayout<Batch>.stride, index: 1)
                encoder.setFragmentBytes(&all, length: MemoryLayout<Batch>.stride, index: 1)
                encoder.setRenderPipelineState(wipe)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
        }
        guard let buffer else { return }

        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        for run in runs where run.count > 1 {
            let placed = placement.apply(run.bounds)
            let rect = placed.insetBy(dx: -2, dy: -2).intersection(screen)
            guard !rect.isNull, rect.width > 0, rect.height > 0 else { continue }

            let c = SIMD4(run.color.r, run.color.g, run.color.b, 1) * run.alpha
            var batch = Batch(
                color: c,
                rect: SIMD4(Float(rect.minX.rounded(.down)), Float(rect.minY.rounded(.down)),
                            Float(rect.maxX.rounded(.up)), Float(rect.maxY.rounded(.up))),
                offset: run.transform.offset * viewport.scale + viewport.offset,
                viewport: size,
                scale: run.transform.scale * viewport.scale,
                thinnest: min(1, thinnest))
            encoder.setVertexBytes(&batch, length: MemoryLayout<Batch>.stride, index: 1)
            encoder.setFragmentBytes(&batch, length: MemoryLayout<Batch>.stride, index: 1)
            encoder.setVertexBufferOffset(run.start * MemoryLayout<SIMD4<Float>>.stride, index: 0)
            encoder.setRenderPipelineState(capsules)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: run.count - 1)
            encoder.setRenderPipelineState(run.kind == .highlighter ? resolveUnder : resolveOver)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }

    public func copy(_ source: Target, to destination: Target, commands: MTLCommandBuffer) {
        guard let blit = commands.makeBlitCommandEncoder() else { return }
        blit.copy(from: source.texture, to: destination.texture)
        blit.endEncoding()
    }

    // MARK: Pictures

    /// What pictures are drawn into, before it goes underneath the ink.
    public func makePictureLayer(width: Int, height: Int) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.pixelFormat, width: max(1, width), height: max(1, height), mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        guard let texture = device.makeTexture(descriptor: d) else { throw InkError.outOfMemory }
        return texture
    }

    private struct QuadUniforms {
        var rect: SIMD4<Float>
        var part: SIMD4<Float>
        var tint: SIMD4<Float>
        var viewport: SIMD2<Float>
    }

    /// Replaces everything on the layer.
    public func draw(_ quads: [PictureQuad], into layer: MTLTexture, commands: MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = layer
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(picture)
        for quad in quads {
            var uniforms = QuadUniforms(rect: quad.rect, part: quad.part, tint: quad.tint, viewport: SIMD2(Float(layer.width), Float(layer.height)))
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<QuadUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<QuadUniforms>.stride, index: 0)
            encoder.setFragmentTexture(quad.texture ?? blank, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
    }

    // MARK: Final passes

    private struct BackdropUniforms {
        var surround: SIMD4<Float>
        var paper: SIMD4<Float>
        var guide: SIMD4<Float>
        var rows: SIMD4<Float>
        var ring: SIMD4<Float>
        var ringColor: SIMD4<Float>
        var offset: SIMD2<Float>
        var frame: SIMD2<Float>
        var scale: Float
        var spacing: Float
        var style: Float
        var layout: Float
    }

    private func screenPass(
        _ pipeline: MTLRenderPipelineState, ink: Target, output: MTLTexture, commands: MTLCommandBuffer,
        _ configure: (MTLRenderCommandEncoder) -> Void
    ) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = output
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(ink.texture, index: 0)
        configure(encoder)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// Ink over the working backdrop with guides, and any pictures in between. Only ever used on screen.
    public func present(_ ink: Target, pictures: MTLTexture? = nil, over style: BackdropStyle, viewport: Viewport, to output: MTLTexture,
                        commands: MTLCommandBuffer) {
        func rgba(_ c: InkColor, _ a: Float = 1) -> SIMD4<Float> { SIMD4(c.r, c.g, c.b, a) }
        let styleIndex: Float = switch style.guides {
        case .none: 0
        case .dots: 1
        case .lines: 2
        case .grid: 3
        case .graph: 4
        case .isometric: 5
        }
        var uniforms = BackdropUniforms(
            surround: rgba(style.surround), paper: rgba(style.paper), guide: rgba(style.guide, style.guideStrength),
            rows: SIMD4(style.paperRange.top, style.paperRange.bottom, style.paperRange.spare, 0),
            ring: style.ring.map { SIMD4($0.center.x, $0.center.y, $0.radius, $0.thickness) } ?? .zero,
            ringColor: style.ring.map { rgba($0.color, $0.opacity) } ?? .zero,
            offset: viewport.offset, frame: style.frame, scale: viewport.scale,
            spacing: max(4, style.spacing), style: styleIndex, layout: style.layout.rawValue)
        screenPass(pictures == nil ? backdrop : backdropWithPictures, ink: ink, output: output, commands: commands) {
            if let pictures { $0.setFragmentTexture(pictures, index: 1) }
            $0.setFragmentBytes(&uniforms, length: MemoryLayout<BackdropUniforms>.stride, index: 0)
        }
    }

    /// Ink over a solid colour, for opaque exports.
    public func flatten(_ ink: Target, over color: InkColor, to output: MTLTexture, commands: MTLCommandBuffer) {
        var background = SIMD4(color.r, color.g, color.b, 1)
        screenPass(flatten, ink: ink, output: output, commands: commands) {
            $0.setFragmentBytes(&background, length: 16, index: 0)
        }
    }

    /// Premultiplied to straight alpha.
    public func straighten(_ ink: Target, to output: MTLTexture, commands: MTLCommandBuffer) {
        screenPass(straighten, ink: ink, output: output, commands: commands) { _ in }
    }

    // MARK: Stills

    #if DEBUG
    /// Called with the time the graphics chip spent on a still, from any thread.
    public static var onStill: ((_ from: Double, _ to: Double, _ width: Int, _ height: Int) -> Void)?
    #endif

    /// The same with pictures underneath.
    public func image(of items: [InkItem], pictures: [PlacedPicture], width: Int, height: Int, viewport: Viewport, thinnest: Float = 0) throws -> CGImage {
        let ink = try image(of: items, width: width, height: height, viewport: viewport, thinnest: thinnest)
        guard !pictures.isEmpty, let context = CGContext.ink(width: width, height: height) else { return ink }
        let screen = CGRect(x: 0, y: 0, width: width, height: height), placement = InkTransform(scale: viewport.scale, offset: viewport.offset)
        context.interpolationQuality = .medium
        for picture in pictures {
            let frame = placement.apply(picture.frame)
            guard frame.intersects(screen), let image = picture.preview(side: Int(max(frame.width, frame.height).rounded(.up))) else { continue }
            context.draw(image, in: CGRect(x: frame.minX, y: CGFloat(height) - frame.maxY, width: frame.width, height: frame.height))
        }
        context.draw(ink, in: screen)
        return context.makeImage() ?? ink
    }

    /// Renders strokes on a transparent background into a CPU image.
    public func image(of items: [InkItem], width: Int, height: Int, viewport: Viewport, thinnest: Float = 0) throws -> CGImage {
        let target = try makeTarget(width: width, height: height, cpuReadable: true)
        guard let commands = queue.makeCommandBuffer() else { throw InkError.outOfMemory }
        try draw(items, into: target, viewport: viewport, clear: true, thinnest: thinnest, commands: commands)
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw InkError.gpu(error.localizedDescription) }
        #if DEBUG
        Self.onStill?(commands.gpuStartTime, commands.gpuEndTime, width, height)
        #endif

        let rowBytes = width * 4
        var pixels = Data(count: rowBytes * height)
        pixels.withUnsafeMutableBytes {
            target.texture.getBytes($0.baseAddress!, bytesPerRow: rowBytes,
                                    from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let provider = CGDataProvider(data: pixels as CFData),
            let image = CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: info),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw InkError.outOfMemory }
        return image
    }
}
