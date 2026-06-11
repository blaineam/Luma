//
//  StyleSpotlightDonationTests.swift
//  LumaTests
//
//  Hermetic tests for the style Spotlight donation suite (StyleIndexer).
//  The CSSearchableIndex is mocked behind StyleSpotlightIndexing (Enter
//  Space pattern) and the edit pipeline behind StyleEditPipelineProtocol,
//  so no real Spotlight index, Metal, Photos, or disk is touched.
//
//  Covers the QA-board gaps:
//  - luma.spotlight.styles: donation on launch / style-list changes,
//    with title, keywords, and thumbnail.
//  - luma.names.rename-sticks: rename refreshes the donation (full
//    delete-then-donate, new title + keywords, no stale entries).
//

import XCTest
import CoreSpotlight
@testable import Luma

// MARK: - Mock searchable index

final class MockStyleSpotlightIndex: StyleSpotlightIndexing {
    /// Interleaved operation log, to assert delete-before-index ordering.
    private(set) var operations: [String] = []
    private(set) var deleteCallCount = 0
    private(set) var indexedBatches: [[StyleEntity]] = []

    var deleteError: Error?
    var indexError: Error?

    func deleteStyleEntities() async throws {
        deleteCallCount += 1
        operations.append("delete")
        if let deleteError { throw deleteError }
    }

    func indexStyleEntities(_ entities: [StyleEntity]) async throws {
        indexedBatches.append(entities)
        operations.append("index")
        if let indexError { throw indexError }
    }

    var lastBatch: [StyleEntity] { indexedBatches.last ?? [] }
}

// MARK: - Tests

final class StyleSpotlightDonationTests: XCTestCase {

    private var mockPipeline: MockEditPipeline!
    private var mockIndex: MockStyleSpotlightIndex!

    override func setUp() {
        super.setUp()
        mockPipeline = MockEditPipeline()
        mockIndex = MockStyleSpotlightIndex()
        EditPipelineProvider.make = { [unowned self] in self.mockPipeline }
    }

    override func tearDown() {
        EditPipelineProvider.make = { LumaEditPipeline() }
        super.tearDown()
    }

    private func seedTwoStyles() {
        mockPipeline.styles = [
            "styleA": TestImageFactory.createSolidColorImage(color: .orange, size: CGSize(width: 16, height: 16)),
            "styleB": TestImageFactory.createSolidColorImage(color: .blue, size: CGSize(width: 16, height: 16)),
        ]
        mockPipeline.metadata = [
            "styleA": StyleMetadata(title: "Sunset · Beach", titleSource: .generated, labels: ["sunset", "beach"]),
            "styleB": StyleMetadata(title: "Forest · Mist", titleSource: .generated, labels: ["forest", "mist"]),
        ]
    }

    // MARK: Donation on style add / launch

    func testReindex_donatesAllStylesWithTitles() async {
        seedTwoStyles()

        await StyleIndexer.reindex(into: mockIndex)

        XCTAssertEqual(mockIndex.indexedBatches.count, 1)
        let donated = mockIndex.lastBatch.sorted { $0.id < $1.id }
        XCTAssertEqual(donated.map(\.id), ["styleA", "styleB"])
        XCTAssertEqual(donated.map(\.name), ["Sunset · Beach", "Forest · Mist"])
    }

    func testReindex_deletesStaleEntriesBeforeDonating() async {
        seedTwoStyles()

        await StyleIndexer.reindex(into: mockIndex)

        // Full refresh: the old donation set is always purged first, so
        // renamed or deleted styles never leave stale Spotlight entries.
        XCTAssertEqual(mockIndex.operations, ["delete", "index"])
    }

    func testReindex_donationCarriesKeywordsAndThumbnail() async {
        seedTwoStyles()

        await StyleIndexer.reindex(into: mockIndex)

        guard let entity = mockIndex.lastBatch.first(where: { $0.id == "styleA" }) else {
            return XCTFail("styleA was not donated")
        }
        XCTAssertEqual(entity.keywords, ["sunset", "beach"])
        XCTAssertNotNil(entity.thumbnailData, "donation should carry a thumbnail")

        // The CSSearchableItemAttributeSet Spotlight actually receives:
        // searchable by title, label keywords, AND title components.
        let attributes = entity.attributeSet
        XCTAssertEqual(attributes.displayName, "Sunset · Beach")
        XCTAssertEqual(attributes.title, "Sunset · Beach")
        let keywords = Set(attributes.keywords ?? [])
        XCTAssertTrue(keywords.isSuperset(of: ["sunset", "beach", "Sunset", "Beach"]))
        XCTAssertNotNil(attributes.thumbnailData)
    }

    func testReindex_addingAStyle_nextDonationIncludesIt() async {
        seedTwoStyles()
        await StyleIndexer.reindex(into: mockIndex)

        mockPipeline.styles["styleC"] = TestImageFactory.createSolidColorImage(color: .green, size: CGSize(width: 16, height: 16))
        mockPipeline.metadata["styleC"] = StyleMetadata(title: "City · Night", titleSource: .generated, labels: ["city", "night"])
        await StyleIndexer.reindex(into: mockIndex)

        XCTAssertEqual(mockIndex.indexedBatches.count, 2)
        XCTAssertEqual(mockIndex.lastBatch.count, 3)
        XCTAssertTrue(mockIndex.lastBatch.contains { $0.id == "styleC" && $0.name == "City · Night" })
    }

    // MARK: Rename refresh (luma.names.rename-sticks)

    func testReindex_afterRename_redonatesWithNewTitleAndKeywords() async {
        seedTwoStyles()
        await StyleIndexer.reindex(into: mockIndex)

        // Simulate ContentView.renameStyle: the user title now beats the
        // generated one, then StyleIndexer.reindex() runs again.
        mockPipeline.metadata["styleA"] = StyleMetadata(title: "Golden Hour", titleSource: .user, labels: ["sunset", "beach"])
        await StyleIndexer.reindex(into: mockIndex)

        XCTAssertEqual(mockIndex.operations, ["delete", "index", "delete", "index"],
                       "rename must purge the old donation before re-donating")
        guard let renamed = mockIndex.lastBatch.first(where: { $0.id == "styleA" }) else {
            return XCTFail("renamed style was not re-donated")
        }
        XCTAssertEqual(renamed.name, "Golden Hour")
        let keywords = Set(renamed.attributeSet.keywords ?? [])
        XCTAssertTrue(keywords.contains("Golden Hour"),
                      "the new user title must become a Spotlight keyword")
        XCTAssertTrue(keywords.isSuperset(of: ["sunset", "beach"]),
                      "classification labels survive a rename")
        // No entity still carries the old title anywhere in the new batch.
        XCTAssertFalse(mockIndex.lastBatch.contains { $0.name == "Sunset · Beach" })
    }

    // MARK: Edge cases

    func testReindex_noStyles_purgesIndexAndDonatesNothing() async {
        await StyleIndexer.reindex(into: mockIndex)

        XCTAssertEqual(mockIndex.deleteCallCount, 1)
        XCTAssertTrue(mockIndex.indexedBatches.isEmpty,
                      "an empty style list must not donate an empty batch")
    }

    func testReindex_deleteFailure_stillDonatesFreshEntities() async {
        seedTwoStyles()
        mockIndex.deleteError = NSError(domain: "test", code: 1)

        await StyleIndexer.reindex(into: mockIndex)

        XCTAssertEqual(mockIndex.indexedBatches.count, 1,
                       "a failed purge must not block the fresh donation")
        XCTAssertEqual(mockIndex.lastBatch.count, 2)
    }
}
