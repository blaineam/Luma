//
//  PhotoStudioReturnTests.swift
//  LumaTests
//
//  The way back from Ari's Photo Studio: which return URLs land, which are
//  thrown away, and that the returned picture reaches exactly one card,
//  once. Plus `StudioSource`, which keeps that picture as the card's source
//  across launches.
//
//  Runs against a temporary folder standing in for the shared App Group
//  container and a private UserDefaults suite, so it needs no entitlements.
//

import XCTest
@testable import Luma

@MainActor
final class PhotoStudioReturnTests: XCTestCase {

    private var container: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var studioReturn: PhotoStudioReturn!

    override func setUpWithError() throws {
        try super.setUpWithError()
        container = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoStudioReturnTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        PhotoStudioHandoff.containerOverride = container
        suiteName = "PhotoStudioReturnTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        studioReturn = PhotoStudioReturn(defaults: defaults)
    }

    override func tearDownWithError() throws {
        PhotoStudioHandoff.containerOverride = nil
        try? FileManager.default.removeItem(at: container)
        defaults.removePersistentDomain(forName: suiteName)
        studioReturn = nil
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private var handoffFolder: URL { container.appendingPathComponent("PhotoStudioHandoff", isDirectory: true) }

    private func image(_ color: UIColor, _ width: CGFloat = 40, _ height: CGFloat = 30) -> UIImage {
        TestImageFactory.createSolidColorImage(color: color, size: CGSize(width: width, height: height))
    }

    /// Sends a frame out, as the editor does.
    private func sendOut(from card: UUID) throws -> String {
        let handoff = try PhotoStudioHandoff.prepare(image(.gray))
        studioReturn.willHandOff(handoff: handoff.id, from: card)
        return handoff.id
    }

    /// What Ari writes beside the frame before opening the return URL.
    private func ariWritesResult(for id: String, _ picture: UIImage) throws {
        try FileManager.default.createDirectory(at: handoffFolder, withIntermediateDirectories: true)
        let data = try XCTUnwrap(picture.jpegData(compressionQuality: 0.9))
        try data.write(to: handoffFolder.appendingPathComponent("\(id)-result.heic"))
    }

    private func returnURL(_ id: String) throws -> URL {
        try XCTUnwrap(URL(string: "luma://photo-studio-return?handoff=\(id)"))
    }

    private func resultExists(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: handoffFolder.appendingPathComponent("\(id)-result.heic").path)
    }

    // MARK: - Receiving

    func testAURLThatIsNotAReturnIsIgnored() throws {
        let card = UUID()
        let id = try sendOut(from: card)
        XCTAssertFalse(studioReturn.receive(try XCTUnwrap(URL(string: "https://example.com/?handoff=\(id)"))))
        XCTAssertFalse(studioReturn.receive(try XCTUnwrap(URL(string: "luma://other?handoff=\(id)"))))
        XCTAssertEqual(studioReturn.pending?.handoff, id, "an unrelated URL leaves the handoff in flight")
    }

    /// A return this launch did not send — Luma was terminated in between,
    /// say. Its files are cleared, since there is no edit to put them in.
    func testAStrayReturnIsRefusedAndItsFilesCleared() throws {
        let card = UUID()
        let mine = try sendOut(from: card)
        let stray = UUID().uuidString
        try ariWritesResult(for: stray, image(.red))

        XCTAssertFalse(studioReturn.receive(try returnURL(stray)))
        XCTAssertFalse(resultExists(stray), "the stray result is claimed and deleted")
        XCTAssertNil(studioReturn.returned)
        XCTAssertEqual(studioReturn.pending?.handoff, mine, "and the real handoff is still waiting")
    }

    func testAReturnWithNothingWaitingKeepsTheHandoffPending() throws {
        let card = UUID()
        let id = try sendOut(from: card)
        // Went to Ari, changed their mind, came back by hand: no result file.
        XCTAssertFalse(studioReturn.receive(try returnURL(id)))
        XCTAssertNil(studioReturn.returned)
        XCTAssertEqual(studioReturn.pending?.handoff, id)
        XCTAssertEqual(studioReturn.pending?.card, card)
    }

    func testASuccessfulReturnLandsWithTheSendingCardAndClearsPending() throws {
        let card = UUID()
        let id = try sendOut(from: card)
        try ariWritesResult(for: id, image(.green, 64, 48))

        XCTAssertTrue(studioReturn.receive(try returnURL(id)))
        XCTAssertEqual(studioReturn.returned?.card, card)
        let size = try XCTUnwrap(studioReturn.returned?.image).size
        XCTAssertEqual(size.width / size.height, 64.0 / 48.0, accuracy: 0.01)
        XCTAssertNil(studioReturn.pending, "nothing is in flight any more")
        XCTAssertFalse(resultExists(id), "the handover files are cleared once read")
        XCTAssertFalse(FileManager.default.fileExists(atPath: handoffFolder.appendingPathComponent("\(id).json").path))
    }

    /// iOS may close Luma while you are in Ari; the return then arrives at a
    /// fresh launch and must still know where it belongs.
    func testTheHandoffInFlightSurvivesARelaunch() throws {
        let card = UUID()
        let id = try sendOut(from: card)
        try ariWritesResult(for: id, image(.blue))

        let relaunched = PhotoStudioReturn(defaults: defaults)
        XCTAssertTrue(relaunched.receive(try returnURL(id)))
        XCTAssertNotNil(relaunched.take(for: card))
    }

    // MARK: - Taking

    func testAnotherCardCannotTakeItAndDoesNotConsumeIt() throws {
        let card = UUID()
        let id = try sendOut(from: card)
        try ariWritesResult(for: id, image(.green))
        XCTAssertTrue(studioReturn.receive(try returnURL(id)))

        XCTAssertNil(studioReturn.take(for: UUID()))
        XCTAssertNotNil(studioReturn.returned, "a wrong card's attempt leaves it for the right one")
        XCTAssertNotNil(studioReturn.take(for: card))
    }

    func testItIsTakenExactlyOnce() throws {
        let card = UUID()
        let id = try sendOut(from: card)
        try ariWritesResult(for: id, image(.green))
        XCTAssertTrue(studioReturn.receive(try returnURL(id)))

        XCTAssertNotNil(studioReturn.take(for: card))
        XCTAssertNil(studioReturn.take(for: card))
        XCTAssertNil(studioReturn.returned)
    }

    func testNothingToTakeBeforeAnythingReturns() {
        XCTAssertNil(studioReturn.take(for: UUID()))
    }
}

/// The returned picture, kept as the card's source.
final class StudioSourceTests: XCTestCase {

    private var cards: [UUID] = []

    override func tearDown() {
        cards.forEach(StudioSource.forget)
        cards = []
        super.tearDown()
    }

    private func newCard() -> UUID {
        let card = UUID()
        cards.append(card)
        return card
    }

    func testStoreThenLoadGivesThePictureBack() throws {
        let card = newCard()
        let picture = TestImageFactory.createSolidColorImage(color: .red, size: CGSize(width: 48, height: 32))
        StudioSource.store(picture, for: card)
        let loaded = try XCTUnwrap(StudioSource.load(for: card))
        XCTAssertEqual(loaded.size.width / loaded.size.height, 1.5, accuracy: 0.01)
    }

    func testNothingStoredLoadsNil() {
        XCTAssertNil(StudioSource.load(for: newCard()))
    }

    func testForgetRemovesOnlyThatCard() {
        let a = newCard(), b = newCard()
        let picture = TestImageFactory.createSolidColorImage(color: .blue, size: CGSize(width: 20, height: 20))
        StudioSource.store(picture, for: a)
        StudioSource.store(picture, for: b)
        StudioSource.forget(a)
        XCTAssertNil(StudioSource.load(for: a))
        XCTAssertNotNil(StudioSource.load(for: b))
    }

    func testForgetAllClearsEveryCard() {
        let a = newCard(), b = newCard()
        let picture = TestImageFactory.createSolidColorImage(color: .blue, size: CGSize(width: 20, height: 20))
        StudioSource.store(picture, for: a)
        StudioSource.store(picture, for: b)
        StudioSource.forgetAll()
        XCTAssertNil(StudioSource.load(for: a))
        XCTAssertNil(StudioSource.load(for: b))
    }

    /// The card's source prefers Ari's picture over the working copy.
    func testTheReturnedPictureIsTheCardsSource() throws {
        let card = newCard()
        let returned = TestImageFactory.createSolidColorImage(color: .green, size: CGSize(width: 30, height: 60))
        StudioSource.store(returned, for: card)
        let style = PhotoStyle(id: card,
                               edit: TestImageFactory.createSolidColorImage(color: .red, size: CGSize(width: 60, height: 30)))
        let source = try XCTUnwrap(StudioSource.source(for: style))
        XCTAssertLessThan(source.size.width, source.size.height, "the portrait returned frame, not the landscape edit")
    }

    func testWithoutAReturnTheWorkingCopyIsTheSource() throws {
        let card = newCard()
        let edit = TestImageFactory.createSolidColorImage(color: .red, size: CGSize(width: 60, height: 30))
        let style = PhotoStyle(id: card, edit: edit)
        let source = try XCTUnwrap(StudioSource.source(for: style))
        XCTAssertGreaterThan(source.size.width, source.size.height)
    }
}
