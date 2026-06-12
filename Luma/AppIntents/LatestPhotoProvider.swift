//
//  LatestPhotoProvider.swift
//  Luma
//
//  Supplies the user's most-recent library photo for Siri / bare-Spotlight
//  invocations of Apply Style that arrive without a Photo parameter. Siri
//  voice invocations cannot present a file/photo picker for IntentFile
//  parameters (a request-value dialog just loops), so the intent instead
//  defaults to the latest photo behind a confirmation — and this provider's
//  errors drive the open-app fallback when that isn't possible.
//

import Photos
import UIKit
import ImageIO

/// The user's most-recent library photo, ready for the intent pipeline.
struct LatestPhoto {
    let data: Data
    let filename: String
    /// Small JPEG for the confirmation snippet (nil when it can't be made cheaply).
    let thumbnailData: Data?
}

/// Why a latest photo could not be produced — every case lands on the
/// open-app fallback, where the in-app flow can prompt and pick properly.
enum LatestPhotoError: Error {
    /// Photos permission is denied/restricted — or not yet determined, since
    /// an intent running in the background cannot present the permission prompt.
    case noAccess
    /// Access is granted but no image assets are visible
    /// (e.g. an empty library, or a limited selection with nothing in it).
    case noPhotos
    /// The asset exists but its image data could not be loaded.
    case loadFailed
}

/// Abstraction over "fetch the user's most recent photo" so tests can mock it.
protocol LatestPhotoProviding {
    func fetchLatestPhoto() async throws -> LatestPhoto
}

/// Production implementation backed by PhotoKit.
final class PhotoKitLatestPhotoProvider: LatestPhotoProviding {
    func fetchLatestPhoto() async throws -> LatestPhoto {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized, .limited:
            break
        default:
            throw LatestPhotoError.noAccess
        }

        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 1
        guard let asset = PHAsset.fetchAssets(with: .image, options: options).firstObject else {
            throw LatestPhotoError.noPhotos
        }

        let data = try await imageData(for: asset)
        let resource = PHAssetResource.assetResources(for: asset).first { $0.type == .photo }
        return LatestPhoto(
            data: data,
            filename: resource?.originalFilename ?? "Latest Photo.jpg",
            thumbnailData: Self.thumbnailData(from: data)
        )
    }

    private func imageData(for asset: PHAsset) async throws -> Data {
        let options = PHImageRequestOptions()
        options.version = .current
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        return try await withCheckedThrowingContinuation { continuation in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                if let data {
                    continuation.resume(returning: data)
                } else if let error = info?[PHImageErrorKey] as? Error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(throwing: LatestPhotoError.loadFailed)
                }
            }
        }
    }

    /// Downsampled JPEG via ImageIO (no full-size decode — cheap enough for
    /// an intent context).
    static func thumbnailData(from data: Data, maxPixelSize: CGFloat = 256) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.7)
    }
}

/// Factory the intents resolve their provider from; tests can swap in a mock.
enum LatestPhotoProviderFactory {
    static var make: () -> LatestPhotoProviding = { PhotoKitLatestPhotoProvider() }
}
