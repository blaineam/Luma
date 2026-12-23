//
//  CullingTests.swift
//  LumaTests
//
//  Culling: the measures, the grouping, and the pick.
//

import XCTest
import UIKit
import Vision
@testable import Luma

final class CullingTests: XCTestCase {

    // MARK: - Fixtures

    /// Hard-edged checks: strong second derivatives, so this is "sharp".
    private func sharpImage(size: CGFloat = 200) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            UIColor.black.setFill()
            for row in 0..<10 {
                for column in 0..<10 where (row + column) % 2 == 0 {
                    context.fill(CGRect(x: CGFloat(column) * size / 10, y: CGFloat(row) * size / 10,
                                        width: size / 10, height: size / 10))
                }
            }
        }
    }

    /// The same checks, blurred — the same content with the edges gone.
    private func softImage(size: CGFloat = 200) -> UIImage {
        let sharp = sharpImage(size: size)
        guard let input = LumaImageLoader.ciImage(from: sharp) else { return sharp }
        let blur = CIFilter(name: "CIGaussianBlur")!
        blur.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        blur.setValue(6.0, forKey: kCIInputRadiusKey)
        let context = CIContext()
        guard let output = blur.outputImage?.cropped(to: input.extent),
              let cg = context.createCGImage(output, from: input.extent) else { return sharp }
        return UIImage(cgImage: cg)
    }

    private func flatImage(_ white: CGFloat, size: CGFloat = 200) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { context in
            UIColor(white: white, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        }
    }

    // MARK: - Sharpness

    func testASharpPhotoScoresHigherThanTheSameOneBlurred() throws {
        let sharp = try XCTUnwrap(CullingAnalyzer.quality(of: sharpImage()))
        let soft = try XCTUnwrap(CullingAnalyzer.quality(of: softImage()))
        XCTAssertGreaterThan(sharp.sharpness, soft.sharpness,
                             "blurring the same picture must lower its sharpness")
        XCTAssertGreaterThan(sharp.score, soft.score, "and must lower the overall score")
    }

    func testAFlatFieldHasNoSharpnessAndNoContrast() throws {
        let quality = try XCTUnwrap(CullingAnalyzer.quality(of: flatImage(0.5)))
        XCTAssertLessThan(quality.sharpness, 0.05, "there are no edges in a flat colour")
        XCTAssertLessThan(quality.contrast, 0.05)
    }

    func testSharpnessIsBoundedAndDefinedOnDegenerateInput() {
        XCTAssertEqual(CullingAnalyzer.sharpness(of: [], width: 0, height: 0), 0)
        XCTAssertEqual(CullingAnalyzer.sharpness(of: [0.5], width: 1, height: 1), 0,
                       "a one-pixel image has no neighbourhood to measure")
        let noisy = (0..<(64 * 64)).map { _ in Float.random(in: 0...1) }
        let value = CullingAnalyzer.sharpness(of: noisy, width: 64, height: 64)
        XCTAssertGreaterThan(value, 0)
        XCTAssertLessThanOrEqual(value, 1)
    }

    // MARK: - Exposure

    func testClippingIsMeasuredAtBothEnds() throws {
        let black = try XCTUnwrap(CullingAnalyzer.quality(of: flatImage(0)))
        let white = try XCTUnwrap(CullingAnalyzer.quality(of: flatImage(1)))
        let mid = try XCTUnwrap(CullingAnalyzer.quality(of: flatImage(0.5)))
        XCTAssertGreaterThan(black.clipping, 0.9, "a crushed frame is fully clipped")
        XCTAssertGreaterThan(white.clipping, 0.9, "so is a blown one")
        XCTAssertLessThan(mid.clipping, 0.05)
    }

    // MARK: - Scoring

    func testScoringPrefersSharpnessWhenThereAreNoFaces() {
        let sharp = PhotoQuality(sharpness: 0.9, faceQuality: nil, clipping: 0.1, contrast: 0.6, faceCount: 0)
        let soft = PhotoQuality(sharpness: 0.2, faceQuality: nil, clipping: 0.0, contrast: 0.9, faceCount: 0)
        XCTAssertGreaterThan(sharp.score, soft.score,
                             "sharpness is the fault that cannot be fixed later; exposure is a slider away")
    }

    /// A technically sharp photo of someone blinking is not the keeper.
    func testAGoodFaceOutweighsRawSharpness() {
        let blinking = PhotoQuality(sharpness: 0.95, faceQuality: 0.05, clipping: 0, contrast: 0.6, faceCount: 1)
        let looking = PhotoQuality(sharpness: 0.6, faceQuality: 0.9, clipping: 0, contrast: 0.6, faceCount: 1)
        XCTAssertGreaterThan(looking.score, blinking.score)
    }

    func testHeavyClippingCostsSomethingButIsNotFatal() {
        let clean = PhotoQuality(sharpness: 0.7, faceQuality: nil, clipping: 0, contrast: 0.6, faceCount: 0)
        let clipped = PhotoQuality(sharpness: 0.7, faceQuality: nil, clipping: 0.8, contrast: 0.6, faceCount: 0)
        XCTAssertGreaterThan(clean.score, clipped.score)
        XCTAssertGreaterThan(clipped.score, 0.3, "a clipped but sharp frame is still a candidate")
    }

    func testSummaryNamesTheWorstProblem() {
        XCTAssertEqual(PhotoQuality(sharpness: 0.8, faceQuality: 0.1, clipping: 0, contrast: 0.6, faceCount: 1).summary,
                       String(localized: "Faces look poor"))
        XCTAssertEqual(PhotoQuality(sharpness: 0.1, faceQuality: nil, clipping: 0, contrast: 0.6, faceCount: 0).summary,
                       String(localized: "Soft"))
        XCTAssertEqual(PhotoQuality(sharpness: 0.8, faceQuality: 0.8, clipping: 0, contrast: 0.6, faceCount: 1).summary,
                       String(localized: "Sharp, good faces"))
    }

    // MARK: - Grouping

    /// The clustering, over a stated distance matrix — no Vision involved,
    /// so this runs everywhere and says exactly what the rule is.
    private func grouping(_ matrix: [[Float?]], threshold: Float = 10) -> [Int] {
        CullingAnalyzer.group(count: matrix.count, threshold: threshold) { a, b in matrix[a][b] }
    }

    func testCloseNeighboursFormOneGroup() {
        let groups = grouping([[0, 2, 99],
                               [2, 0, 99],
                               [99, 99, 0]])
        XCTAssertEqual(groups[0], groups[1])
        XCTAssertNotEqual(groups[0], groups[2])
    }

    /// The first and last frames of a pan can be quite different while every
    /// neighbouring pair is nearly identical — they are still one burst.
    func testSingleLinkChainsThroughTheMiddleOfABurst() {
        let far: Float = 40
        let groups = grouping([[0, 5, far],
                               [5, 0, 5],
                               [far, 5, 0]])
        XCTAssertEqual(Set(groups).count, 1, "a chain of near-neighbours is one burst")
    }

    /// Vision failing on a photo must not make it everyone's duplicate.
    func testUnknownDistancesStayInGroupsOfTheirOwn() {
        let groups = grouping([[0, nil, nil],
                               [nil, 0, nil],
                               [nil, nil, 0]])
        XCTAssertEqual(Set(groups).count, 3, "\"unknown\" is not \"similar\"")
    }

    func testThresholdDecidesWhereTheLineIs() {
        let matrix: [[Float?]] = [[0, 8], [8, 0]]
        XCTAssertEqual(Set(CullingAnalyzer.group(count: 2, threshold: 10) { a, b in matrix[a][b] }).count, 1)
        XCTAssertEqual(Set(CullingAnalyzer.group(count: 2, threshold: 5) { a, b in matrix[a][b] }).count, 2)
    }

    func testGroupingAnEmptyListIsEmpty() {
        XCTAssertTrue(CullingAnalyzer.group(prints: []).isEmpty)
    }

    /// Feature prints are unavailable on the simulator, so this is skipped
    /// there rather than failed — but on a device it is the check that the
    /// real measure agrees with the threshold the grouping is tuned to.
    func testIdenticalPhotosAreCloseByTheRealMeasure() throws {
        guard let checks = CullingAnalyzer.featurePrint(of: sharpImage()),
              let checksAgain = CullingAnalyzer.featurePrint(of: sharpImage()),
              let flat = CullingAnalyzer.featurePrint(of: flatImage(0.5)) else {
            throw XCTSkip("Vision feature prints are unavailable here")
        }
        let same = try XCTUnwrap(CullingAnalyzer.distance(checks, checksAgain))
        let different = try XCTUnwrap(CullingAnalyzer.distance(checks, flat))
        // The simulator returns placeholder prints (identical distances for any pair), which
        // says nothing about the measure; real prints tell a flat image from a patterned one.
        try XCTSkipIf(different == same, "Vision feature prints are placeholders on this simulator")
        XCTAssertLessThan(same, CullingAnalyzer.duplicateDistance)
        XCTAssertGreaterThan(different, same)
    }

    // MARK: - Culling

    private func candidate(_ id: String, sharpness: Float) -> CullCandidate {
        CullCandidate(id: id, quality: PhotoQuality(sharpness: sharpness, faceQuality: nil,
                                                    clipping: 0, contrast: 0.6, faceCount: 0))
    }

    func testTheSharpestOfADuplicateSetIsTheKeeper() {
        let groups = CullingAnalyzer.cull([candidate("soft", sharpness: 0.2),
                                           candidate("sharp", sharpness: 0.9)],
                                          assignments: [0, 0])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].keeper?.id, "sharp")
        XCTAssertEqual(groups[0].rejects.map(\.id), ["soft"])
        XCTAssertTrue(groups[0].isDecision)
    }

    func testEveryGroupGetsExactlyOneKeeper() {
        let groups = CullingAnalyzer.cull([candidate("a", sharpness: 0.5),
                                           candidate("b", sharpness: 0.7),
                                           candidate("c", sharpness: 0.3)],
                                          assignments: [0, 0, 1])
        XCTAssertEqual(groups.count, 2)
        for group in groups {
            XCTAssertEqual(group.candidates.filter(\.isKeeper).count, 1,
                           "a group with no keeper would lose every photo in it")
        }
        XCTAssertEqual(groups[0].keeper?.id, "b")
    }

    /// A photo with no near-duplicates is not a decision — there is nothing
    /// to choose between, and showing it would be asking a question with one
    /// answer.
    func testALonePhotoIsNotADecision() {
        let groups = CullingAnalyzer.cull([candidate("only", sharpness: 0.5)], assignments: [0])
        XCTAssertEqual(groups.count, 1)
        XCTAssertFalse(groups[0].isDecision)
        XCTAssertEqual(groups[0].keeper?.id, "only")
    }

    func testMismatchedInputIsRefusedRatherThanGuessed() {
        XCTAssertTrue(CullingAnalyzer.cull([candidate("a", sharpness: 0.5)], prints: []).isEmpty)
        XCTAssertTrue(CullingAnalyzer.cull([candidate("a", sharpness: 0.5)], assignments: []).isEmpty)
    }
}
