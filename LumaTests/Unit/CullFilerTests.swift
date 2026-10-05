//
//  CullFilerTests.swift
//  LumaTests
//
//  Filing a cull into the photo library, against a fake library that
//  records every call. The promise on the culling screen — picks in an
//  album best-first, the rest in a review album, Favourites only when
//  asked, and nothing ever deleted — is checked call by call.
//

import XCTest
@testable import Luma

/// Records what culling asked the library to do. It has no delete method
/// because `CullFilingLibrary` has none: culling cannot delete a photo.
final class RecordingCullLibrary: CullFilingLibrary {
    enum Call: Equatable {
        case favourite([String])
        case add([String], album: String)
    }

    private(set) var calls: [Call] = []
    /// Albums whose add should fail, as when Photos refuses to create one.
    var failingAlbums: Set<String> = []
    /// Whether completions arrive asynchronously, as PhotoKit's do.
    var async = true

    private func deliver(_ work: @escaping () -> Void) {
        if async { DispatchQueue.main.async(execute: work) } else { work() }
    }

    func favourite(ids: [String], completion: @escaping (Int) -> Void) {
        calls.append(.favourite(ids))
        deliver { completion(ids.count) }
    }

    func addPhotos(ids: [String], toAlbum name: String, completion: @escaping (Bool) -> Void) {
        calls.append(.add(ids, album: name))
        let ok = !failingAlbums.contains(name)
        deliver { completion(ok) }
    }
}

final class CullFilerTests: XCTestCase {

    private let names = (keepers: CullTagOptions.keeperAlbum, rejects: CullTagOptions.rejectAlbum)

    private func file(keepers: [String] = ["k1", "k2"],
                      rejects: [String] = ["r1", "r2", "r3"],
                      options: CullTagOptions = CullTagOptions(),
                      names: (keepers: String, rejects: String)? = nil,
                      library: RecordingCullLibrary) -> CullTagResult {
        let done = expectation(description: "filed")
        var outcome: CullTagResult?
        CullFiler.file(keepers: keepers, rejects: rejects, options: options,
                       names: names ?? self.names, library: library) { result in
            XCTAssertNil(outcome, "completion must be called exactly once")
            outcome = result
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        return outcome ?? CullTagResult()
    }

    // MARK: - Defaults

    func testByDefaultPicksAndRestGoToTheirAlbumsAndNothingIsFavourited() {
        let library = RecordingCullLibrary()
        let result = file(library: library)

        XCTAssertEqual(library.calls, [
            .add(["k1", "k2"], album: CullTagOptions.keeperAlbum),
            .add(["r1", "r2", "r3"], album: CullTagOptions.rejectAlbum),
        ])
        XCTAssertEqual(result.keepersTagged, 2)
        XCTAssertEqual(result.rejectsTagged, 3)
        XCTAssertEqual(result.keepersFavourited, 0)
        XCTAssertEqual(result.keeperAlbum, CullTagOptions.keeperAlbum)
        XCTAssertEqual(result.rejectAlbum, CullTagOptions.rejectAlbum)
        XCTAssertNil(result.failure)
        XCTAssertTrue(result.message.contains(CullTagOptions.keeperAlbum))
    }

    /// The album carries the ranking, so the order handed in is the order
    /// filed.
    func testKeepersAreFiledInTheOrderGivenBestFirst() {
        let library = RecordingCullLibrary()
        _ = file(keepers: ["best", "second", "third"], rejects: [], library: library)
        XCTAssertEqual(library.calls.first, .add(["best", "second", "third"], album: CullTagOptions.keeperAlbum))
    }

    // MARK: - Options

    func testRejectsAreOnlyFiledWhenAskedFor() {
        var options = CullTagOptions()
        options.tagRejects = false
        let library = RecordingCullLibrary()
        let result = file(options: options, library: library)
        XCTAssertEqual(library.calls, [.add(["k1", "k2"], album: CullTagOptions.keeperAlbum)])
        XCTAssertEqual(result.rejectsTagged, 0)
        XCTAssertNil(result.rejectAlbum)
    }

    func testFavouritingHappensOnlyWhenEnabledAndOnlyToPicks() {
        var options = CullTagOptions()
        options.favouriteKeepers = true
        let library = RecordingCullLibrary()
        let result = file(options: options, library: library)

        XCTAssertEqual(library.calls, [
            .add(["k1", "k2"], album: CullTagOptions.keeperAlbum),
            .favourite(["k1", "k2"]),
            .add(["r1", "r2", "r3"], album: CullTagOptions.rejectAlbum),
        ])
        XCTAssertEqual(result.keepersFavourited, 2)
        XCTAssertFalse(library.calls.contains(.favourite(["r1", "r2", "r3"])), "rejects are never favourited")
    }

    func testPicksCanBeFavouritedWithoutAnAlbum() {
        var options = CullTagOptions()
        options.tagKeepers = false
        options.tagRejects = false
        options.favouriteKeepers = true
        let library = RecordingCullLibrary()
        let result = file(options: options, library: library)
        XCTAssertEqual(library.calls, [.favourite(["k1", "k2"])])
        XCTAssertEqual(result.keepersFavourited, 2)
        XCTAssertEqual(result.keepersTagged, 0)
    }

    func testPerSessionAlbumNamesAreTheOnesUsed() {
        var options = CullTagOptions()
        options.separateAlbumPerSession = true
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let sessionNames = options.albumNames(for: date)
        XCTAssertNotEqual(sessionNames.keepers, CullTagOptions.keeperAlbum)

        let library = RecordingCullLibrary()
        let result = file(options: options, names: sessionNames, library: library)
        XCTAssertEqual(library.calls, [
            .add(["k1", "k2"], album: sessionNames.keepers),
            .add(["r1", "r2", "r3"], album: sessionNames.rejects),
        ])
        XCTAssertEqual(result.keeperAlbum, sessionNames.keepers)
        XCTAssertTrue(sessionNames.keepers.hasPrefix(CullTagOptions.keeperAlbum),
                      "sessions sort together under the stable prefix")
    }

    func testOptionsThatChangeNothingTouchNothing() {
        var options = CullTagOptions()
        options.tagKeepers = false
        options.tagRejects = false
        options.favouriteKeepers = false
        let library = RecordingCullLibrary()
        let result = file(options: options, library: library)
        XCTAssertTrue(library.calls.isEmpty)
        XCTAssertFalse(result.didAnything)
    }

    func testNothingToFileTouchesNothing() {
        let library = RecordingCullLibrary()
        let result = file(keepers: [], rejects: [], library: library)
        XCTAssertTrue(library.calls.isEmpty)
        XCTAssertEqual(result, CullTagResult())
    }

    // MARK: - Failure

    func testAFailedKeeperAlbumIsReportedAsAFailureNotSuccess() {
        let library = RecordingCullLibrary()
        library.failingAlbums = [CullTagOptions.keeperAlbum]
        let result = file(library: library)
        XCTAssertNotNil(result.failure)
        XCTAssertEqual(result.keepersTagged, 0)
        XCTAssertNil(result.keeperAlbum)
        XCTAssertEqual(result.message, result.failure, "the failure is what the person is told")
    }

    func testAFailedRejectAlbumIsReportedAsAFailure() {
        let library = RecordingCullLibrary()
        library.failingAlbums = [CullTagOptions.rejectAlbum]
        let result = file(library: library)
        XCTAssertNotNil(result.failure)
        XCTAssertEqual(result.keepersTagged, 2, "the picks that did file are still counted")
        XCTAssertEqual(result.rejectsTagged, 0)
        XCTAssertEqual(result.message, result.failure)
    }

    func testSynchronousCompletionsStillCompleteOnce() {
        let library = RecordingCullLibrary()
        library.async = false
        var options = CullTagOptions()
        options.favouriteKeepers = true
        let result = file(options: options, library: library)
        XCTAssertEqual(library.calls.count, 3)
        XCTAssertEqual(result.keepersTagged, 2)
    }

    // MARK: - Nothing is deleted

    /// The culling screen promises "Nothing is deleted". Every call a full
    /// run makes is an add or a favourite — `CullFilingLibrary` offers
    /// nothing else — and both the plan and the report say so.
    func testAFullRunOnlyAddsAndFavourites() throws {
        var options = CullTagOptions()
        options.favouriteKeepers = true
        let library = RecordingCullLibrary()
        let result = file(options: options, library: library)
        XCTAssertEqual(library.calls.count, 3)
        let english = Locale.current.language.languageCode == .english
        try XCTSkipUnless(english, "message wording is checked in English")
        XCTAssertTrue(options.summary.contains("Nothing is deleted"))
        XCTAssertTrue(result.message.hasSuffix("Nothing was deleted."))
    }
}
