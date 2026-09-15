//
//  VideoRenderingTests.swift
//  LumaTests
//
//  A clip in, a rendered clip out.
//
//  Video is the one part of the pipeline that cannot be checked by
//  sampling a pixel, so these build a real movie, push it through the real
//  composition and exporter, and read the result back.
//

import XCTest
import AVFoundation
import CoreImage
@testable import Luma

final class VideoRenderingTests: XCTestCase {

    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("LumaVideoTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    // MARK: - Fixture

    /// Writes a short movie: a red left half and a blue right half, so a
    /// crop or a colour change is visible in the result.
    private func makeClip(width: Int = 160, height: Int = 120, frames: Int = 12) async throws -> URL {
        let url = scratch.appendingPathComponent("clip.mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        for frame in 0..<frames {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let buffer else { throw XCTSkip("could not allocate a pixel buffer") }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
                let pixels = base.assumingMemoryBound(to: UInt8.self)
                for y in 0..<height {
                    for x in 0..<width {
                        let offset = y * rowBytes + x * 4
                        // BGRA
                        pixels[offset + 0] = x < width / 2 ? 40 : 200   // blue
                        pixels[offset + 1] = 40
                        pixels[offset + 2] = x < width / 2 ? 200 : 40   // red
                        pixels[offset + 3] = 255
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])

            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 24))
        }

        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw XCTSkip("could not write a test movie: \(writer.error?.localizedDescription ?? "unknown")")
        }
        return url
    }

    // MARK: - The recipe as it applies to motion

    func testContentAwareMasksAreDroppedFromMotion() {
        var subjectAdjustments = LumaAdjustments()
        subjectAdjustments.exposure = 0.5
        var gradientAdjustments = LumaAdjustments()
        gradientAdjustments.contrast = 0.3

        let recipe = LumaRecipe(base: LumaAdjustments(), layers: [
            MaskedLayer(mask: LumaMask(kind: .subject), adjustments: subjectAdjustments),
            MaskedLayer(mask: LumaMask(kind: .linearGradient), adjustments: gradientAdjustments),
        ])

        let forVideo = LumaVideoRenderer.videoRecipe(from: recipe)
        XCTAssertEqual(forVideo.layers.count, 1, "a Vision segmentation per frame is too slow and visibly crawls")
        XCTAssertEqual(forVideo.layers.first?.mask.kind, .linearGradient,
                       "a gradient is a fixed shape and applies to motion perfectly well")
        XCTAssertTrue(LumaVideoRenderer.hasUnsupportedLayers(recipe),
                      "the UI has to be able to say what it is leaving out")
    }

    func testARecipeWithNoContentAwareLayersIsCarriedWhole() {
        var base = LumaAdjustments()
        base.warmth = 0.4
        let recipe = LumaRecipe(base: base, layers: [MaskedLayer(mask: LumaMask(kind: .luminanceRange))])
        XCTAssertFalse(LumaVideoRenderer.hasUnsupportedLayers(recipe))
        XCTAssertEqual(LumaVideoRenderer.videoRecipe(from: recipe).layers.count, 1)
    }

    // MARK: - Composition

    func testTheCompositionKeepsTheFrameSizeWhenNothingIsReframed() async throws {
        let asset = AVURLAsset(url: try await makeClip())
        var base = LumaAdjustments()
        base.exposure = 0.3

        let composition = try await LumaVideoRenderer.composition(for: asset, recipe: LumaRecipe(base: base))
        XCTAssertEqual(composition.renderSize.width, 160, accuracy: 1)
        XCTAssertEqual(composition.renderSize.height, 120, accuracy: 1)
    }

    /// Reframing changes the size of every frame, and the composition has to
    /// agree — a render size that disagrees with what the filter returns
    /// gives letterboxing, or a crop on top of the crop.
    func testTheCompositionFollowsTheCrop() async throws {
        let asset = AVURLAsset(url: try await makeClip())
        var geometry = LumaGeometry()
        geometry.setCropRect(CGRect(x: 0, y: 0, width: 0.5, height: 1))

        let composition = try await LumaVideoRenderer.composition(for: asset, recipe: LumaRecipe(geometry: geometry))
        XCTAssertEqual(composition.renderSize.width, 80, accuracy: 1)
        XCTAssertEqual(composition.renderSize.height, 120, accuracy: 1)
    }

    func testAClipWithNoVideoTrackIsRefusedClearly() async throws {
        let empty = scratch.appendingPathComponent("empty.mov")
        try Data("not a movie".utf8).write(to: empty)
        do {
            _ = try await LumaVideoRenderer.composition(for: AVURLAsset(url: empty), recipe: LumaRecipe())
            XCTFail("a file with no video track should not produce a composition")
        } catch {
            // Either our own error or AVFoundation's — both are a refusal
            // rather than an empty success, which is the point.
            XCTAssertNotNil(error.localizedDescription)
        }
    }

    // MARK: - Export

    func testExportingProducesAPlayableClipOfTheRightSize() async throws {
        let source = AVURLAsset(url: try await makeClip())
        let destination = scratch.appendingPathComponent("rendered.mov")

        var base = LumaAdjustments()
        base.saturation = -1      // visibly different, and cheap
        var geometry = LumaGeometry()
        geometry.setCropRect(CGRect(x: 0, y: 0, width: 0.5, height: 1))

        try await LumaVideoRenderer.export(asset: source,
                                           recipe: LumaRecipe(geometry: geometry, base: base),
                                           to: destination)

        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
        let rendered = AVURLAsset(url: destination)
        let tracks = try await rendered.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first, "the rendered clip has no video track")

        let size = try await track.load(.naturalSize)
        XCTAssertEqual(size.width, 80, accuracy: 2, "the export should carry the crop")
        XCTAssertEqual(size.height, 120, accuracy: 2)

        let duration = try await rendered.load(.duration)
        XCTAssertGreaterThan(duration.seconds, 0, "the rendered clip has no length")
    }

    /// Photos hands over a destination that already exists, and the exporter
    /// refuses to write over one.
    func testExportingOverAnExistingFileWorks() async throws {
        let source = AVURLAsset(url: try await makeClip())
        let destination = scratch.appendingPathComponent("existing.mov")
        try Data("stale".utf8).write(to: destination)

        try await LumaVideoRenderer.export(asset: source, recipe: LumaRecipe(), to: destination)
        let size = try FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int ?? 0
        XCTAssertGreaterThan(size, 1000, "the stale file should have been replaced, not appended to")
    }
}
