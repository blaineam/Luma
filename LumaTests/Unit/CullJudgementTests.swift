//
//  CullJudgementTests.swift
//  LumaTests
//
//  How a photo is judged: the factor reweighting that stopped every
//  non-human photo from being a sharpness contest, plus composition,
//  expression, gaze and time-aware grouping.
//
//  Everything here is the pure-arithmetic half. Vision's detectors do not
//  run on the simulator, which is exactly why the judgement lives apart
//  from them.
//

import XCTest
import CoreGraphics
@testable import Luma

final class CullJudgementTests: XCTestCase {

    // MARK: - The pet bug

    private func pet(subjectSharp: Float, frameSharp: Float) -> PhotoQuality {
        PhotoQuality(sharpness: frameSharp,
                     subjectSharpness: subjectSharp,
                     eyeSharpness: subjectSharp,
                     motionBlur: 0,
                     composition: 0.7,
                     subjectCoverage: 0.3,
                     clipping: 0.02,
                     contrast: 0.7,
                     animalCount: 1,
                     hasSubject: true)
    }

    /// The bug this whole rework exists for: a photo whose background is
    /// crisp and whose pet is soft used to beat the reverse, because the
    /// only focus measure was over the whole frame.
    func testASharpSubjectBeatsASharpBackground() {
        let sharpPet = pet(subjectSharp: 0.85, frameSharp: 0.35)
        let sharpBackground = pet(subjectSharp: 0.2, frameSharp: 0.9)
        XCTAssertGreaterThan(sharpPet.score, sharpBackground.score,
                             "the subject being sharp is what makes it the keeper")
    }

    /// With no face, the old score was sharpness * 0.7 + exposure * 0.3 —
    /// a different scale from the one used for photos with faces. Factors
    /// are reweighted over what is present now, so both land in the same
    /// range.
    func testAPetPhotoIsNotJudgedOnASharpnessOnlyScale() {
        let quality = pet(subjectSharp: 0.8, frameSharp: 0.5)
        let names = quality.factors.map(\.name)
        XCTAssertGreaterThan(names.count, 3,
                             "a pet photo should be judged on more than focus and exposure")
        XCTAssertTrue(names.contains(String(localized: "Composition")))
        XCTAssertTrue(names.contains(String(localized: "Eyes")))
    }

    /// Eyes carry the most weight of the focus measures.
    func testEyeSharpnessOutweighsEverythingElseInFocus() {
        var sharpEyes = pet(subjectSharp: 0.5, frameSharp: 0.5)
        sharpEyes.eyeSharpness = 0.9
        var softEyes = pet(subjectSharp: 0.5, frameSharp: 0.5)
        softEyes.eyeSharpness = 0.15
        XCTAssertGreaterThan(sharpEyes.score - softEyes.score, 0.15,
                             "eyes should move the score decisively")
    }

    /// A landscape has no subject and should not be penalised for it.
    func testALandscapeIsJudgedOnTheFrameItself() {
        let landscape = PhotoQuality(sharpness: 0.8, clipping: 0.02, contrast: 0.7)
        let names = landscape.factors.map(\.name)
        XCTAssertTrue(names.contains(String(localized: "Focus")))
        XCTAssertFalse(names.contains(String(localized: "Subject focus")))
        XCTAssertFalse(names.contains(String(localized: "Expression")),
                       "no face means no expression factor, not a zero for it")
        XCTAssertGreaterThan(landscape.score, 0.6)
    }

    /// A missing factor must not act as a zero — that would make every
    /// landscape lose to every portrait.
    func testAMissingFactorIsAbsentNotZero() {
        let noFace = PhotoQuality(sharpness: 0.8, clipping: 0.02, contrast: 0.7)
        var withPerfectFace = noFace
        withPerfectFace.faceQuality = 1
        withPerfectFace.expression = 1
        withPerfectFace.gaze = 1
        // Adding good faces should raise the score; it should not be the
        // case that the absence was already scoring zero.
        XCTAssertGreaterThan(withPerfectFace.score, noFace.score)
        XCTAssertGreaterThan(noFace.score, 0.55,
                             "a good landscape should score well on its own terms")
    }

    func testMotionBlurCountsAgainstAFrame() {
        var still = pet(subjectSharp: 0.7, frameSharp: 0.7)
        still.motionBlur = 0
        var smeared = pet(subjectSharp: 0.7, frameSharp: 0.7)
        smeared.motionBlur = 0.9
        XCTAssertGreaterThan(still.score, smeared.score)
        XCTAssertEqual(smeared.summary, String(localized: "Motion blur"))
    }

    func testClosedEyesAreCalledOut() {
        var blinking = PhotoQuality(sharpness: 0.8, subjectSharpness: 0.8, eyeSharpness: 0.7,
                                    faceQuality: 0.6, expression: 0.1,
                                    clipping: 0.02, contrast: 0.7,
                                    faceCount: 1, hasSubject: true)
        blinking.gaze = 0.8
        XCTAssertEqual(blinking.summary, String(localized: "Eyes closed"))
    }

    // MARK: - Composition

    func testASubjectFillingTheFrameSensiblyBeatsASpeckAndACrop() {
        let centred = CGRect(x: 0.35, y: 0.35, width: 0.3, height: 0.3)
        let good = SubjectAnalysis.composition(subject: centred, coverage: 0.09)
        let speck = SubjectAnalysis.composition(
            subject: CGRect(x: 0.48, y: 0.48, width: 0.04, height: 0.04), coverage: 0.0016)
        XCTAssertGreaterThan(good, speck)
    }

    /// A large subject running off the edge is the fault people notice
    /// first in their own photos.
    func testASubjectCutOffAtTheEdgeScoresWorse() {
        let whole = SubjectAnalysis.composition(
            subject: CGRect(x: 0.3, y: 0.2, width: 0.4, height: 0.5), coverage: 0.2)
        let clipped = SubjectAnalysis.composition(
            subject: CGRect(x: 0.3, y: 0.55, width: 0.4, height: 0.5), coverage: 0.2)
        XCTAssertGreaterThan(whole, clipped)
    }

    /// Centred and on-thirds are both compositions; halfway between is the
    /// one that reads as an accident.
    func testCentredAndThirdsBothScoreWell() {
        let size = CGSize(width: 0.2, height: 0.2)
        func at(_ x: CGFloat, _ y: CGFloat) -> Float {
            SubjectAnalysis.composition(
                subject: CGRect(x: x - size.width / 2, y: y - size.height / 2,
                                width: size.width, height: size.height),
                coverage: 0.04)
        }
        let centred = at(0.5, 0.5)
        let thirds = at(1.0 / 3, 1.0 / 3)
        let between = at(0.42, 0.18)
        XCTAssertGreaterThan(centred, between)
        XCTAssertGreaterThan(thirds, between)
    }

    // MARK: - Expression and gaze

    func testOpenEyesBeatClosedOnes() {
        let open = SubjectAnalysis.expression(eyeOpenness: 0.9, smile: 0.5)
        let shut = SubjectAnalysis.expression(eyeOpenness: 0.05, smile: 0.9)
        XCTAssertNotNil(open)
        XCTAssertNotNil(shut)
        XCTAssertGreaterThan(open!, shut!, "a closed-eyed smile is not the keeper")
    }

    func testExpressionIsNilWhenNothingWasMeasured() {
        XCTAssertNil(SubjectAnalysis.expression(eyeOpenness: nil, smile: nil))
        XCTAssertNotNil(SubjectAnalysis.expression(eyeOpenness: 0.5, smile: nil))
    }

    func testFacingTheCameraScoresHighest() {
        let facing = try? XCTUnwrap(SubjectAnalysis.gaze(yaw: 0, roll: 0))
        let turned = SubjectAnalysis.gaze(yaw: .pi / 4, roll: 0)
        XCTAssertNotNil(facing)
        XCTAssertEqual(facing ?? 0, 1, accuracy: 0.0001)
        XCTAssertNotNil(turned)
        XCTAssertLessThan(turned!, 0.4)
        XCTAssertNil(SubjectAnalysis.gaze(yaw: nil, roll: nil))
    }

    /// A slight turn is flattering, not a fault — the falloff should be
    /// gentle near zero rather than punishing anything but a mugshot.
    func testASlightTurnIsBarelyPenalised() {
        let slight = SubjectAnalysis.gaze(yaw: .pi / 24, roll: 0)
        XCTAssertNotNil(slight)
        XCTAssertGreaterThan(slight!, 0.85)
    }

    // MARK: - Animal head region

    func testAnAnimalsHeadRegionStaysInsideItsBox() {
        let box = CGRect(x: 0.2, y: 0.3, width: 0.3, height: 0.5)
        let head = SubjectAnalysis.animalHeadRegion(in: box)
        XCTAssertTrue(box.contains(head.insetBy(dx: 0.0001, dy: 0.0001)))
        XCTAssertLessThan(head.midY, box.midY, "the head is the upper end")
    }

    // MARK: - Grouping

    /// The whole-day complaint: appearance alone chains similar scenes
    /// hours apart into one group with a single keeper standing for the
    /// afternoon.
    func testPhotosThatLookAlikeHoursApartAreNotOneGroup() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let dates: [Date?] = [base, base.addingTimeInterval(3), base.addingTimeInterval(7200)]
        // Everything looks identical.
        let assignments = CullingAnalyzer.group(count: 3, threshold: 12) { a, b in
            _ = (a, b)
            return 1
        }
        XCTAssertEqual(Set(assignments).count, 1, "appearance alone merges all three")

        let timed = CullingAnalyzer.group(count: 3, threshold: 12) { a, b in
            guard let first = dates[a], let second = dates[b],
                  abs(first.timeIntervalSince(second)) <= CullingAnalyzer.sameMomentInterval else {
                return nil
            }
            return 1
        }
        XCTAssertEqual(Set(timed).count, 2, "the photo two hours later is its own moment")
    }

    func testAManualPickSurvivesRegrouping() {
        func candidate(_ id: String, score: Float, manual: Bool = false) -> CullCandidate {
            CullCandidate(id: id,
                          quality: PhotoQuality(sharpness: score, clipping: 0, contrast: score),
                          isManualPick: manual)
        }
        // The lower-scoring frame was chosen by hand.
        let candidates = [candidate("a", score: 0.9), candidate("b", score: 0.3, manual: true)]
        let groups = CullingAnalyzer.cull(candidates, assignments: [0, 0])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].keeper?.id, "b",
                       "re-analysing must not overrule a decision already taken")
    }

    func testACloseCallIsFlagged() {
        func candidate(_ id: String, score: Float) -> CullCandidate {
            CullCandidate(id: id,
                          quality: PhotoQuality(sharpness: score, clipping: 0, contrast: score))
        }
        let tied = CullingAnalyzer.cull([candidate("a", score: 0.80), candidate("b", score: 0.81)],
                                        assignments: [0, 0])
        XCTAssertTrue(tied[0].isCloseCall)

        let clear = CullingAnalyzer.cull([candidate("a", score: 0.9), candidate("b", score: 0.2)],
                                         assignments: [0, 0])
        XCTAssertFalse(clear[0].isCloseCall)
    }

    func testRankedIsBestFirst() {
        func candidate(_ id: String, score: Float) -> CullCandidate {
            CullCandidate(id: id,
                          quality: PhotoQuality(sharpness: score, clipping: 0, contrast: score))
        }
        let group = CullGroup(id: 0, candidates: [candidate("a", score: 0.2),
                                                  candidate("b", score: 0.9),
                                                  candidate("c", score: 0.5)])
        XCTAssertEqual(group.ranked.map(\.id), ["b", "c", "a"])
    }

    // MARK: - Directional blur

    /// A horizontal smear should read as motion; an evenly detailed patch
    /// should not.
    func testDirectionalBlurSeparatesSmearFromDetail() {
        let side = 64
        var smeared = [Float](repeating: 0, count: side * side)
        var detailed = [Float](repeating: 0, count: side * side)
        for y in 0..<side {
            for x in 0..<side {
                // Horizontal bands: strong vertical gradient, none horizontal.
                smeared[y * side + x] = (y / 2) % 2 == 0 ? 0.25 : 0.75
                // A checker varies in every direction.
                detailed[y * side + x] = ((x / 2) + (y / 2)) % 2 == 0 ? 0.25 : 0.75
            }
        }
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        let smearScore = CullingAnalyzer.directionalBlur(of: smeared, width: side, height: side, region: whole)
        let detailScore = CullingAnalyzer.directionalBlur(of: detailed, width: side, height: side, region: whole)
        XCTAssertGreaterThan(smearScore, detailScore)
    }

    /// A flat region has no gradient in any direction, and the ratio of two
    /// near-zero numbers is noise. It must not report motion.
    func testAFlatRegionReportsNoMotion() {
        let side = 32
        let flat = [Float](repeating: 0.5, count: side * side)
        let score = CullingAnalyzer.directionalBlur(of: flat, width: side, height: side,
                                                    region: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(score, 0, accuracy: 0.0001)
    }

    // MARK: - Region sharpness

    func testRegionSharpnessSeesOnlyItsRegion() {
        let side = 64
        var buffer = [Float](repeating: 0.5, count: side * side)
        // Detail confined to the right half.
        for y in 0..<side {
            for x in (side / 2)..<side {
                buffer[y * side + x] = (x % 2 == 0) ? 0.1 : 0.9
            }
        }
        let left = CullingAnalyzer.sharpness(of: buffer, width: side, height: side,
                                             region: CGRect(x: 0, y: 0, width: 0.45, height: 1))
        let right = CullingAnalyzer.sharpness(of: buffer, width: side, height: side,
                                              region: CGRect(x: 0.55, y: 0, width: 0.45, height: 1))
        XCTAssertGreaterThan(right, left)
        XCTAssertLessThan(left, 0.1)
    }
}
