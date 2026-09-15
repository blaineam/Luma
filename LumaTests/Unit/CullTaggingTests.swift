//
//  CullTaggingTests.swift
//  LumaTests
//
//  Where a cull result goes, and what it leaves alone.
//

import XCTest
@testable import Luma

final class CullTaggingTests: XCTestCase {

    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        defaults = UserDefaults(suiteName: "CullTaggingTests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: defaults.description)
        defaults = nil
    }

    // MARK: - Defaults

    /// Favourites is a signal the person maintains themselves. A culling
    /// tool that fills it with every burst it touched has taken something
    /// over rather than helped.
    func testFavouritingIsOffByDefault() {
        XCTAssertFalse(CullTagOptions().favouriteKeepers)
    }

    /// One album per cull is tidy for a week and unusable by the end of a
    /// month.
    func testPerSessionAlbumsAreOffByDefault() {
        XCTAssertFalse(CullTagOptions().separateAlbumPerSession)
    }

    func testAlbumsAreOnByDefaultBecauseThatIsThePoint() {
        let options = CullTagOptions()
        XCTAssertTrue(options.tagKeepers)
        XCTAssertTrue(options.tagRejects)
        XCTAssertTrue(options.changesAnything)
    }

    func testTurningEverythingOffChangesNothing() {
        var options = CullTagOptions()
        options.tagKeepers = false
        options.tagRejects = false
        options.favouriteKeepers = false
        XCTAssertFalse(options.changesAnything)
        XCTAssertEqual(options.summary, String(localized: "Nothing will be changed in your library."))
    }

    // MARK: - Album naming

    func testTheRunningAlbumsHaveStableNames() {
        let names = CullTagOptions().albumNames(for: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(names.keepers, "Luma Keepers")
        XCTAssertEqual(names.rejects, "Luma Culled")
    }

    /// The date goes after the prefix so sessions group together in an
    /// alphabetical album list instead of scattering through it.
    func testPerSessionAlbumsKeepThePrefixFirst() {
        var options = CullTagOptions()
        options.separateAlbumPerSession = true
        let names = options.albumNames(for: Date(timeIntervalSince1970: 0))

        XCTAssertTrue(names.keepers.hasPrefix(CullTagOptions.keeperAlbum),
                      "the stable prefix has to come first or the albums scatter")
        XCTAssertTrue(names.rejects.hasPrefix(CullTagOptions.rejectAlbum))
        XCTAssertNotEqual(names.keepers, CullTagOptions.keeperAlbum)
    }

    func testTwoSessionsGetDifferentAlbums() {
        var options = CullTagOptions()
        options.separateAlbumPerSession = true
        let first = options.albumNames(for: Date(timeIntervalSince1970: 0))
        let second = options.albumNames(for: Date(timeIntervalSince1970: 3600))
        XCTAssertNotEqual(first.keepers, second.keepers)
    }

    // MARK: - Persistence

    func testOptionsSurviveARoundTrip() {
        var options = CullTagOptions()
        options.favouriteKeepers = true
        options.tagRejects = false
        options.save(to: defaults)

        let loaded = CullTagOptions.load(from: defaults)
        XCTAssertEqual(loaded, options)
    }

    func testAnEmptyStoreGivesTheDefaults() {
        XCTAssertEqual(CullTagOptions.load(from: defaults), CullTagOptions())
    }

    func testGarbageInTheStoreGivesTheDefaults() {
        defaults.set(Data("not json".utf8), forKey: "LumaCullTagOptions")
        XCTAssertEqual(CullTagOptions.load(from: defaults), CullTagOptions(),
                       "an unreadable preference should not break culling")
    }

    // MARK: - Describing what happened

    func testTheSummarySaysWhatTheButtonWillDoBeforeItIsPressed() {
        var options = CullTagOptions()
        options.favouriteKeepers = true
        let summary = options.summary
        XCTAssertTrue(summary.contains(String(localized: "picks go to an album")))
        XCTAssertTrue(summary.contains(String(localized: "picks are favourited")))
        XCTAssertTrue(summary.contains(String(localized: "Nothing is deleted.")))
    }

    func testAResultThatDidNothingSaysSo() {
        XCTAssertFalse(CullTagResult().didAnything)
        XCTAssertEqual(CullTagResult().message, String(localized: "Nothing was changed in your library."))
    }

    func testAResultNamesTheAlbumsAndTheCounts() {
        var result = CullTagResult()
        result.keepersTagged = 3
        result.keeperAlbum = "Luma Keepers"
        result.rejectsTagged = 7
        result.rejectAlbum = "Luma Culled"

        XCTAssertTrue(result.didAnything)
        XCTAssertTrue(result.message.contains("Luma Keepers"))
        XCTAssertTrue(result.message.contains("Luma Culled"))
        XCTAssertTrue(result.message.contains(String(localized: "Nothing was deleted.")))
    }

    func testAFailureIsReportedInsteadOfAFalseSuccess() {
        var result = CullTagResult()
        result.keepersTagged = 3
        result.failure = "the album could not be created"
        XCTAssertEqual(result.message, "the album could not be created")
    }
}
