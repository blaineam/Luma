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

class PhotoLibraryManager {
    static let shared = PhotoLibraryManager()
    private let imageManager = PHImageManager.default()
    private let albumName = "Luma Edits"
    
    func requestPhotoLibraryAuthorization(completion: @escaping (Bool) -> Void) {
        var state = "Unknown";
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
            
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
        print("Photos Library Acces: \(state)")
        PHPhotoLibrary.requestAuthorization(for: .readWrite){ status in
            print("Photos Library Acces: \(status)")
            DispatchQueue.main.async {
                completion(status == .authorized || status == .limited)
            }
        }
    }
    
    func asset(id: String) -> PHAsset? {
        return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }
    
    
    func addExifMetadata(to asset: PHAsset, metadata: [String: Any]) {
        NSUbiquitousKeyValueStore.default.synchronize()
        let aid = localId2CloudId([asset.localIdentifier]).first ?? asset.localIdentifier
        if var metaStore = NSUbiquitousKeyValueStore.default.object(forKey: "LumaEdits") as? [String: [String: Any]] {
            metaStore.updateValue(metadata, forKey: aid)
            NSUbiquitousKeyValueStore.default.set(metaStore, forKey: "LumaEdits")
        } else {
            NSUbiquitousKeyValueStore.default.set([aid: metadata], forKey: "LumaEdits")
        }
        NSUbiquitousKeyValueStore.default.synchronize()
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
                print("Error loading image: \(error.localizedDescription)")
            }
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
                print("Error loading image: \(error.localizedDescription)")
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
                            print(success ? "It worked" : "It failed with error:")
                            print(error?.localizedDescription ?? "No Errors!")
                        })
                        
                    } catch (let error) {
                        completion(false, error)
                        print("Failed to create asset: \(error.localizedDescription)")
                    }
                } else {
                    completion(false, nil)
                    print("Failed to get request input")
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
                completion(false, NSError(domain: "com.blainemiller.luma.error", code: -1, userInfo: [NSLocalizedDescriptionKey: "Album not found."]), nil)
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
                            print("Error creating album: \(String(describing: error?.localizedDescription))")
                        }
                    }
                }
            } else {
                completion(false)
                print("Permission to access photo library not granted.")
            }
        }
    }
    
    func fetchEdits() -> [PHAsset] {
            // Fetch the album
            let fetchOptions = PHFetchOptions()
            fetchOptions.predicate = NSPredicate(format: "localizedTitle = %@", self.albumName)
            let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: fetchOptions)

            guard let album = albums.firstObject else {
                print("Album not found")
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
        let library = PHPhotoLibrary.shared()
        let iCloudIDs = library.cloudIdentifierMappings(forLocalIdentifiers: localIdentifiers)
        for aCloudID in iCloudIDs {
            let cloudResult: Result = aCloudID.value
            switch cloudResult {
                case .success(let success):
                    let newValue = success.stringValue
                    mappedIdentifiers.append(newValue)
                case .failure(let failure):
                    print("Failed to get Cloud ID: \(failure)")
            }
        }
        return mappedIdentifiers
    }

   func cloudId2LocalId(_ ids: [String]) -> [String] {
       let assetCloudIdentifiers = ids.filter( { $0.count > 0}).map({ PHCloudIdentifier(stringValue: $0)})
       var localIDs = [String]()
       let localIdentifiers: [PHCloudIdentifier: Result<String, Error>]
          = PHPhotoLibrary
               .shared()
               .localIdentifierMappings(
                 for: assetCloudIdentifiers)

       for cloudIdentifier in assetCloudIdentifiers {
           guard let identifierMapping = localIdentifiers[cloudIdentifier] else {
               print("Failed to find a mapping for \(cloudIdentifier).")
               continue
           }
           switch identifierMapping {
               case .success(let success):
                   localIDs.append(success)
               case .failure(let failure) :
                   let thisError = failure as? PHPhotosError
                   switch thisError?.code {
                       case .identifierNotFound:
                           print("Failed to find the local identifier for \(cloudIdentifier). \(String(describing: thisError?.localizedDescription)))")
                       case .multipleIdentifiersFound:
                            print("Multiple local identifiers were found for \(cloudIdentifier).")
                       default:
                           print("Encountered an unexpected error looking up the local identifier for \(cloudIdentifier). \(String(describing: thisError?.localizedDescription))")
                   }
             }
           }
       return localIDs
   }
    
    func getImageMetadata(for asset: PHAsset) -> [String: Any]? {
        NSUbiquitousKeyValueStore.default.synchronize()
        let aid = localId2CloudId([asset.localIdentifier]).first ?? asset.localIdentifier
        if let metaStore = NSUbiquitousKeyValueStore.default.object(forKey: "LumaEdits") as? [String: [String: Any]] {
            return metaStore[aid] ?? [:]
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
                print("Error adding asset to album: \(String(describing: error?.localizedDescription))")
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
