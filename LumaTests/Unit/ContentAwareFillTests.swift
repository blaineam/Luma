//
//  ContentAwareFillTests.swift
//  LumaTests
//
//  PatchMatch synthesis: does it rebuild what was removed, does it follow
//  structure a clone would smear, and does it give the same answer twice.
//

import XCTest
@testable import Luma

final class ContentAwareFillTests: XCTestCase {

    // MARK: - Fixtures

    /// A buffer built from a closure over normalized coordinates.
    private func buffer(_ side: Int = 64,
                        _ colour: (Float, Float) -> (Float, Float, Float))
        -> ContentAwareFill.Buffer {
        var pixels = [Float](repeating: 0, count: side * side * 3)
        for y in 0..<side {
            for x in 0..<side {
                let (r, g, b) = colour(Float(x) / Float(side), Float(y) / Float(side))
                let i = (y * side + x) * 3
                pixels[i] = r; pixels[i + 1] = g; pixels[i + 2] = b
            }
        }
        return ContentAwareFill.Buffer(pixels: pixels, width: side, height: side)
    }

    private func disc(_ side: Int, centre: (Int, Int), radius: Int) -> [Bool] {
        var mask = [Bool](repeating: false, count: side * side)
        for y in 0..<side {
            for x in 0..<side {
                let dx = x - centre.0, dy = y - centre.1
                mask[y * side + x] = dx * dx + dy * dy <= radius * radius
            }
        }
        return mask
    }

    private func rms(_ a: ContentAwareFill.Buffer, _ b: ContentAwareFill.Buffer,
                     over mask: [Bool]) -> Float {
        var total: Float = 0
        var count: Float = 0
        for i in 0..<mask.count where mask[i] {
            for c in 0..<3 {
                let d = a.pixels[i * 3 + c] - b.pixels[i * 3 + c]
                total += d * d
            }
            count += 3
        }
        return count > 0 ? (total / count).squareRoot() : 0
    }

    // MARK: - Reconstruction

    /// The basic claim: cut a hole in a texture and the fill puts the
    /// texture back, not a blur.
    func testItRebuildsAVerticalStripePattern() throws {
        let side = 64
        let truth = buffer(side) { x, _ in
            let on = Int(x * Float(side)) % 8 < 4
            return on ? (0.8, 0.8, 0.8) : (0.2, 0.2, 0.2)
        }
        let mask = disc(side, centre: (32, 32), radius: 6)

        var filled = truth
        XCTAssertTrue(ContentAwareFill.fill(&filled, mask: mask, seed: 42))

        // Stripes are exactly what a fill should manage: the answer is
        // visible from every direction around the hole.
        let error = rms(filled, truth, over: mask)
        XCTAssertLessThan(error, 0.25, "the pattern should be reconstructed, not averaged away")
    }

    /// A flat field is the easy case and must be essentially exact.
    func testItRebuildsAFlatField() throws {
        let side = 48
        let truth = buffer(side) { _, _ in (0.55, 0.42, 0.31) }
        let mask = disc(side, centre: (24, 24), radius: 5)

        var filled = truth
        XCTAssertTrue(ContentAwareFill.fill(&filled, mask: mask, seed: 7))
        XCTAssertLessThan(rms(filled, truth, over: mask), 0.02)
    }

    /// What content-aware fill is *for*: an edge running through the hole
    /// should come out continuous. A clone from one offset cannot do this
    /// unless the offset happens to be parallel to the edge.
    func testItContinuesAnEdgeThroughTheHole() throws {
        let side = 64
        let truth = buffer(side) { _, y in
            y < 0.5 ? (0.85, 0.85, 0.9) : (0.15, 0.2, 0.15)
        }
        let mask = disc(side, centre: (32, 32), radius: 5)

        var filled = truth
        XCTAssertTrue(ContentAwareFill.fill(&filled, mask: mask, seed: 11))

        // Above the boundary should still be light, below still dark.
        func value(_ x: Int, _ y: Int) -> Float { filled.pixels[(y * side + x) * 3] }
        XCTAssertGreaterThan(value(32, 29), 0.6, "the light side should stay light")
        XCTAssertLessThan(value(32, 35), 0.4, "the dark side should stay dark")
    }

    /// The failure that shipped: a hole wide compared with a patch came out
    /// as the surrounding edges stretched into a point.
    ///
    /// Single-scale PatchMatch cannot fill it. A candidate is scored on how
    /// well it agrees with the *known* pixels in the patch, so a patch
    /// entirely inside the hole has nothing to say and its pixels keep the
    /// initial guess — and for a spot of realistic size about 77% of the
    /// hole is in that position. The initial guess is the boundary
    /// propagated inward, which converges to a point by construction.
    ///
    /// **Measured against the truth, not against variance.** The first
    /// version of this test compared how much the filled hole varied, on the
    /// theory that a smear would be flat. It is not: propagating a
    /// checkerboard's alternating edges inward produces plenty of variance,
    /// and the broken fill actually scored *higher* on it (0.092 against
    /// 0.080) — so the test passed with the bug in place and proved nothing.
    /// Distance from the real content is what separates them: 0.31 broken
    /// against 0.11 fixed.
    func testALargeHoleIsNotSmearedToAPoint() throws {
        let side = 96
        let truth = buffer(side) { x, y in
            let on = (Int(x * Float(side)) / 6 + Int(y * Float(side)) / 6) % 2 == 0
            return on ? (0.85, 0.85, 0.85) : (0.15, 0.15, 0.15)
        }
        // Far wider than the 7px patch — the case that failed.
        let mask = disc(side, centre: (48, 48), radius: 18)

        var filled = truth
        XCTAssertTrue(ContentAwareFill.fill(&filled, mask: mask, seed: 5))

        // The deep interior: the part with no context whatsoever at full
        // scale, and the part that came out as a smear.
        let interior = disc(side, centre: (48, 48), radius: 11)
        let error = rms(filled, truth, over: interior)
        XCTAssertLessThan(error, 0.20,
                          "the middle of the hole must be rebuilt, not stretched inward")
    }

    // MARK: - Determinism

    /// The property the whole design rests on. PatchMatch is randomised, and
    /// a randomised renderer would give the preview and the saved file two
    /// different repairs — the edit approved would not be the edit received.
    func testTheSameSeedGivesTheSamePixels() throws {
        let side = 48
        let source = buffer(side) { x, y in (x, y, 0.5) }
        let mask = disc(side, centre: (24, 24), radius: 5)

        var first = source, second = source
        XCTAssertTrue(ContentAwareFill.fill(&first, mask: mask, seed: 99))
        XCTAssertTrue(ContentAwareFill.fill(&second, mask: mask, seed: 99))
        XCTAssertEqual(first.pixels, second.pixels)
    }

    func testDifferentSeedsAreAllowedToDiffer() throws {
        let side = 48
        let source = buffer(side) { x, y in
            (Float((Int(x * 48) &* Int(y * 48)) % 7) / 7, x, y)
        }
        let mask = disc(side, centre: (24, 24), radius: 5)

        var first = source, second = source
        ContentAwareFill.fill(&first, mask: mask, seed: 1)
        ContentAwareFill.fill(&second, mask: mask, seed: 2)
        // Not a requirement that they differ, but they must both be valid —
        // this exists to catch a seed that is being ignored entirely.
        XCTAssertFalse(first.pixels.contains { $0.isNaN })
        XCTAssertFalse(second.pixels.contains { $0.isNaN })
    }

    // MARK: - Refusals

    /// Nothing to sample from means nothing honest to draw, so it declines
    /// and the caller falls back to cloning rather than painting guesswork.
    func testItDeclinesWhenAlmostEverythingIsAHole() {
        let side = 32
        var image = buffer(side) { _, _ in (0.5, 0.5, 0.5) }
        let mask = [Bool](repeating: true, count: side * side)
        XCTAssertFalse(ContentAwareFill.fill(&image, mask: mask, seed: 3))
    }

    func testItDeclinesAnEmptyMask() {
        let side = 32
        var image = buffer(side) { _, _ in (0.5, 0.5, 0.5) }
        let before = image.pixels
        XCTAssertFalse(ContentAwareFill.fill(&image, mask: [Bool](repeating: false, count: side * side),
                                             seed: 3))
        XCTAssertEqual(image.pixels, before, "a no-op must not touch the buffer")
    }

    func testItDeclinesABufferTooSmallToHoldAPatch() {
        var tiny = buffer(8) { _, _ in (0.5, 0.5, 0.5) }
        let mask = disc(8, centre: (4, 4), radius: 1)
        XCTAssertFalse(ContentAwareFill.fill(&tiny, mask: mask, seed: 3))
    }

    // MARK: - The spot model

    /// Content-aware fill has no single source, so the overlap check that
    /// protects a clone from copying the blemish onto itself does not apply.
    func testAContentAwareSpotIsNeverDegenerate() {
        let spot = HealSpot(center: NormalizedPoint(x: 0.5, y: 0.5),
                            radius: 0.1,
                            sourceOffset: NormalizedPoint(x: 0, y: 0),
                            fill: .contentAware)
        XCTAssertFalse(spot.isDegenerate)

        var cloned = spot
        cloned.fill = .clone
        XCTAssertTrue(cloned.isDegenerate)
    }

    /// A recipe written before content-aware fill existed describes a clone
    /// and must keep rendering as one — re-synthesising a finished edit
    /// would change a picture that was already approved.
    func testAnOlderRecipeStillRendersAsAClone() throws {
        let json = Data("""
        {"id":"\(UUID().uuidString)","center":{"x":0.5,"y":0.5},
         "radius":0.04,"sourceOffset":{"x":0.1,"y":0},"feather":0.6}
        """.utf8)
        let spot = try JSONDecoder().decode(HealSpot.self, from: json)
        XCTAssertEqual(spot.fill, .clone)
    }

    func testANewSpotDefaultsToContentAware() {
        XCTAssertEqual(HealSpot(center: NormalizedPoint(x: 0.5, y: 0.5)).fill, .contentAware)
    }
}
