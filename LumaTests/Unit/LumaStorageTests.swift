//
//  LumaStorageTests.swift
//  LumaTests
//
//  The move of the style library into the shared App Group container. The
//  migration runs once, on a library users already have, so the failure mode
//  it must not have is "loses styles".
//

import XCTest
@testable import Luma

final class LumaStorageTests: XCTestCase {

    private var source: URL!
    private var destination: URL!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        source = base.appendingPathComponent("Documents")
        destination = base.appendingPathComponent("Shared")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: source.deletingLastPathComponent())
    }

    private func write(_ contents: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
    }

    private func read(_ url: URL) -> String? {
        (try? Data(contentsOf: url)).flatMap { String(data: $0, encoding: .utf8) }
    }

    func testMovesAWholeFolderAcross() throws {
        try write("style", to: source.appendingPathComponent("refs/abc.jpg"))
        try write("{}", to: source.appendingPathComponent("refs/.id_mapping.json"))

        LumaStorage.migrate(from: source, to: destination)

        XCTAssertEqual(read(destination.appendingPathComponent("refs/abc.jpg")), "style")
        XCTAssertEqual(read(destination.appendingPathComponent("refs/.id_mapping.json")), "{}")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.appendingPathComponent("refs").path))
    }

    func testIsIdempotent() throws {
        try write("style", to: source.appendingPathComponent("refs/abc.jpg"))

        LumaStorage.migrate(from: source, to: destination)
        LumaStorage.migrate(from: source, to: destination)

        XCTAssertEqual(read(destination.appendingPathComponent("refs/abc.jpg")), "style")
    }

    func testAnInterruptedMigrationResumesWithoutClobbering() throws {
        // Half the library already made it across on a previous run.
        try write("already-there", to: destination.appendingPathComponent("refs/first.jpg"))
        try write("stale-copy", to: source.appendingPathComponent("refs/first.jpg"))
        try write("not-yet", to: source.appendingPathComponent("refs/second.jpg"))

        LumaStorage.migrate(from: source, to: destination)

        XCTAssertEqual(read(destination.appendingPathComponent("refs/first.jpg")), "already-there",
                       "the copy already in the shared container wins")
        XCTAssertEqual(read(destination.appendingPathComponent("refs/second.jpg")), "not-yet")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.appendingPathComponent("refs").path))
    }

    func testMigratesEveryLibraryFolderItKnowsAbout() throws {
        for folder in LumaStorage.migratedFolders {
            try write(folder, to: source.appendingPathComponent("\(folder)/file.jpg"))
        }

        LumaStorage.migrate(from: source, to: destination)

        for folder in LumaStorage.migratedFolders {
            XCTAssertEqual(read(destination.appendingPathComponent("\(folder)/file.jpg")), folder)
        }
    }

    func testMissingFoldersAreNotAnError() {
        LumaStorage.migrate(from: source, to: destination)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("refs").path))
    }

    func testSameSourceAndDestinationIsANoOp() throws {
        try write("style", to: source.appendingPathComponent("refs/abc.jpg"))
        LumaStorage.migrate(from: source, to: source)
        XCTAssertEqual(read(source.appendingPathComponent("refs/abc.jpg")), "style")
    }

    func testStyleFolderConstantMatchesTheFolderEveryCallerNames() {
        XCTAssertEqual(LumaStorage.styleFolder, "refs")
        XCTAssertTrue(LumaStorage.migratedFolders.contains(LumaStorage.styleFolder))
    }

    /// The app and the extension must agree on this string or the extension
    /// silently reads an empty library.
    func testAppGroupIdentifierMatchesTheEntitlement() {
        XCTAssertEqual(LumaStorage.appGroupIdentifier, "group.com.blainemiller.Luma")
    }
}
