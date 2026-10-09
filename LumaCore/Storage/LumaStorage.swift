//
//  LumaStorage.swift
//  Luma
//
//  Where the style library lives.
//
//  It used to sit in the app's own Documents directory, which no extension
//  can see. Matching a style is the point of Luma, so the library moved to
//  the shared App Group container — the app and the Photos editing
//  extension now read and write the same folder.
//

import Foundation
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "Storage")

enum LumaStorage {

    /// Must match the `com.apple.security.application-groups` entitlement on
    /// both the app and the extension.
    static let appGroupIdentifier = "group.com.blainemiller.Luma"

    /// Folders the library is made of. `refs` is the style library proper;
    /// the other two are working caches for an in-progress batch.
    static let styleFolder = "refs"
    static let migratedFolders = ["refs", "edits", "developed", "matched"]

    /// The shared container, or — if the entitlement is missing or the
    /// container cannot be created — this process's own Documents directory.
    /// Falling back rather than trapping keeps a mis-provisioned build
    /// usable instead of crashing on launch.
    static let root: URL = {
        if isHostingTests {
            return testRoot
        }
        #if DEBUG
        // The UI tests' launch mode: never the real library, on any platform.
        if UITestMode.isActive {
            return UITestMode.storageRoot
        }
        #endif
        if let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) {
            return shared
        }
        logger.error("App Group container unavailable; falling back to this process's Documents directory")
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }()

    /// True when this process is the host app of an XCTest run.
    ///
    /// A test run must never read or write a real library. On the iOS
    /// Simulator an unsigned test host has no App Group and falls back to
    /// its own Documents — but an unsigned *Mac Catalyst* test host is not
    /// sandboxed, so it resolves the real `~/Library/Group Containers`
    /// folder the shipping Mac app keeps its styles and presets in (and its
    /// Documents is the user's real `~/Documents`). Tests that clear presets
    /// or style folders would then be clearing the owner's. Under XCTest the
    /// whole store is redirected to a scratch folder instead.
    static let isHostingTests: Bool = {
        let environment = ProcessInfo.processInfo.environment
        return environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil
    }()

    /// The scratch root used under XCTest.
    static let testRoot: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("LumaTestStorage", isDirectory: true)

    /// True when the shared container is actually available — the extension
    /// uses this to decide whether it can offer Match a Style.
    static var isSharedContainerAvailable: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) != nil
    }

    static func folderURL(_ folderName: String) -> URL {
        root.appendingPathComponent(folderName, isDirectory: true)
    }

    // MARK: - Migration

    /// Moves a pre-App-Group library out of Documents and into the shared
    /// container. App-only: the extension has its own (empty) Documents
    /// directory, so running this there would do nothing useful.
    ///
    /// Idempotent, and deliberately conservative — a folder that already
    /// exists in the shared container is merged file by file rather than
    /// replaced, so an interrupted migration can be resumed without losing
    /// styles.
    static func migrateLegacyDocumentsIfNeeded() {
        // Never move a real Documents library while hosting tests, unit or UI.
        guard !isHostingTests, !UITestMode.isActive else { return }
        let fileManager = FileManager.default
        guard let shared = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) else {
            return
        }
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        migrate(from: documents, to: shared)
    }

    /// The move itself, with the two roots injected so it is testable
    /// against temporary directories.
    static func migrate(from source: URL, to destination: URL, folders: [String] = migratedFolders) {
        let fileManager = FileManager.default
        guard source.standardizedFileURL != destination.standardizedFileURL else { return }

        for folder in folders {
            let from = source.appendingPathComponent(folder, isDirectory: true)
            guard fileManager.fileExists(atPath: from.path) else { continue }
            let to = destination.appendingPathComponent(folder, isDirectory: true)

            do {
                if !fileManager.fileExists(atPath: to.path) {
                    try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
                    try fileManager.moveItem(at: from, to: to)
                    logger.log("Migrated \(folder, privacy: .public) into the shared container")
                    continue
                }
                // Destination already has this folder: merge file by file and
                // let what is already there win, so an interrupted migration
                // can be re-run without clobbering styles.
                for name in try fileManager.contentsOfDirectory(atPath: from.path) {
                    let fileFrom = from.appendingPathComponent(name)
                    let fileTo = to.appendingPathComponent(name)
                    if fileManager.fileExists(atPath: fileTo.path) {
                        try? fileManager.removeItem(at: fileFrom)
                    } else {
                        try? fileManager.moveItem(at: fileFrom, to: fileTo)
                    }
                }
                try? fileManager.removeItem(at: from)
                logger.log("Merged \(folder, privacy: .public) into the shared container")
            } catch {
                logger.error("Could not migrate \(folder, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
