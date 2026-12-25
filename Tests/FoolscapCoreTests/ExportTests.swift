import AVFoundation
import CoreGraphics
import Foundation
import Testing
import simd

@testable import FoolscapCore

@Suite(.needsGPU) struct ExportTests {
    let renderer = try! InkRenderer.make()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sketch-export-\(UUID().uuidString)")

    func job(_ settings: ExportSettings, name: String = "clip.mov") -> ClipExporter.Job {
        let strokes = [
            line(SIMD2(200, 300), SIMD2(1700, 300), seconds: 0.25, width: 40),
            line(SIMD2(200, 700), SIMD2(1700, 700), seconds: 0.25, color: red, width: 40),
        ]
        return ClipExporter.Job(
            performance: ClipPerformance(before: [], strokes: strokes, timing: ClipTiming(strokes: strokes, pacing: Pacing())),
            settings: settings, aspect: .wide, background: InkColor(hex: 0x102030),
            destination: folder.appendingPathComponent(name))
    }

    /// Decodes every frame as BGRA.
    func frames(_ url: URL) async throws -> [CVPixelBuffer] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        reader.startReading()
        var result: [CVPixelBuffer] = []
        while let sample = output.copyNextSampleBuffer() {
            if let buffer = CMSampleBufferGetImageBuffer(sample) { result.append(buffer) }
        }
        return result
    }

    func pixel(_ buffer: CVPixelBuffer, _ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let p = CVPixelBufferGetBaseAddress(buffer)!.advanced(by: y * CVPixelBufferGetBytesPerRow(buffer) + x * 4)
            .assumingMemoryBound(to: UInt8.self)
        return (Int(p[2]), Int(p[1]), Int(p[0]), Int(p[3]))
    }

    /// Fixed ink is complete in the very first frame, while the rest still draws itself.
    @Test(arguments: [ExportFormat.prores4444, .hevcAlpha, .h264])
    func fixedInkIsThereFromTheFirstFrame(format: ExportFormat) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let axis = line(SIMD2(200, 300), SIMD2(1700, 300), seconds: 0.25, width: 40)
        let curve = line(SIMD2(200, 700), SIMD2(1700, 700), seconds: 0.5, color: red, width: 40)
        func export(_ strokes: [Stroke], _ name: String, length: Double? = nil) async throws -> (ClipExporter.Job, [CVPixelBuffer]) {
            var p = project([strokes])
            p.export = ExportSettings(format: format, shortSide: 1080, frameRate: .f30, hold: 0.2)
            p.boards[0].clips[0].fixedDuration = length
            let job = ClipExporter.Job(performance: try #require(ClipPerformance(project: p, clipID: p.clips[0].id)), settings: p.export,
                                       aspect: .wide, background: InkColor(hex: 0x102030), destination: folder.appendingPathComponent(name))
            try ClipExporter.run(job, renderer: renderer)
            return (job, try await frames(job.destination))
        }
        // Written last, so its place in the order can't be what puts it on screen first.
        let (job, all) = try await export([curve, axis.fixed(true)], "fixed.mov")
        let (_, alone) = try await export([curve], "alone.mov")
        #expect(all.count == job.totalFrames && all.count == alone.count, "fixed ink takes no time")
        for (i, frame) in all.enumerated() {
            for x in [230, 960, 1670] { #expect(pixel(frame, x, 300).r > 235, "frame \(i) at \(x)") }
        }
        #expect(pixel(all[0], 1670, 700).r < 40 && pixel(all[0], 215, 700).r > 200, "the rest has only just begun")
        #expect(pixel(all.last!, 1670, 700).r > 235)

        // A clip can be nothing but fixed ink: a still picture, for as long as you say.
        let (still, picture) = try await export([axis.fixed(true)], "still.mov", length: 1)
        #expect(picture.count == still.totalFrames && picture.count >= 36)
        #expect(pixel(picture[0], 960, 300).r > 235)
    }

    @Test(arguments: [ExportFormat.prores4444, .hevcAlpha])
    func transparentMovieHasInkAlphaAndExactLength(format: ExportFormat) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let job = job(ExportSettings(format: format, shortSide: 1080, frameRate: .f30, hold: 0.5))
        try ClipExporter.run(job, renderer: renderer)
        let all = try await frames(job.destination)
        #expect(all.count == job.totalFrames)
        #expect(CVPixelBufferGetWidth(all[0]) == 1920)

        let last = all.last!
        let whiteInk = pixel(last, 960, 300), redInk = pixel(last, 960, 700), empty = pixel(last, 960, 500)
        #expect(whiteInk.a > 250 && whiteInk.r > 245)
        #expect(redInk.a > 250 && redInk.r > 235 && redInk.g < 90)
        #expect(empty.a < 4)
        // The first frame already has ink, and the second stroke hasn't begun.
        #expect(pixel(all[0], 205, 300).a > 250)
        #expect(pixel(all[0], 960, 700).a < 4)
    }

    @Test func opaqueMovieUsesTheBackground() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let job = job(ExportSettings(format: .h264, shortSide: 1080, frameRate: .f30, hold: 0), name: "clip.mp4")
        try ClipExporter.run(job, renderer: renderer)
        let background = pixel(try await frames(job.destination).last!, 960, 500)
        #expect(abs(background.b - 0x30) < 12 && abs(background.r - 0x10) < 12)
    }

    @Test func fractionalFrameRatesKeepExactTimestamps() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let job = job(ExportSettings(shortSide: 1080, frameRate: .f23976, hold: 0.25))
        try ClipExporter.run(job, renderer: renderer)
        let asset = AVURLAsset(url: job.destination)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(abs(Double(try await track.load(.nominalFrameRate)) - 24000 / 1001) < 0.001)
        #expect(try await asset.load(.duration) == CMTime(value: Int64(job.totalFrames) * 1001, timescale: 24000))
    }

    @Test func reexportReplacesTheFileAndLeavesNoLitter() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let job = job(ExportSettings(shortSide: 1080, frameRate: .f24, hold: 0))
        try ClipExporter.run(job, renderer: renderer)
        try ClipExporter.run(job, renderer: renderer)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["clip.mov"])
    }

    @Test func cancellingKeepsThePreviousVersion() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let job = job(ExportSettings(shortSide: 1080, frameRate: .f24, hold: 0))
        try ClipExporter.run(job, renderer: renderer)
        let before = try Data(contentsOf: job.destination)
        #expect(throws: ExportError.self) { try ClipExporter.run(job, renderer: renderer, isCancelled: { true }) }
        #expect(try Data(contentsOf: job.destination) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["clip.mov"])
    }

    @Test func emptyClipIsRefused() {
        var empty = job(ExportSettings())
        empty.performance = ClipPerformance(before: [], strokes: [], timing: ClipTiming(strokes: [], pacing: Pacing()))
        #expect(throws: ExportError.self) { try ClipExporter.run(empty, renderer: renderer) }
    }
}
