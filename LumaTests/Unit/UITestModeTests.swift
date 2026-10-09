//
//  UITestModeTests.swift
//  LumaTests
//
//  The UI tests' launch mode must never point at the owner's real library or
//  settings — on the Mac an unsigned build is not sandboxed, and the real App
//  Group folder and defaults are right there. These pin where the scratch
//  locations are, and exercise the fixtures the mode seeds.
//

import XCTest
import UIKit
@testable import Luma

final class UITestModeTests: XCTestCase {

    func testTheModeIsOffUnlessTheUITestsAskForIt() {
        // The unit-test host is launched without -LumaUITestMode.
        XCTAssertFalse(UITestMode.isActive)
        XCTAssertFalse(UITestMode.resetsState)
        XCTAssertFalse(UITestMode.seedsStyles)
        XCTAssertFalse(UITestMode.opensBoard)
        XCTAssertFalse(UITestMode.showsEmptyWall)
        XCTAssertFalse(UITestMode.deniesPhotos)
        XCTAssertFalse(UITestMode.failsSaves)
        XCTAssertNil(UITestMode.requestedEditPickerStyle)
    }

    func testTheScratchStoreIsNeverTheRealLibrary() {
        let scratch = UITestMode.storageRoot.standardizedFileURL.path
        let temporary = FileManager.default.temporaryDirectory.standardizedFileURL.path
        XCTAssertTrue(scratch.hasPrefix(temporary), "the UI-test store lives in the temporary directory")
        XCTAssertFalse(scratch.contains("Group Containers"), "never in an App Group container")
        if let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: LumaStorage.appGroupIdentifier) {
            XCTAssertFalse(scratch.hasPrefix(shared.standardizedFileURL.path))
        }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        XCTAssertNotEqual(UITestMode.storageRoot.standardizedFileURL, documents.standardizedFileURL)
        XCTAssertNotEqual(UITestMode.storageRoot.standardizedFileURL, LumaStorage.testRoot.standardizedFileURL,
                          "and separate from the unit tests' own scratch store")
    }

    func testTheScratchDefaultsAreTheirOwnSuite() {
        XCTAssertNotEqual(UITestMode.defaultsSuiteName, Bundle.main.bundleIdentifier)
        XCTAssertNotEqual(UITestMode.defaultsSuiteName, "com.blainemiller.Luma")
        XCTAssertNotEqual(UITestMode.defaultsSuiteName, LumaStorage.appGroupIdentifier)
        XCTAssertTrue(UITestMode.defaultsSuiteName.hasSuffix(".uitest"))
    }

    func testPrepareDoesNothingOutsideTheMode() {
        let before = LumaSettings.defaults
        UITestFixtures.prepare()
        XCTAssertTrue(LumaSettings.defaults === before, "settings stay where they were")
        XCTAssertTrue(UIView.areAnimationsEnabled, "animations stay on")
    }

    func testSeededStylesCarryFixedTitles() {
        ImageManager.clearImagesOnDisk(folderName: LumaStorage.styleFolder)
        defer { ImageManager.clearImagesOnDisk(folderName: LumaStorage.styleFolder) }
        UITestFixtures.seedStyles()
        let metadata = ImageManager.styleMetadata(folderName: LumaStorage.styleFolder)
        XCTAssertEqual(Set(metadata.keys), Set(UITestFixtures.styles.map(\.id)))
        for style in UITestFixtures.styles {
            XCTAssertEqual(metadata[style.id]?.title, style.title)
            XCTAssertEqual(metadata[style.id]?.titleSource, .user)
        }
        // Seeding again does not duplicate or rename anything.
        UITestFixtures.seedStyles()
        XCTAssertEqual(ImageManager.styleIds(folderName: LumaStorage.styleFolder).count, UITestFixtures.styles.count)

        ImageManager.setStyleTitle("Changed", source: .user, for: "uitest-style-1", folderName: LumaStorage.styleFolder)
        UITestFixtures.titleStyles(["uitest-style-1", "not-a-fixture"])
        XCTAssertEqual(ImageManager.styleMetadata(folderName: LumaStorage.styleFolder)["uitest-style-1"]?.title, "Golden Hour")
    }

    func testTheBoardIsFinishedWorkBackedByFiles() {
        let board = UITestFixtures.board()
        defer {
            ImageManager.clearImagesOnDisk(folderName: "edits")
            ImageManager.clearImagesOnDisk(folderName: "developed")
        }
        XCTAssertEqual(board.count, 3)
        for card in board {
            XCTAssertTrue(card.isDeveloped)
            XCTAssertNil(card.assetId, "nothing on the board refers to the Photos library")
            XCTAssertFalse(card.recipe.isIdentity, "every card has something to export")
            XCTAssertNotNil(UITestFixtures.original(for: card), "the editor reads the photo from disk")
            XCTAssertNotNil(StudioSource.source(for: card))
        }
        XCTAssertEqual(board[1].recipe.activeLayers.count, 1, "one card carries a mask")
        XCTAssertTrue(EditCard.exportMessage(for: board[1].recipe).contains("masks"))
        XCTAssertEqual(board.map(\.refId), UITestFixtures.styles.map(\.id))
    }

    func testCullSampleIdentifiersMapToTheBundledBurst() {
        XCTAssertNotNil(UITestFixtures.cullImage(for: "sample-0-0"))
        XCTAssertNotNil(UITestFixtures.cullImage(for: "sample-1-2"))
        XCTAssertNil(UITestFixtures.cullImage(for: "sample-2-0"), "only two subjects")
        XCTAssertNil(UITestFixtures.cullImage(for: "sample-x-0"))
        XCTAssertNil(UITestFixtures.cullImage(for: "photo-0-0"))
        XCTAssertNil(UITestFixtures.cullImage(for: "sample"))
    }

    func testTheStandInCullLibraryFilesEverything() {
        let library = UITestFixtures.CullLibrary()
        let favourited = expectation(description: "favourite")
        library.favourite(ids: ["a", "b"]) { count in
            XCTAssertEqual(count, 2)
            favourited.fulfill()
        }
        let added = expectation(description: "album")
        library.addPhotos(ids: ["a"], toAlbum: "Picks") { ok in
            XCTAssertTrue(ok)
            added.fulfill()
        }
        wait(for: [favourited, added], timeout: 5)

        let filed = expectation(description: "filed")
        CullFiler.file(keepers: ["a"], rejects: ["b"], options: CullTagOptions(),
                       names: (keepers: "Picks", rejects: "Rest"), library: library) { result in
            XCTAssertEqual(result.keepersTagged, 1)
            XCTAssertNil(result.failure)
            filed.fulfill()
        }
        wait(for: [filed], timeout: 5)
    }

    func testTheSaveFailureReadsAsASaveFailure() {
        XCTAssertEqual(UITestFixtures.saveError.errorDescription, "Luma couldn't save the edit: UI test")
    }
}
