import AVFoundation
import CoreVideo
import Foundation
import Metal
import VideoToolbox

public enum ExportError: LocalizedError {
    case empty
    case cancelled
    case writer(String)

    public var errorDescription: String? {
        switch self {
        case .empty: "This clip has nothing written in it yet."
        case .cancelled: "Export cancelled."
        case .writer(let message): message
        }
    }
}

/// Renders a clip frame by frame into a movie file.
public enum ClipExporter {
    public struct Job {
        public var performance: ClipPerformance
        public var settings: ExportSettings
        public var aspect: CanvasAspect
        /// Only visible in opaque formats.
        public var background: InkColor
        public var destination: URL

        public init(performance: ClipPerformance, settings: ExportSettings, aspect: CanvasAspect,
                    background: InkColor, destination: URL) {
            self.performance = performance
            self.settings = settings
            self.aspect = aspect
            self.background = background
            self.destination = destination
        }

        public var writingFrames: Int {
            max(1, Int((performance.timing.duration * settings.frameRate.value - 1e-6).rounded(.up)))
        }

        public var totalFrames: Int {
            writingFrames + max(0, Int((settings.hold * settings.frameRate.value).rounded()))
        }
    }

    /// Blocks until the file is complete. Call it off the main thread.
    /// The movie is written to a temporary folder on the same disk and swapped in at the end. An editor
    /// that has the old version open never sees a half-written file, and quitting midway leaves nothing behind.
    public static func run(
        _ job: Job, renderer: InkRenderer, progress: (Double) -> Void = { _ in },
        isCancelled: () -> Bool = { false }
    ) throws {
        guard !job.performance.isEmpty else { throw ExportError.empty }
        let files = FileManager.default
        let folder = job.destination.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let scratch = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: job.destination, create: true)
        defer { try? files.removeItem(at: scratch) }
        let partial = scratch.appendingPathComponent(job.destination.lastPathComponent)

        try write(job, to: partial, renderer: renderer, progress: progress, isCancelled: isCancelled)

        if files.fileExists(atPath: job.destination.path) {
            _ = try files.replaceItemAt(job.destination, withItemAt: partial)
        } else {
            try files.moveItem(at: partial, to: job.destination)
        }
    }

    private static func write(
        _ job: Job, to url: URL, renderer: InkRenderer, progress: (Double) -> Void, isCancelled: () -> Bool
    ) throws {
        let (width, height) = job.settings.pixelSize(for: job.aspect)
        let viewport = Viewport(scale: Float(job.settings.shortSide) / 1080)
        let rate = job.settings.frameRate.fraction

        let writer = try AVAssetWriter(outputURL: url, fileType: job.settings.format == .h264 ? .mp4 : .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: outputSettings(job, width: width, height: height))
        input.expectsMediaDataInRealTime = false
        input.mediaTimeScale = rate.frames
        writer.movieTimeScale = rate.frames
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferMetalCompatibilityKey as String: true,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ])
        guard writer.canAdd(input) else { throw ExportError.writer("This Mac can't encode that video format.") }
        writer.add(input)
        guard writer.startWriting() else { throw failure(writer) }
        writer.startSession(atSourceTime: .zero)

        var finished = false
        defer { if !finished { writer.cancelWriting() } }

        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, renderer.device, nil, &cache)
        guard let cache, let pool = adaptor.pixelBufferPool else { throw InkError.outOfMemory }

        let player = try PerformancePlayer(renderer: renderer, width: width, height: height)
        let frame = try renderer.makeTarget(width: width, height: height)
        let writingFrames = job.writingFrames
        let totalFrames = job.totalFrames
        var held: CVPixelBuffer?

        for index in 0..<totalFrames {
            if isCancelled() { throw ExportError.cancelled }
            try autoreleasepool {
                let buffer: CVPixelBuffer
                if index >= writingFrames, let held {
                    buffer = held
                } else {
                    // Frame n shows the state at the end of its interval: the first frame already has
                    // ink on it and the last writing frame is the finished picture.
                    let time = index == writingFrames - 1
                        ? job.performance.timing.duration : Double(index + 1) / job.settings.frameRate.value
                    buffer = try makeFrame(pool: pool, cache: cache) { texture in
                        guard let commands = renderer.queue.makeCommandBuffer() else { throw InkError.outOfMemory }
                        try player.draw(job.performance, at: time, viewport: viewport, into: frame, commands: commands)
                        if !job.settings.format.isTransparent {
                            renderer.flatten(frame, over: job.background, to: texture, commands: commands)
                        } else if effectiveAlpha(job.settings) == .straight {
                            renderer.straighten(frame, to: texture, commands: commands)
                        } else {
                            guard let blit = commands.makeBlitCommandEncoder() else { throw InkError.outOfMemory }
                            blit.copy(from: frame.texture, to: texture)
                            blit.endEncoding()
                        }
                        commands.commit()
                        commands.waitUntilCompleted()
                        if let error = commands.error { throw InkError.gpu(error.localizedDescription) }
                    }
                    tag(buffer, job.settings)
                    if index == writingFrames - 1 { held = buffer }
                }

                while !input.isReadyForMoreMediaData {
                    if writer.status == .failed { throw failure(writer) }
                    if isCancelled() { throw ExportError.cancelled }
                    Thread.sleep(forTimeInterval: 0.001)
                }
                let stamp = CMTime(value: Int64(index) * rate.seconds, timescale: rate.frames)
                guard adaptor.append(buffer, withPresentationTime: stamp) else { throw failure(writer) }
            }
            if index % 8 == 0 { progress(Double(index) / Double(totalFrames)) }
        }

        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: Int64(totalFrames) * rate.seconds, timescale: rate.frames))
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        finished = true
        guard writer.status == .completed else { throw failure(writer) }
        progress(1)
    }

    /// HEVC with alpha is defined as premultiplied by its players, so the choice only applies to ProRes.
    private static func effectiveAlpha(_ settings: ExportSettings) -> AlphaStyle {
        settings.format == .prores4444 ? settings.alpha : .premultiplied
    }

    private static func makeFrame(
        pool: CVPixelBufferPool, cache: CVMetalTextureCache, _ render: (MTLTexture) throws -> Void
    ) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let buffer = made else { throw InkError.outOfMemory }
        var wrapped: CVMetalTexture?
        let usage: MTLTextureUsage = [.renderTarget, .shaderRead]
        CVMetalTextureCacheCreateTextureFromImage(
            nil, cache, buffer, [kCVMetalTextureUsage: usage.rawValue] as CFDictionary, InkRenderer.pixelFormat,
            CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &wrapped)
        guard let wrapped, let texture = CVMetalTextureGetTexture(wrapped) else { throw InkError.outOfMemory }
        try render(texture)
        return buffer
    }

    private static func tag(_ buffer: CVPixelBuffer, _ settings: ExportSettings) {
        func set(_ key: CFString, _ value: CFString) { CVBufferSetAttachment(buffer, key, value, .shouldPropagate) }
        set(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2)
        set(kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2)
        set(kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        if settings.format.isTransparent {
            set(kCVImageBufferAlphaChannelModeKey,
                effectiveAlpha(settings) == .straight
                    ? kCVImageBufferAlphaChannelMode_StraightAlpha : kCVImageBufferAlphaChannelMode_PremultipliedAlpha)
        }
    }

    private static func outputSettings(_ job: Job, width: Int, height: Int) -> [String: Any] {
        var settings: [String: Any] = [
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
        let pixelsPerSecond = Double(width * height) * job.settings.frameRate.value
        switch job.settings.format {
        case .prores4444:
            settings[AVVideoCodecKey] = AVVideoCodecType.proRes4444
        case .hevcAlpha:
            settings[AVVideoCodecKey] = AVVideoCodecType.hevcWithAlpha
            settings[AVVideoCompressionPropertiesKey] = [
                AVVideoQualityKey: 0.85,
                kVTCompressionPropertyKey_TargetQualityForAlpha as String: 0.95,
            ]
        case .h264:
            settings[AVVideoCodecKey] = AVVideoCodecType.h264
            settings[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: Int(pixelsPerSecond * 0.12),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ]
        }
        return settings
    }

    private static func failure(_ writer: AVAssetWriter) -> Error {
        ExportError.writer(writer.error?.localizedDescription ?? "The video file couldn't be written.")
    }
}
