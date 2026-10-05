//
//  EditMetadataStoreTests.swift
//  LumaTests
//
//  The encrypted iCloud key-value mirror of each edit (style link, intensity,
//  recipe). `PHAdjustmentData` is the canonical copy; this mirror is what the
//  previous-edits wall reads so it does not open a content-editing session
//  per thumbnail.
//
//  Runs against an in-memory key-value store and an explicit key, so neither
//  the user's iCloud KVS nor the Keychain is touched — and so the tests run
//  under Soren's unsigned (CODE_SIGNING_ALLOWED=NO) test host too.
//

import XCTest
import CryptoKit
@testable import Luma

/// An in-memory stand-in for `NSUbiquitousKeyValueStore`, shareable between
/// two managers the way iCloud shares one KVS between two devices.
final class InMemoryKeyValueStore: EditMetadataKeyValueStore {
    private(set) var values: [String: Any] = [:]
    private(set) var synchronizeCount = 0

    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
    @discardableResult func synchronize() -> Bool { synchronizeCount += 1; return true }
}

final class EditMetadataStoreTests: XCTestCase {

    private var store: InMemoryKeyValueStore!
    private var key: SymmetricKey!
    private var manager: PhotoLibraryManager!

    override func setUp() {
        super.setUp()
        store = InMemoryKeyValueStore()
        key = SymmetricKey(size: .bits256)
        let key = self.key!
        manager = PhotoLibraryManager(metadataStore: store, encryptionKey: { key })
    }

    override func tearDown() {
        manager = nil
        store = nil
        key = nil
        super.tearDown()
    }

    private let sample: [String: Any] = [
        "LumaStyleAssetId": "CLOUD-STYLE-1",
        "LumaIntensity": "70.0",
        "LumaOriginalAssetId": "",
        "LumaRecipe": "{\"base\":{\"exposure\":0.25}}",
    ]

    /// Waits for the asynchronous write on the manager's KVS queue to land.
    private func drainWrites() {
        PhotoLibraryManager.kvsQueue.sync {}
    }

    // MARK: - Encryption

    func testEncryptThenDecryptRoundTrips() throws {
        let encrypted = try XCTUnwrap(manager.encryptMetadata(sample))
        let decrypted = try XCTUnwrap(manager.decryptMetadata(encrypted))
        XCTAssertEqual(decrypted as NSDictionary, sample as NSDictionary)
    }

    func testCiphertextDoesNotLeakTheMetadata() throws {
        let encrypted = try XCTUnwrap(manager.encryptMetadata(sample))
        // Base64 of an AES-GCM combined box — no key names or values readable.
        XCTAssertNotNil(Data(base64Encoded: encrypted), "the stored form is base64")
        for needle in ["LumaStyleAssetId", "CLOUD-STYLE-1", "LumaRecipe", "exposure"] {
            XCTAssertFalse(encrypted.contains(needle), "ciphertext leaks \(needle)")
            let raw = try XCTUnwrap(Data(base64Encoded: encrypted))
            XCTAssertNil(raw.range(of: Data(needle.utf8)), "decoded ciphertext bytes leak \(needle)")
        }
        // A fresh nonce every time: the same metadata never encrypts the same.
        XCTAssertNotEqual(encrypted, manager.encryptMetadata(sample))
    }

    func testTamperedCiphertextIsRejectedNotCrashed() throws {
        let encrypted = try XCTUnwrap(manager.encryptMetadata(sample))
        var bytes = try XCTUnwrap(Data(base64Encoded: encrypted))
        bytes[bytes.count / 2] ^= 0xFF
        XCTAssertNil(manager.decryptMetadata(bytes.base64EncodedString()),
                     "a flipped byte must fail authentication")
    }

    func testTruncatedAndGarbageCiphertextIsRejected() throws {
        let encrypted = try XCTUnwrap(manager.encryptMetadata(sample))
        let raw = try XCTUnwrap(Data(base64Encoded: encrypted))
        XCTAssertNil(manager.decryptMetadata(raw.prefix(raw.count - 4).base64EncodedString()))
        XCTAssertNil(manager.decryptMetadata(raw.prefix(8).base64EncodedString()))
        XCTAssertNil(manager.decryptMetadata("not base64 at all !!"))
        XCTAssertNil(manager.decryptMetadata(""))
    }

    func testADifferentKeyCannotDecrypt() throws {
        let encrypted = try XCTUnwrap(manager.encryptMetadata(sample))
        let otherKey = SymmetricKey(size: .bits256)
        let other = PhotoLibraryManager(metadataStore: store, encryptionKey: { otherKey })
        XCTAssertNil(other.decryptMetadata(encrypted))
    }

    // MARK: - The store

    func testStoredMetadataIsEncryptedAtRestAndReadsBack() throws {
        manager.storeMetadata(sample, forKey: "CLOUD-A")
        drainWrites()

        let mirror = try XCTUnwrap(store.object(forKey: PhotoLibraryManager.metadataStoreKey) as? [String: Any])
        let stored = try XCTUnwrap(mirror["CLOUD-A"] as? String, "entries are stored as ciphertext strings")
        XCTAssertFalse(stored.contains("CLOUD-STYLE-1"))
        XCTAssertGreaterThan(store.synchronizeCount, 0, "the write asks KVS to sync")

        XCTAssertEqual(manager.metadata(forKey: "CLOUD-A") as NSDictionary, sample as NSDictionary)
    }

    func testWritesMergeRatherThanReplaceTheMirror() {
        manager.storeMetadata(["LumaIntensity": "10.0"], forKey: "A")
        manager.storeMetadata(["LumaIntensity": "20.0"], forKey: "B")
        drainWrites()
        XCTAssertEqual(manager.metadata(forKey: "A")["LumaIntensity"] as? String, "10.0")
        XCTAssertEqual(manager.metadata(forKey: "B")["LumaIntensity"] as? String, "20.0")
    }

    func testAMissingEntryIsEmptyNotNil() {
        XCTAssertTrue(manager.metadata(forKey: "nothing").isEmpty, "no mirror at all")
        manager.storeMetadata(sample, forKey: "A")
        drainWrites()
        XCTAssertTrue(manager.metadata(forKey: "B").isEmpty, "mirror present, entry absent")
    }

    /// Before encryption the mirror stored plain dictionaries; edits saved by
    /// those builds still have to show up on the wall.
    func testLegacyPlaintextEntriesAreStillRead() {
        let legacy: [String: Any] = ["LumaStyleAssetId": "OLD-STYLE", "LumaIntensity": "55.0"]
        store.set(["OLD": legacy], forKey: PhotoLibraryManager.metadataStoreKey)
        XCTAssertEqual(manager.metadata(forKey: "OLD") as NSDictionary, legacy as NSDictionary)
    }

    func testAnUnreadableEntryDegradesToEmpty() {
        store.set(["X": "AAAA", "Y": 42], forKey: PhotoLibraryManager.metadataStoreKey)
        XCTAssertTrue(manager.metadata(forKey: "X").isEmpty)
        XCTAssertTrue(manager.metadata(forKey: "Y").isEmpty)
    }

    // MARK: - Batch lookup

    func testBatchLookupAgreesWithSingleLookups() {
        let legacy: [String: Any] = ["LumaIntensity": "33.0"]
        manager.storeMetadata(["LumaIntensity": "70.0"], forKey: "CLOUD-1")
        manager.storeMetadata(["LumaIntensity": "80.0"], forKey: "LOCAL-2")
        drainWrites()
        var mirror = store.object(forKey: PhotoLibraryManager.metadataStoreKey) as? [String: Any] ?? [:]
        mirror["CLOUD-3"] = legacy
        store.set(mirror, forKey: PhotoLibraryManager.metadataStoreKey)

        // LOCAL-1 maps to a cloud id; LOCAL-2 has none and is stored under
        // itself; LOCAL-3 is a legacy plaintext entry; LOCAL-4 has nothing.
        let cloudIds = ["LOCAL-1": "CLOUD-1", "LOCAL-3": "CLOUD-3"]
        let batch = manager.metadata(forLocalIds: ["LOCAL-1", "LOCAL-2", "LOCAL-3", "LOCAL-4"],
                                     cloudIds: cloudIds)

        XCTAssertEqual(Set(batch.keys), ["LOCAL-1", "LOCAL-2", "LOCAL-3", "LOCAL-4"],
                       "keyed by local id, one entry per asset asked about")
        for localId in ["LOCAL-1", "LOCAL-2", "LOCAL-3", "LOCAL-4"] {
            let single = manager.metadata(forKey: cloudIds[localId] ?? localId)
            XCTAssertEqual(batch[localId].map { $0 as NSDictionary }, single as NSDictionary, localId)
        }
        XCTAssertEqual(batch["LOCAL-1"]?["LumaIntensity"] as? String, "70.0")
        XCTAssertEqual(batch["LOCAL-2"]?["LumaIntensity"] as? String, "80.0")
        XCTAssertEqual(batch["LOCAL-3"]?["LumaIntensity"] as? String, "33.0")
        XCTAssertEqual(batch["LOCAL-4"]?.isEmpty, true)
    }

    func testBatchLookupOfNothingIsEmpty() {
        XCTAssertTrue(manager.metadata(forLocalIds: [], cloudIds: [:]).isEmpty)
    }

    // MARK: - Across devices

    /// The mirror syncs through iCloud KVS, but the key that encrypts it is
    /// created per device (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`,
    /// not synchronizable). A second device therefore receives ciphertext it
    /// can never open, and reads every entry as empty.
    ///
    /// DESIGN BUG (reported, not fixed): fixing it changes key storage and
    /// sync semantics. The impact is degraded rather than data loss —
    /// `PHAdjustmentData` on the asset is the canonical copy — but the
    /// previous-edits wall on a second device loses its style links and
    /// intensities. When the key handling is fixed this expected failure will
    /// start passing and XCTest will flag it, which is the cue to drop the
    /// `XCTExpectFailure`.
    func testASecondDeviceCanReadTheSyncedMirror() {
        // Device A writes; iCloud KVS carries the dictionary to device B.
        manager.storeMetadata(sample, forKey: "CLOUD-A")
        drainWrites()

        // Device B has its own ThisDeviceOnly key, as the Keychain gives it.
        let deviceBKey = SymmetricKey(size: .bits256)
        let deviceB = PhotoLibraryManager(metadataStore: store, encryptionKey: { deviceBKey })

        XCTExpectFailure("Known design bug: the KVS mirror is encrypted with a per-device Keychain key, so other devices cannot decrypt it")
        XCTAssertEqual(deviceB.metadata(forKey: "CLOUD-A")["LumaStyleAssetId"] as? String, "CLOUD-STYLE-1",
                       "another device signed into the same iCloud account should be able to read the mirror")
    }
}
