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

/// Who produced a style's title. User-set titles always beat generated ones.
enum StyleTitleSource: String, Codable {
    case user
    case generated
}

/// Descriptive metadata stored alongside a style's id→hash mapping entry.
struct StyleMetadata: Codable, Equatable {
    var title: String?
    var titleSource: StyleTitleSource?
    /// Vision classification labels used to build the title (also Spotlight keywords).
    var labels: [String]?
}

class ImageManager {
    /// One entry in the id-mapping file: the hashed filename plus optional
    /// descriptive metadata (v2 schema; v1 was a plain id→hash string map).
    struct MappingRecord: Codable, Equatable {
        var hash: String
        var title: String?
        var titleSource: StyleTitleSource?
        var labels: [String]?
    }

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

    /// Loads the id-to-record mapping from disk. Reads the v2 schema
    /// (id → {hash, title, …}) and transparently migrates the legacy v1
    /// schema (id → hash string); the next save rewrites it as v2.
    private static func loadMapping(folderName: String) -> [String: MappingRecord] {
        let url = mappingFileURL(folderName: folderName)
        guard let data = try? Data(contentsOf: url) else { return [:] }
        if let mapping = try? JSONDecoder().decode([String: MappingRecord].self, from: data) {
            return mapping
        }
        // Legacy v1 format: plain id → hash strings.
        if let legacy = try? JSONDecoder().decode([String: String].self, from: data) {
            return legacy.mapValues { MappingRecord(hash: $0) }
        }
        return [:]
    }

    /// Saves the id-to-record mapping to disk (always in the v2 schema).
    private static func saveMapping(_ mapping: [String: MappingRecord], folderName: String) {
        let url = mappingFileURL(folderName: folderName)
        if let data = try? JSONEncoder().encode(mapping) {
            try? data.write(to: url, options: [.atomic, .completeFileProtection])
        }
    }

    // MARK: - Style title metadata

    /// All style metadata (title/titleSource/labels) keyed by style id.
    public static func styleMetadata(folderName: String) -> [String: StyleMetadata] {
        loadMapping(folderName: folderName).mapValues {
            StyleMetadata(title: $0.title, titleSource: $0.titleSource, labels: $0.labels)
        }
    }

    /// Sets a style's title, honoring precedence: a `.generated` title never
    /// overwrites an existing `.user` title. Pass a nil/empty user title to
    /// clear the user override (falling back to a future generated title).
    /// Returns true if the mapping was changed.
    @discardableResult
    public static func setStyleTitle(_ title: String?, source: StyleTitleSource, labels: [String]? = nil, for id: String, folderName: String) -> Bool {
        var mapping = loadMapping(folderName: folderName)
        guard var record = mapping[id] else { return false }
        if source == .generated, record.titleSource == .user, record.title != nil {
            // Keep label keywords fresh for Spotlight, but never clobber a user title.
            if let labels, record.labels != labels {
                record.labels = labels
                mapping[id] = record
                saveMapping(mapping, folderName: folderName)
            }
            return false
        }
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty {
            record.title = trimmed
            record.titleSource = source
        } else {
            record.title = nil
            record.titleSource = nil
        }
        if let labels { record.labels = labels }
        mapping[id] = record
        saveMapping(mapping, folderName: folderName)
        return true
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
                var record = mapping[item.key] ?? MappingRecord(hash: hash)
                record.hash = hash
                mapping[item.key] = record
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
        let reverseMapping = Dictionary(mapping.map { ($0.value.hash, $0.key) }, uniquingKeysWith: { first, _ in first })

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

    /// Removes a single image (and its mapping entry, including any title
    /// metadata) from disk. Returns true if the id was known.
    @discardableResult
    public static func removeImageFromDisk(id: String, folderName: String) -> Bool {
        let fileManager = FileManager.default
        let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documentDirectory.appendingPathComponent(folderName, isDirectory: true)

        var mapping = loadMapping(folderName: folderName)
        guard let record = mapping.removeValue(forKey: id) else { return false }
        let fileURL = folderURL.appendingPathComponent("\(record.hash).jpg")
        try? fileManager.removeItem(at: fileURL)
        saveMapping(mapping, folderName: folderName)
        return true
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
