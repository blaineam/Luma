//
//  PhotoStyleProcessingTests.swift
//  LumaTests
//
//  The main workflow: `PhotoStyleModel.processItems` takes each new card,
//  auto-matches a style from the library when it has none, fits the look as
//  a recipe and develops it. The originals and the style library are
//  injected, so this runs the real matcher, solver and renderer over
//  fixtures with no Photos library involved.
//

import XCTest
@testable import Luma

final class PhotoStyleProcessingTests: XCTestCase {

    private var model: PhotoStyleModel!
    private var originals: [UUID: UIImage] = [:]

    override func setUp() {
        super.setUp()
        model = PhotoStyleModel()
        originals = [:]
        let lookup = { [unowned self] (style: PhotoStyle) in self.originals[style.id] }
        model.originalProvider = lookup
    }

    override func tearDown() {
        for card in model.results {
            _ = ImageManager.removeImageFromDisk(id: card.id.uuidString, folderName: "edits")
            _ = ImageManager.removeImageFromDisk(id: card.id.uuidString, folderName: "developed")
        }
        model = nil
        originals = [:]
        super.tearDown()
    }

    // MARK: - Fixtures

    private let warmStyle = TestImageFactory.createGradientImage(
        startColor: UIColor(red: 0.95, green: 0.55, blue: 0.2, alpha: 1),
        endColor: UIColor(red: 0.6, green: 0.3, blue: 0.1, alpha: 1),
        size: CGSize(width: 96, height: 64))
    private let coolStyle = TestImageFactory.createGradientImage(
        startColor: UIColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1),
        endColor: UIColor(red: 0.05, green: 0.1, blue: 0.4, alpha: 1),
        size: CGSize(width: 96, height: 64))

    private func photo() -> UIImage {
        TestImageFactory.createGradientImage(startColor: UIColor(white: 0.25, alpha: 1),
                                             endColor: UIColor(white: 0.7, alpha: 1),
                                             size: CGSize(width: 120, height: 80))
    }

    /// Adds a card synchronously (the model's own `append` hops to main).
    @discardableResult
    private func addCard(ref: UIImage? = nil, refId: String? = nil,
                         cantRef: Bool = false, cantDevelop: Bool = false,
                         original: UIImage? = nil) -> UUID {
        let card = PhotoStyle(refId: refId, ref: ref, cantRef: cantRef, cantDevelop: cantDevelop)
        model.results.append(card)
        if let original { originals[card.id] = original }
        return card.id
    }

    private func card(_ id: UUID) -> PhotoStyle? { model.get(id: id) }

    /// Waits until processing has finished and `settled` holds.
    private func waitUntil(_ settled: @escaping () -> Bool, timeout: TimeInterval = 90) {
        let done = XCTNSPredicateExpectation(predicate: NSPredicate { [unowned self] _, _ in
            !self.model.isProcessing && settled()
        }, object: nil)
        wait(for: [done], timeout: timeout)
    }

    // MARK: - Tests

    func testANewCardIsMatchedFittedAndDeveloped() throws {
        model.styleLibraryProvider = { ["warm": self.warmStyle] }
        let id = addCard(original: photo())

        model.processItems()
        waitUntil { self.card(id)?.developed != nil || self.card(id)?.cantDevelop == true }

        let processed = try XCTUnwrap(card(id))
        XCTAssertEqual(processed.refId, "warm", "auto-matched from the library")
        XCTAssertNotNil(processed.ref)
        XCTAssertNotNil(processed.developed, "developed rather than marked undevelopable")
        XCTAssertFalse(processed.cantRef)
        XCTAssertFalse(processed.recipe.isIdentity, "a warm style against a grey photo fits a real recipe")
        XCTAssertFalse(model.isProcessing)
    }

    func testAutoMatchPicksTheClosestStyle() throws {
        model.styleLibraryProvider = { ["warm": self.warmStyle, "cool": self.coolStyle] }
        let warmish = TestImageFactory.createGradientImage(startColor: UIColor(red: 0.9, green: 0.5, blue: 0.25, alpha: 1),
                                                           endColor: UIColor(red: 0.55, green: 0.3, blue: 0.15, alpha: 1),
                                                           size: CGSize(width: 120, height: 80))
        let id = addCard(original: warmish)
        model.processItems()
        waitUntil { self.card(id)?.ref != nil || self.card(id)?.cantRef == true }
        XCTAssertEqual(card(id)?.refId, "warm")
    }

    func testACardThatAlreadyHasAStyleKeepsIt() throws {
        model.styleLibraryProvider = { ["warm": self.warmStyle] }
        let id = addCard(ref: coolStyle, refId: "chosen", original: photo())
        model.processItems()
        waitUntil { self.card(id)?.developed != nil || self.card(id)?.cantDevelop == true }
        XCTAssertEqual(card(id)?.refId, "chosen", "a style the person chose is never replaced by auto-match")
        XCTAssertNotNil(card(id)?.developed)
    }

    func testAnEmptyStyleLibraryMarksTheCardUnmatchable() throws {
        model.styleLibraryProvider = { [:] }
        let id = addCard(original: photo())
        model.processItems()
        waitUntil { self.card(id)?.cantRef == true }
        XCTAssertNil(card(id)?.ref)
        XCTAssertNil(card(id)?.developed)
        XCTAssertNil(card(id)?.refId)
    }

    func testFinishedAndGivenUpCardsAreSkipped() {
        model.styleLibraryProvider = { ["warm": self.warmStyle] }
        var asked: [UUID] = []
        let gaveUp = addCard(cantRef: true, cantDevelop: true, original: photo())
        let lookup = { [unowned self] (style: PhotoStyle) -> UIImage? in
            asked.append(style.id)
            return self.originals[style.id]
        }
        model.originalProvider = lookup
        let fresh = addCard(original: photo())

        XCTAssertEqual(model.getUnprocessed().map(\.id), [fresh])
        model.processItems()
        waitUntil { self.card(fresh)?.developed != nil || self.card(fresh)?.cantDevelop == true }
        XCTAssertEqual(asked, [fresh], "a card already given up on is not fetched again")
        XCTAssertNil(card(gaveUp)?.developed)
    }

    func testNothingToProcessDoesNothing() {
        var asked = false
        model.originalProvider = { _ in asked = true; return nil }
        model.processItems()
        XCTAssertFalse(model.isProcessing)
        XCTAssertFalse(asked)
    }

    /// A card whose original cannot be fetched (deleted from the library,
    /// say) must not leave the model stuck "processing".
    func testAnUnreadableOriginalDoesNotWedgeProcessing() {
        model.styleLibraryProvider = { ["warm": self.warmStyle] }
        let good = addCard(original: photo())
        _ = addCard(original: nil)
        model.processItems()
        waitUntil { self.card(good)?.developed != nil || self.card(good)?.cantDevelop == true }
        XCTAssertFalse(model.isProcessing)
    }

    /// The develop is saved to disk under the card's id so a relaunch can
    /// show it without re-solving.
    func testTheDevelopedPictureIsKeptOnDisk() throws {
        model.styleLibraryProvider = { ["warm": self.warmStyle] }
        let id = addCard(original: photo())
        model.processItems()
        waitUntil { self.card(id)?.developed != nil || self.card(id)?.cantDevelop == true }
        let onDisk = ImageManager.loadImagesFromDisk(folderName: "developed", ids: [id.uuidString])
        XCTAssertNotNil(onDisk[id.uuidString])
        let edit = ImageManager.loadImagesFromDisk(folderName: "edits", ids: [id.uuidString])
        XCTAssertNotNil(edit[id.uuidString], "and the original it was developed from")
    }
}
