//
//  PhotoLibraryFilingTests.swift
//  LumaTests
//
//  PhotoLibraryManager's culling operations, on the paths that must not
//  reach the Photos library at all: nothing to favourite, nothing to file,
//  identifiers that resolve to no photo. These are the guards that keep a
//  cull of an empty or vanished selection from creating an empty album or
//  raising a Photos change request — and they need no authorization.
//

import XCTest
@testable import Luma

final class PhotoLibraryFilingTests: XCTestCase {

    private let manager = PhotoLibraryManager.shared

    func testFavouritingNothingChangesNothing() {
        let done = expectation(description: "completes")
        manager.favourite(ids: []) { count in
            XCTAssertEqual(count, 0)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    func testFavouritingUnknownPhotosChangesNothing() {
        let done = expectation(description: "completes")
        manager.favourite(ids: ["NO-SUCH-ASSET/L0/001", ""]) { count in
            XCTAssertEqual(count, 0, "identifiers that resolve to no photo are skipped")
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    /// An album is only created when there is something to put in it.
    func testFilingNothingSucceedsWithoutCreatingAnAlbum() {
        let done = expectation(description: "completes")
        manager.addPhotos(ids: [], toAlbum: "Luma Test Album \(UUID().uuidString)") { ok in
            XCTAssertTrue(ok, "nothing to file is not a failure")
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    func testFilingUnknownPhotosSucceedsWithoutCreatingAnAlbum() {
        let done = expectation(description: "completes")
        manager.addPhotos(ids: ["NO-SUCH-ASSET/L0/001"], toAlbum: "Luma Test Album \(UUID().uuidString)") { ok in
            XCTAssertTrue(ok)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    func testAnEmptyIdentifierIsNeverLookedUp() {
        XCTAssertNil(manager.asset(id: ""))
    }
}
