//
//  ImageManager.swift
//  Luma
//
//  Created by Blaine Miller on 1/25/25.
//

import UIKit
import os
import CryptoKit

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "ImageManager")

class ImageManager {
    /// Returns a SHA-256 hash of the input string, suitable for use as a filename.
    static func hashedFilename(for id: String) -> String {
        let digest = SHA256.hash(data: Data(id.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Returns a mapping file URL that stores id-to-hash associations for a folder.
    private static func mappingFileURL(folderName: String) -> URL {
        let documentDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentDirectory.appendingPathComponent(folderName, isDirectory: true).appendingPathComponent(".id_mapping.json")
    }

    /// Loads the id-to-hash mapping from disk.
    private static func loadMapping(folderName: String) -> [String: String] {
        let url = mappingFileURL(folderName: folderName)
        guard let data = try? Data(contentsOf: url),
              let mapping = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return mapping
    }

    /// Saves the id-to-hash mapping to disk.
    private static func saveMapping(_ mapping: [String: String], folderName: String) {
        let url = mappingFileURL(folderName: folderName)
        if let data = try? JSONEncoder().encode(mapping) {
            try? data.write(to: url, options: [.atomic, .completeFileProtection])
        }
    }

    public static func saveImagesToDisk(_ images: [String:UIImage], folderName: String) {
        let fileManager = FileManager.default
        let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documentDirectory.appendingPathComponent(folderName, isDirectory: true)

        do {
            try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])

            var mapping = loadMapping(folderName: folderName)
            for item in images {
                let imageData = item.value.jpegData(compressionQuality: 1.0)
                let hash = hashedFilename(for: item.key)
                let fileName = "\(hash).jpg"
                let fileURL = folderURL.appendingPathComponent(fileName)
                try imageData?.write(to: fileURL, options: [.atomic, .completeFileProtection])
                mapping[item.key] = hash
            }
            saveMapping(mapping, folderName: folderName)
        } catch {
            logger.error("Error saving images: \(error.localizedDescription, privacy: .public)")
        }
    }

    public static func loadImagesFromDisk(folderName: String, ids: [String]? = nil, maxWidth: CGFloat? = nil) -> [String:UIImage] {
        let fileManager = FileManager.default
        let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documentDirectory.appendingPathComponent(folderName, isDirectory: true)

        var images = [String:UIImage]()
        let mapping = loadMapping(folderName: folderName)
        // Build reverse lookup: hash -> id
        let reverseMapping = Dictionary(mapping.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })

        do {
            let contents = try FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: [.contentModificationDateKey], options: [])

                // Sort by modification date
                let sortedContents = contents.sorted { (url1, url2) -> Bool in
                    do {
                        let attr1 = try url1.resourceValues(forKeys: [.contentModificationDateKey])
                        let attr2 = try url2.resourceValues(forKeys: [.contentModificationDateKey])

                        if let date1 = attr1.contentModificationDate, let date2 = attr2.contentModificationDate {
                            return date1 > date2 // Sort by most recent first
                        }
                    } catch {
                        logger.debug("Error sorting files")
                    }
                    return false
                }
            for url in sortedContents {
                let filenameWithoutExt = String(url.lastPathComponent.split(separator: ".")[0])
                // Try reverse mapping first (new SHA-256 format), fall back to legacy base64
                let id: String
                if let mappedId = reverseMapping[filenameWithoutExt] {
                    id = mappedId
                } else if let decoded = filenameWithoutExt.base64Decoded() {
                    id = decoded
                } else {
                    continue
                }
                if let ids = ids, !ids.contains(id) {
                    continue;
                }

                if let imageData = try? Data(contentsOf: url), let image = UIImage(data: imageData) {
                    if let maxWidth = maxWidth, let scaledImage = image.scaleImage(toWidth: maxWidth) {
                        images.updateValue(scaledImage, forKey: id)
                    } else {
                        images.updateValue(image, forKey: id)
                    }
                }
            }
        } catch {
            logger.error("Error loading images: \(error.localizedDescription, privacy: .public)")
        }

        return images
    }

    public static func clearImagesOnDisk(folderName: String){
        let fileManager = FileManager.default
        let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documentDirectory.appendingPathComponent(folderName, isDirectory: true)
        do {
            let fileURLs = try fileManager.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil)
            for url in fileURLs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                if let imageData = try? Data(contentsOf: url), let _ = UIImage(data: imageData) {
                    try FileManager.default.removeItem(at: url)
                }
            }
            // Clear the mapping file as well
            let mappingURL = mappingFileURL(folderName: folderName)
            try? FileManager.default.removeItem(at: mappingURL)
        } catch {
            logger.error("Error clearing images: \(error.localizedDescription, privacy: .public)")
        }
    }
}
