//
//  PhotoLibraryManager.swift
//  Luma
//
//  Created by Blaine Miller on 1/25/25.
//


import UIKit
import ImageIO
import MobileCoreServices
import Photos
import os
import CryptoKit

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "PhotoLibrary")

/// The slice of `NSUbiquitousKeyValueStore` the edit-metadata mirror uses —
/// a seam so the encryption and the legacy-format fallback can be tested
/// against an in-memory store instead of the user's real iCloud KVS.
protocol EditMetadataKeyValueStore: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    @discardableResult func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: EditMetadataKeyValueStore {}

class PhotoLibraryManager {
    static let shared = PhotoLibraryManager()

    /// Read-write Photos access as Luma should act on it.
    ///
    /// Normally just the system's answer. The exception is an XCTest run
    /// hosted by the unsigned Mac Catalyst app: that host is not sandboxed
    /// and shares the shipping app's bundle identifier, so it inherits the
    /// owner's real Photos authorization — and every "requires Photos" test
    /// would then create, edit and delete photos in the owner's real
    /// library (and, reaching the library from an unsigned process, can
    /// block indefinitely inside the sandbox-extension handshake: the `mac`
    /// suite hung in PhotoLibraryFilingTests on exactly that). Under that
    /// host the library reads as denied, as it does on the Simulator, unless
    /// `LUMA_TESTS_USE_REAL_PHOTOS=1` opts in on purpose. Same rule as
    /// LumaStorage's test-root redirect.
    static var readWriteAuthorizationStatus: PHAuthorizationStatus {
        // The UI tests never read the real library: every Photos path is
        // either stubbed or reads as "no access".
        if UITestMode.isActive { return .denied }
        if masksRealLibraryForTests { return .denied }
        return PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    /// True under the Mac Catalyst XCTest host, where the library must read
    /// as denied (see above) — for the authorization *request* as much as
    /// for the status.
    private static var masksRealLibraryForTests: Bool {
        #if targetEnvironment(macCatalyst)
        return LumaStorage.isHostingTests
            && ProcessInfo.processInfo.environment["LUMA_TESTS_USE_REAL_PHOTOS"] != "1"
        #else
        return false
        #endif
    }

    /// Whether the library may be read without asking: access was already
    /// given. Reads before that either raise the permission prompt from
    /// wherever they happen to run or — for the identifier-mapping calls —
    /// block on a synchronous Photos round-trip that never answers.
    static var isLibraryReadable: Bool {
        switch readWriteAuthorizationStatus {
        case .authorized, .limited: return true
        default: return false
        }
    }
    private let imageManager = PHImageManager.default()
    /// Where the encrypted edit-metadata mirror lives.
    private let metadataStore: EditMetadataKeyValueStore
    /// Supplies the AES-GCM key for the mirror. In the app this is the
    /// Keychain-held key; tests pass their own.
    private let encryptionKeyProvider: (() -> SymmetricKey)?
    /// The KVS key the whole mirror dictionary is stored under.
    static let metadataStoreKey = "LumaEdits"

    convenience init() {
        self.init(metadataStore: NSUbiquitousKeyValueStore.default, encryptionKey: nil)
    }

    /// Test seam. `encryptionKey` nil means "the Keychain key", as in the app.
    init(metadataStore: EditMetadataKeyValueStore, encryptionKey: (() -> SymmetricKey)?) {
        self.metadataStore = metadataStore
        self.encryptionKeyProvider = encryptionKey
    }
    /// The album every Luma edit is filed under.
    static let editsAlbumName = "Luma Edits"
    private let albumName = PhotoLibraryManager.editsAlbumName

    // MARK: - iCloud KVS Encryption

    private static let encryptionKeyTag = "com.blainemiller.Luma.kvsEncryptionKey"
    private static let keychainQueue = DispatchQueue(label: "com.blainemiller.Luma.keychainQueue")
    static let kvsQueue = DispatchQueue(label: "com.blainemiller.Luma.kvsQueue")

    /// Returns a persistent symmetric key stored in the Keychain, creating one if needed.
    ///
    /// Nil when the Keychain cannot be used right now (device locked, a
    /// transient error). The old fallback — an ephemeral key — encrypted the
    /// metadata under a key that was then thrown away, which turned a
    /// momentary failure into permanent loss of what was written.
    private func getOrCreateEncryptionKey() -> SymmetricKey? {
        if let encryptionKeyProvider { return encryptionKeyProvider() }
        return Self.keychainQueue.sync { () -> SymmetricKey? in
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: Self.encryptionKeyTag,
                kSecReturnData as String: true
            ]
            var result: AnyObject?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecSuccess, let data = result as? Data {
                return SymmetricKey(data: data)
            }
            guard status == errSecItemNotFound else {
                logger.error("Keychain lookup failed with status \(status, privacy: .public); metadata not touched")
                return nil
            }
            // Generate a new key
            let newKey = SymmetricKey(size: .bits256)
            let keyData = newKey.withUnsafeBytes { Data($0) }
            let addQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: Self.encryptionKeyTag,
                kSecValueData as String: keyData,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            ]
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                logger.error("Failed to store encryption key in Keychain, status: \(addStatus, privacy: .public)")
                return nil
            }
            return newKey
        }
    }

    /// Encrypts a dictionary to a Base64 string using AES-GCM.
    func encryptMetadata(_ metadata: [String: Any]) -> String? {
        guard let jsonData = try? JSONSerialization.data(withJSONObject: metadata),
              let key = getOrCreateEncryptionKey() else { return nil }
        guard let sealedBox = try? AES.GCM.seal(jsonData, using: key),
              let combined = sealedBox.combined else { return nil }
        return combined.base64EncodedString()
    }

    /// Decrypts a Base64 AES-GCM string back to a dictionary.
    func decryptMetadata(_ encrypted: String) -> [String: Any]? {
        guard let data = Data(base64Encoded: encrypted),
              let key = getOrCreateEncryptionKey() else { return nil }
        guard let sealedBox = try? AES.GCM.SealedBox(combined: data),
              let decrypted = try? AES.GCM.open(sealedBox, using: key),
              let dict = try? JSONSerialization.jsonObject(with: decrypted) as? [String: Any] else { return nil }
        return dict
    }
    
    func requestPhotoLibraryAuthorization(completion: @escaping (Bool) -> Void) {
        // Screenshot automation: never touch the system photo authorization
        // (avoids the permission prompt); the app uses bundled samples.
        if ScreenshotMode.isActive { completion(!UITestMode.deniesPhotos); return }
        // The masked test host answers as denied without asking. Asking for
        // real meant a status the mask reported as settled (.denied) turned
        // into the system prompt for this unsigned host, and the request
        // never completed (the `mac` suite timed out waiting, 2026-10-09).
        if Self.masksRealLibraryForTests {
            DispatchQueue.main.async { completion(false) }
            return
        }
        var state = "Unknown";
        switch Self.readWriteAuthorizationStatus {
            
        case .notDetermined:
            state = "not determined"
        case .restricted:
            state = "restricted"
        case .denied:
            state = "denied"
        case .authorized:
            state = "authorized"
        case .limited:
            state = "limited"
        @unknown default:
            state = "truly unknwon"
        }
        logger.debug("Photos Library Access: \(state, privacy: .public)")
        PHPhotoLibrary.requestAuthorization(for: .readWrite){ status in
            logger.debug("Photos Library Access status updated")
            DispatchQueue.main.async {
                completion(status == .authorized || status == .limited)
            }
        }
    }
    
    /// The asset with this identifier, if there is one and Luma may look.
    ///
    /// A fetch before the user has answered the access question asks it —
    /// from wherever the fetch happened to run. Looking up a card's source
    /// in the background put the prompt over the editor, and over every
    /// App Store screenshot. Asking is left to the paths that ask on purpose.
    func asset(id: String) -> PHAsset? {
        guard !id.isEmpty else { return nil }
        switch Self.readWriteAuthorizationStatus {
        case .authorized, .limited: break
        default: return nil
        }
        return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }
    
    
    func addExifMetadata(to asset: PHAsset, metadata: [String: Any]) {
        let aid = localId2CloudId([asset.localIdentifier]).first ?? asset.localIdentifier
        storeMetadata(metadata, forKey: aid)
    }

    /// Encrypts `metadata` and files it in the mirror under `aid` (a cloud
    /// identifier where one exists). Asynchronous on `kvsQueue`.
    func storeMetadata(_ metadata: [String: Any], forKey aid: String) {
        guard let encrypted = encryptMetadata(metadata) else {
            logger.error("Failed to encrypt metadata for iCloud storage")
            return
        }
        let store = metadataStore
        Self.kvsQueue.async {
            store.synchronize()
            var metaStore = store.object(forKey: Self.metadataStoreKey) as? [String: String] ?? [:]
            metaStore[aid] = encrypted
            store.set(metaStore, forKey: Self.metadataStoreKey)
            store.synchronize()
        }
    }
    
    
    func fetchCurrent(for asset: PHAsset, targetSize: CGSize? = nil) -> UIImage? {
        let options = PHImageRequestOptions()
        options.version = .current
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = targetSize != nil ? .exact : .none
        options.isNetworkAccessAllowed = true
        
        var resultImage: UIImage?
        
        imageManager.requestImage(for: asset, targetSize: targetSize ?? PHImageManagerMaximumSize, contentMode: .aspectFit, options: options) { image, info in
            resultImage = image
            if let error = info?[PHImageErrorKey] as? Error {
                logger.error("Error loading image: \(error.localizedDescription, privacy: .public)")
            }
        }

        return resultImage
    }

    /// A thumbnail for browsing, not for editing.
    ///
    /// `fetchCurrent` asks for the high-quality format with network access
    /// allowed, which on an iCloud-optimized library means a download per
    /// photo before anything appears. The carousel only needs whatever is
    /// already on device, right now.
    func fetchThumbnail(for asset: PHAsset, targetSize: CGSize) -> UIImage? {
        let options = PHImageRequestOptions()
        options.version = .current
        options.isSynchronous = true
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false

        var resultImage: UIImage?
        imageManager.requestImage(for: asset, targetSize: targetSize, contentMode: .aspectFill, options: options) { image, _ in
            if let image { resultImage = image }
        }
        return resultImage
    }

    func fetchOriginal(for asset: PHAsset, targetSize: CGSize? = nil) -> UIImage? {
        let options = PHImageRequestOptions()
        options.version = .original
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = targetSize != nil ? .exact : .none
        options.isNetworkAccessAllowed = true

        var resultImage: UIImage?

        imageManager.requestImage(for: asset, targetSize:  targetSize ?? PHImageManagerMaximumSize, contentMode: .aspectFit, options: options) { image, info in
            resultImage = image
            if let error = info?[PHImageErrorKey] as? Error {
                logger.error("Error loading image: \(error.localizedDescription, privacy: .public)")
            }
        }
        
        return resultImage
    }
    
    func saveEdit(asset: PHAsset, with image: UIImage, completion: @escaping (Bool, Error?) -> Void) {
        if asset.canPerform(.content) {
            let option = PHContentEditingInputRequestOptions()
            option.canHandleAdjustmentData = { _ in
                return false
            }
            option.isNetworkAccessAllowed = true
            asset.requestContentEditingInput(with: option, completionHandler: { (contentEditingInput, info) in
                if let contentEditingInput = contentEditingInput {
                    let adjustment = PHAdjustmentData(formatIdentifier: UUID().uuidString, formatVersion: "1", data: Data("LUMA".utf8))
                    let editingOutput = PHContentEditingOutput(contentEditingInput: contentEditingInput)
                    editingOutput.adjustmentData = adjustment
                    
                    do {
                        let url = editingOutput.renderedContentURL
                        guard let imageData = image.jpegData(compressionQuality: 1.0) else {return}
                        try imageData.write(to: url)
                        
                        PHPhotoLibrary.shared().performChanges({
                            let request = PHAssetChangeRequest(for: asset)
                            request.contentEditingOutput = editingOutput
                        }, completionHandler: { (success, error) in
                            if !success {
                                completion(false, error)
                            }
                            self.addPhotoToAlbum(asset: asset, albumName: self.albumName, completion: ({ success in
                                completion(true, nil)
                            }))
                            if !success {
                                logger.error("Save edit failed: \(error?.localizedDescription ?? "unknown", privacy: .public)")
                            }
                        })
                        
                    } catch (let error) {
                        completion(false, error)
                        logger.error("Failed to create asset: \(error.localizedDescription, privacy: .public)")
                    }
                } else {
                    completion(false, nil)
                    logger.error("Failed to get request input")
                }
            })
        } else {
            completion(false, nil)
        }
      
    }
    
    func saveImageToAlbum(image: UIImage, completion: @escaping (Bool, Error?, String?) -> Void) {
        getOrCreateAlbum { album, error in
            if let error = error {
                completion(false, error, nil)
                return
            }
            
            guard let album = album else {
                completion(false, NSError(domain: "com.blainemiller.luma.error", code: -1, userInfo: [NSLocalizedDescriptionKey: String(localized: "Album not found.")]), nil)
                return
            }
            var localIdentifier: String?
            PHPhotoLibrary.shared().performChanges({
                let creationRequest = PHAssetChangeRequest.creationRequestForAsset(from: image)
                if let albumChangeRequest = PHAssetCollectionChangeRequest(for: album),
                   let placeholder = creationRequest.placeholderForCreatedAsset {
                    let fastEnumeration = NSArray(array: [placeholder])
                    localIdentifier = placeholder.localIdentifier
                    albumChangeRequest.addAssets(fastEnumeration)
                }
                
            }, completionHandler: { success, error in
                DispatchQueue.main.async {
                    completion(success, error, localIdentifier)
                }
            })
        }
    }
    
    
    func addPhotoToAlbum(asset: PHAsset, albumName: String, completion: @escaping (Bool) -> Void) {
        PHPhotoLibrary.requestAuthorization { status in
            if status == .authorized {
                let fetchOptions = PHFetchOptions()
                fetchOptions.predicate = NSPredicate(format: "title = %@", albumName)
                let collection: PHAssetCollection? = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: fetchOptions).firstObject
                if let collection = collection {
                    self.addAsset(asset, toAlbum: collection, completion: completion)
                } else {
                    PHPhotoLibrary.shared().performChanges({
                        PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumName)
                    }) { success, error in
                        if success {
                            let fetchOptions = PHFetchOptions()
                            fetchOptions.predicate = NSPredicate(format: "title = %@", albumName)
                            if let collection = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: fetchOptions).firstObject {
                                self.addAsset(asset, toAlbum: collection, completion: completion)
                            } else {
                                completion(false)
                            }
                        } else {
                            completion(false)
                            logger.error("Error creating album: \(error?.localizedDescription ?? "unknown", privacy: .public)")
                        }
                    }
                }
            } else {
                completion(false)
                logger.warning("Permission to access photo library not granted")
            }
        }
    }
    
    /// Marks photos as Favourites.
    ///
    /// Culling uses this rather than deleting: Favourites is a reversible,
    /// familiar signal, and the decision to throw a photo away belongs to
    /// the person who took it.
    func favourite(ids: [String], completion: @escaping (Int) -> Void) {
        let assets = ids.compactMap { asset(id: $0) }.filter { !$0.isFavorite }
        guard !assets.isEmpty else { return completion(0) }
        PHPhotoLibrary.shared().performChanges({
            for asset in assets {
                PHAssetChangeRequest(for: asset).isFavorite = true
            }
        }, completionHandler: { success, error in
            if !success {
                logger.error("Favouriting failed: \(error?.localizedDescription ?? "unknown", privacy: .public)")
            }
            DispatchQueue.main.async { completion(success ? assets.count : 0) }
        })
    }

    /// Adds photos to a named album, creating it only if there is something
    /// to put in it, and skipping any that are already there.
    ///
    /// The order of `ids` is preserved, so a caller that hands them over
    /// best-first gets an album that reads best-first.
    func addPhotos(ids: [String], toAlbum name: String, completion: @escaping (Bool) -> Void) {
        let assets = ids.compactMap { asset(id: $0) }
        guard !assets.isEmpty else { return completion(true) }

        func add(to collection: PHAssetCollection) {
            // Culling the same burst twice should not file it twice.
            let existing = PHAsset.fetchAssets(in: collection, options: nil)
            var already = Set<String>()
            existing.enumerateObjects { asset, _, _ in already.insert(asset.localIdentifier) }
            let fresh = assets.filter { !already.contains($0.localIdentifier) }
            guard !fresh.isEmpty else { return DispatchQueue.main.async { completion(true) } }

            PHPhotoLibrary.shared().performChanges({
                PHAssetCollectionChangeRequest(for: collection)?.addAssets(fresh as NSArray)
            }, completionHandler: { success, error in
                if !success {
                    logger.error("Adding to \(name, privacy: .public) failed: \(error?.localizedDescription ?? "unknown", privacy: .public)")
                }
                DispatchQueue.main.async { completion(success) }
            })
        }

        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "localizedTitle = %@", name)
        if let existing = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: options).firstObject {
            add(to: existing)
            return
        }
        PHPhotoLibrary.shared().performChanges({
            PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name)
        }, completionHandler: { success, _ in
            guard success,
                  let created = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: options).firstObject else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            add(to: created)
        })
    }

    func fetchEdits() -> [PHAsset] {
            guard Self.isLibraryReadable else { return [] }
            // Fetch the album
            let fetchOptions = PHFetchOptions()
            fetchOptions.predicate = NSPredicate(format: "localizedTitle = %@", self.albumName)
            let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: fetchOptions)

            guard let album = albums.firstObject else {
                logger.debug("Album not found")
                return []
            }

            // Fetch assets in the album
            let assetFetchOptions = PHFetchOptions()
            assetFetchOptions.sortDescriptors = [NSSortDescriptor(key: "modificationDate", ascending: false)]
            let assets = PHAsset.fetchAssets(in: album, options: assetFetchOptions)

            var assetArray: [PHAsset] = []
            assets.enumerateObjects { asset, _, _ in
                assetArray.append(asset)
            }

            return assetArray
    }
    
    func localId2CloudId(_ ids: [String]) -> [String] {
        var mappedIdentifiers = [String]()
        let localIdentifiers = ids.filter( { $0.count > 0})
        // Nothing survived the filter: skip the mapping call entirely. It is a
        // synchronous XPC round-trip into the Photos daemon that can block
        // indefinitely when the process has no Photos authorization, and there
        // is nothing to map anyway.
        guard !localIdentifiers.isEmpty, Self.isLibraryReadable else { return [] }
        let library = PHPhotoLibrary.shared()
        // The mapping APIs raise NSException (not Error) on malformed
        // identifier strings — trap it so corrupt input degrades to "no
        // mapping" instead of crashing the app. See LumaExceptionCatcher.
        var iCloudIDs: [String: Result<PHCloudIdentifier, Error>] = [:]
        if let exception = LumaExceptionCatcher.catchException({
            iCloudIDs = library.cloudIdentifierMappings(forLocalIdentifiers: localIdentifiers)
        }) {
            logger.error("cloudIdentifierMappings raised \(exception.name.rawValue, privacy: .public): \(exception.reason ?? "", privacy: .public)")
            return []
        }
        for aCloudID in iCloudIDs {
            let cloudResult: Result = aCloudID.value
            switch cloudResult {
                case .success(let success):
                    let newValue = success.stringValue
                    mappedIdentifiers.append(newValue)
                case .failure(let error):
                    logger.error("Failed to get Cloud ID: \(error.localizedDescription, privacy: .public)")
            }
        }
        return mappedIdentifiers
    }

    /// Local id → cloud id, keeping the pairing (unlike `localId2CloudId`,
    /// which returns a bare list of whatever mapped successfully).
    func localIdToCloudId(_ ids: [String]) -> [String: String] {
        let localIdentifiers = ids.filter { !$0.isEmpty }
        guard !localIdentifiers.isEmpty, Self.isLibraryReadable else { return [:] }
        var mappings: [String: Result<PHCloudIdentifier, Error>] = [:]
        if let exception = LumaExceptionCatcher.catchException({
            mappings = PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: localIdentifiers)
        }) {
            logger.error("cloudIdentifierMappings raised \(exception.name.rawValue, privacy: .public)")
            return [:]
        }
        var result: [String: String] = [:]
        for (localId, outcome) in mappings {
            if case .success(let cloudId) = outcome {
                result[localId] = cloudId.stringValue
            }
        }
        return result
    }

   func cloudId2LocalId(_ ids: [String]) -> [String] {
       let assetCloudIdentifiers = ids.filter( { $0.count > 0}).map({ PHCloudIdentifier(stringValue: $0)})
       // Nothing survived the filter: skip the mapping call entirely. It is a
       // synchronous XPC round-trip into the Photos daemon that can block
       // indefinitely when the process has no Photos authorization, and there
       // is nothing to map anyway.
       guard !assetCloudIdentifiers.isEmpty, Self.isLibraryReadable else { return [] }
       var localIDs = [String]()
       // localIdentifierMappings raises NSInvalidArgumentException ("key
       // cannot be nil") for malformed cloud-identifier strings instead of
       // returning .failure — trap it so corrupt KVS data can't crash the
       // app (or the test host). See LumaExceptionCatcher.
       var localIdentifiers: [PHCloudIdentifier: Result<String, Error>] = [:]
       if let exception = LumaExceptionCatcher.catchException({
           localIdentifiers = PHPhotoLibrary
               .shared()
               .localIdentifierMappings(
                 for: assetCloudIdentifiers)
       }) {
           logger.error("localIdentifierMappings raised \(exception.name.rawValue, privacy: .public): \(exception.reason ?? "", privacy: .public)")
           return []
       }

       for cloudIdentifier in assetCloudIdentifiers {
           guard let identifierMapping = localIdentifiers[cloudIdentifier] else {
               logger.error("Failed to find a mapping for cloud identifier")
               continue
           }
           switch identifierMapping {
               case .success(let success):
                   localIDs.append(success)
               case .failure(let failure) :
                   let thisError = failure as? PHPhotosError
                   switch thisError?.code {
                       case .identifierNotFound:
                           logger.error("Failed to find the local identifier for cloud identifier")
                       case .multipleIdentifiersFound:
                            logger.warning("Multiple local identifiers found for cloud identifier")
                       default:
                           logger.error("Unexpected error looking up local identifier for cloud identifier")
                   }
             }
           }
       return localIDs
   }
    
    /// Metadata for many assets at once.
    ///
    /// The per-asset call underneath does a synchronous XPC round trip into
    /// the Photos daemon *and* an iCloud key-value-store sync. Doing that
    /// once per thumbnail is what made a cold launch sit on an empty
    /// carousel; this does one of each for the whole batch.
    func getImageMetadata(for assets: [PHAsset]) -> [String: [String: Any]] {
        guard !assets.isEmpty else { return [:] }
        let localIds = assets.map(\.localIdentifier)
        return metadata(forLocalIds: localIds, cloudIds: localIdToCloudId(localIds))
    }

    /// The batch lookup, by identifier: each local id is read under its
    /// cloud id when it has one, and under itself otherwise.
    func metadata(forLocalIds localIds: [String], cloudIds: [String: String]) -> [String: [String: Any]] {
        guard !localIds.isEmpty else { return [:] }
        let store = metadataStore
        return Self.kvsQueue.sync {
            store.synchronize()
            guard let metaStore = store.object(forKey: Self.metadataStoreKey) as? [String: Any] else {
                return [:]
            }
            var result: [String: [String: Any]] = [:]
            for localId in localIds {
                result[localId] = entry(metaStore[cloudIds[localId] ?? localId])
            }
            return result
        }
    }

    func getImageMetadata(for asset: PHAsset) -> [String: Any]? {
        let aid = localId2CloudId([asset.localIdentifier]).first ?? asset.localIdentifier
        return metadata(forKey: aid)
    }

    /// One entry of the mirror, by the key it was stored under.
    func metadata(forKey aid: String) -> [String: Any] {
        let store = metadataStore
        return Self.kvsQueue.sync {
            store.synchronize()
            guard let metaStore = store.object(forKey: Self.metadataStoreKey) as? [String: Any] else {
                return [:]
            }
            return entry(metaStore[aid])
        }
    }

    /// Supports the encrypted (String) format and the legacy unencrypted
    /// ([String: Any]) format.
    private func entry(_ value: Any?) -> [String: Any] {
        if let encrypted = value as? String {
            return decryptMetadata(encrypted) ?? [:]
        }
        if let plain = value as? [String: Any] {
            return plain
        }
        return [:]
    }

    private func addAsset(_ asset: PHAsset, toAlbum collection: PHAssetCollection, completion: @escaping (Bool) -> Void) {
        PHPhotoLibrary.shared().performChanges({
            let request = PHAssetCollectionChangeRequest(for: collection)
            request?.addAssets([asset] as NSArray)
        }) { success, error in
            if success {
                completion(true)
            } else {
                completion(false)
                logger.error("Error adding asset to album: \(error?.localizedDescription ?? "unknown", privacy: .public)")
            }
        }
    }
    
    
    private func getOrCreateAlbum(completion: @escaping (PHAssetCollection?, Error?) -> Void) {
        if let album = fetchAlbum() {
            completion(album, nil)
            return
        }
        
        PHPhotoLibrary.shared().performChanges({
            PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: self.albumName)
        }) { success, error in
            if success {
                let album = self.fetchAlbum()
                completion(album, nil)
            } else {
                completion(nil, error)
            }
        }
    }
    
    private func fetchAlbum() -> PHAssetCollection? {
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "title = %@", albumName)
        let collection = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: fetchOptions)
        return collection.firstObject
    }
}
