//
//  ImageManagerTests.swift
//  LumaTests
//
//  Unit tests for ImageManager disk persistence
//

import XCTest
@testable import Luma

final class ImageManagerTests: XCTestCase {

    let testFolderName = "TestImages_\(UUID().uuidString)"

    override func tearDown() {
        // Cleanup test folder
        ImageManager.clearImagesOnDisk(folderName: testFolderName)

        // Remove test folder completely
        let fileManager = FileManager.default
        let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documentDirectory.appendingPathComponent(testFolderName, isDirectory: true)
        try? fileManager.removeItem(at: folderURL)

        super.tearDown()
    }

    // MARK: - saveImagesToDisk() Tests

    func testSaveImagesToDisk_createsFolder() {
        let testImage = TestImageFactory.createSolidColorImage(color: .red)
        let images = ["test-id": testImage]

        ImageManager.saveImagesToDisk(images, folderName: testFolderName)

        let fileManager = FileManager.default
        let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documentDirectory.appendingPathComponent(testFolderName, isDirectory: true)

        var isDirectory: ObjCBool = false
        let exists = fileManager.fileExists(atPath: folderURL.path, isDirectory: &isDirectory)

        XCTAssertTrue(exists, "Folder should exist")
        XCTAssertTrue(isDirectory.boolValue, "Should be a directory")
    }

    func testSaveImagesToDisk_savesImageFile() {
        let testImage = TestImageFactory.createSolidColorImage(color: .blue)
        let testId = "test-image-id"
        let images = [testId: testImage]

        ImageManager.saveImagesToDisk(images, folderName: testFolderName)

        // Verify file exists
        let fileManager = FileManager.default
        let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documentDirectory.appendingPathComponent(testFolderName, isDirectory: true)

        do {
            // The folder contains the saved JPEGs plus the .id_mapping.json
            // bookkeeping file, so count only the images.
            let contents = try fileManager.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil)
            let jpegs = contents.filter { $0.pathExtension == "jpg" }
            XCTAssertEqual(jpegs.count, 1, "Should have one image file")
            XCTAssertTrue(jpegs[0].lastPathComponent.hasSuffix(".jpg"), "File should be JPEG")
        } catch {
            XCTFail("Failed to list directory contents: \(error)")
        }
    }

    func testSaveImagesToDisk_savesMultipleImages() {
        let images = [
            "id1": TestImageFactory.createSolidColorImage(color: .red),
            "id2": TestImageFactory.createSolidColorImage(color: .green),
            "id3": TestImageFactory.createSolidColorImage(color: .blue)
        ]

        ImageManager.saveImagesToDisk(images, folderName: testFolderName)

        let fileManager = FileManager.default
        let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documentDirectory.appendingPathComponent(testFolderName, isDirectory: true)

        do {
            // Count only the images; the folder also holds .id_mapping.json.
            let contents = try fileManager.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil)
            let jpegs = contents.filter { $0.pathExtension == "jpg" }
            XCTAssertEqual(jpegs.count, 3, "Should have three image files")
        } catch {
            XCTFail("Failed to list directory contents: \(error)")
        }
    }

    // MARK: - loadImagesFromDisk() Tests

    func testLoadImagesFromDisk_loadsAllImages() {
        // Save test images first
        let testImage1 = TestImageFactory.createSolidColorImage(color: .red)
        let testImage2 = TestImageFactory.createSolidColorImage(color: .blue)
        ImageManager.saveImagesToDisk(["id1": testImage1, "id2": testImage2], folderName: testFolderName)

        let loaded = ImageManager.loadImagesFromDisk(folderName: testFolderName)

        XCTAssertEqual(loaded.count, 2, "Should load both images")
        XCTAssertNotNil(loaded["id1"], "Should contain id1")
        XCTAssertNotNil(loaded["id2"], "Should contain id2")
    }

    func testLoadImagesFromDisk_filtersById() {
        let testImage1 = TestImageFactory.createSolidColorImage(color: .red)
        let testImage2 = TestImageFactory.createSolidColorImage(color: .blue)
        ImageManager.saveImagesToDisk(["id1": testImage1, "id2": testImage2], folderName: testFolderName)

        let loaded = ImageManager.loadImagesFromDisk(folderName: testFolderName, ids: ["id1"])

        XCTAssertEqual(loaded.count, 1, "Should only load filtered image")
        XCTAssertNotNil(loaded["id1"], "Should contain id1")
        XCTAssertNil(loaded["id2"], "Should not contain id2")
    }

    func testLoadImagesFromDisk_appliesMaxWidth() {
        let largeImage = TestImageFactory.createSolidColorImage(color: .green, size: CGSize(width: 1000, height: 1000))
        ImageManager.saveImagesToDisk(["large": largeImage], folderName: testFolderName)

        let loaded = ImageManager.loadImagesFromDisk(folderName: testFolderName, maxWidth: 100)

        XCTAssertNotNil(loaded["large"])
        if let loadedImage = loaded["large"] {
            XCTAssertLessThanOrEqual(loadedImage.size.width, 100, "Width should be scaled down")
        }
    }

    func testLoadImagesFromDisk_returnsEmptyForNonexistentFolder() {
        let loaded = ImageManager.loadImagesFromDisk(folderName: "NonexistentFolder_\(UUID().uuidString)")

        XCTAssertTrue(loaded.isEmpty, "Should return empty for nonexistent folder")
    }

    func testLoadImagesFromDisk_preservesImageData() {
        let originalImage = TestImageFactory.createSolidColorImage(color: .cyan, size: CGSize(width: 50, height: 50))
        ImageManager.saveImagesToDisk(["test": originalImage], folderName: testFolderName)

        let loaded = ImageManager.loadImagesFromDisk(folderName: testFolderName)

        XCTAssertNotNil(loaded["test"], "Image should be loaded from disk")
        if let loadedImage = loaded["test"] {
            // Verify image was loaded successfully - size may vary due to scale factor
            XCTAssertGreaterThan(loadedImage.size.width, 0, "Loaded image should have positive width")
            XCTAssertGreaterThan(loadedImage.size.height, 0, "Loaded image should have positive height")
        }
    }

    // MARK: - clearImagesOnDisk() Tests

    func testClearImagesOnDisk_removesAllImages() {
        let testImage = TestImageFactory.createSolidColorImage(color: .red)
        ImageManager.saveImagesToDisk(["test": testImage], folderName: testFolderName)

        // Verify image exists
        var loaded = ImageManager.loadImagesFromDisk(folderName: testFolderName)
        XCTAssertEqual(loaded.count, 1, "Should have one image before clear")

        ImageManager.clearImagesOnDisk(folderName: testFolderName)

        loaded = ImageManager.loadImagesFromDisk(folderName: testFolderName)
        XCTAssertTrue(loaded.isEmpty, "Should be empty after clear")
    }

    func testClearImagesOnDisk_handlesEmptyFolder() {
        // Create empty folder
        let fileManager = FileManager.default
        let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documentDirectory.appendingPathComponent(testFolderName, isDirectory: true)
        try? fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)

        // Should not crash
        ImageManager.clearImagesOnDisk(folderName: testFolderName)

        XCTAssertTrue(true, "Should handle empty folder without crashing")
    }

    func testClearImagesOnDisk_handlesNonexistentFolder() {
        // Should not crash
        ImageManager.clearImagesOnDisk(folderName: "NonexistentFolder_\(UUID().uuidString)")

        XCTAssertTrue(true, "Should handle nonexistent folder without crashing")
    }

    // MARK: - Integration Tests

    func testSaveAndLoad_roundTrip() {
        let originalImages = [
            "image1": TestImageFactory.createSolidColorImage(color: .red),
            "image2": TestImageFactory.createSolidColorImage(color: .green),
            "image3": TestImageFactory.createSolidColorImage(color: .blue)
        ]

        ImageManager.saveImagesToDisk(originalImages, folderName: testFolderName)
        let loadedImages = ImageManager.loadImagesFromDisk(folderName: testFolderName)

        XCTAssertEqual(loadedImages.count, originalImages.count, "Should load all saved images")
        for key in originalImages.keys {
            XCTAssertNotNil(loadedImages[key], "Should contain \(key)")
        }
    }

    // MARK: - Mapping schema v2 (style titles)

    private var mappingFileURL: URL {
        let documentDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentDirectory.appendingPathComponent(testFolderName, isDirectory: true).appendingPathComponent(".id_mapping.json")
    }

    func testLegacyV1Mapping_isReadAndMigratedToV2OnNextSave() throws {
        // Write an image + a legacy v1 mapping file (plain id → hash strings).
        let image = TestImageFactory.createSolidColorImage(color: .red)
        ImageManager.saveImagesToDisk(["legacy-id": image], folderName: testFolderName)
        let legacy = ["legacy-id": ImageManager.hashedFilename(for: "legacy-id")]
        try JSONEncoder().encode(legacy).write(to: mappingFileURL)

        // Legacy format must still resolve ids when loading.
        let loaded = ImageManager.loadImagesFromDisk(folderName: testFolderName)
        XCTAssertNotNil(loaded["legacy-id"], "Legacy v1 mapping should still resolve ids")
        XCTAssertEqual(ImageManager.styleMetadata(folderName: testFolderName)["legacy-id"], StyleMetadata())

        // Setting a title rewrites the file in the v2 schema with the title persisted.
        XCTAssertTrue(ImageManager.setStyleTitle("Sunset · Warm tones", source: .generated, labels: ["Sunset"], for: "legacy-id", folderName: testFolderName))
        let data = try Data(contentsOf: mappingFileURL)
        let v2 = try JSONDecoder().decode([String: ImageManager.MappingRecord].self, from: data)
        XCTAssertEqual(v2["legacy-id"]?.hash, legacy["legacy-id"])
        XCTAssertEqual(v2["legacy-id"]?.title, "Sunset · Warm tones")
        XCTAssertEqual(v2["legacy-id"]?.titleSource, .generated)

        // And the images still load with the migrated mapping.
        XCTAssertNotNil(ImageManager.loadImagesFromDisk(folderName: testFolderName)["legacy-id"])
    }

    func testSetStyleTitle_unknownId_returnsFalse() {
        XCTAssertFalse(ImageManager.setStyleTitle("Nope", source: .user, for: "missing", folderName: testFolderName))
    }

    func testSaveImagesToDisk_preservesTitleMetadataWhenResaving() {
        let image = TestImageFactory.createSolidColorImage(color: .red)
        ImageManager.saveImagesToDisk(["id1": image], folderName: testFolderName)
        ImageManager.setStyleTitle("Keeper", source: .user, for: "id1", folderName: testFolderName)

        // Re-saving the same id (e.g. refreshing the style image) must keep the title.
        ImageManager.saveImagesToDisk(["id1": TestImageFactory.createSolidColorImage(color: .blue)], folderName: testFolderName)

        let metadata = ImageManager.styleMetadata(folderName: testFolderName)
        XCTAssertEqual(metadata["id1"]?.title, "Keeper")
        XCTAssertEqual(metadata["id1"]?.titleSource, .user)
    }

    func testRemoveImageFromDisk_removesImageMappingAndTitle() {
        ImageManager.saveImagesToDisk([
            "keep-id": TestImageFactory.createSolidColorImage(color: .red),
            "delete-id": TestImageFactory.createSolidColorImage(color: .blue),
        ], folderName: testFolderName)
        ImageManager.setStyleTitle("Doomed", source: .user, for: "delete-id", folderName: testFolderName)

        XCTAssertTrue(ImageManager.removeImageFromDisk(id: "delete-id", folderName: testFolderName))

        let loaded = ImageManager.loadImagesFromDisk(folderName: testFolderName)
        XCTAssertNil(loaded["delete-id"], "Deleted style must be gone from disk")
        XCTAssertNotNil(loaded["keep-id"], "Other styles must survive a single delete")
        XCTAssertNil(ImageManager.styleMetadata(folderName: testFolderName)["delete-id"], "Title metadata must be removed with the style")
        XCTAssertNotNil(ImageManager.styleMetadata(folderName: testFolderName)["keep-id"])
    }

    func testRemoveImageFromDisk_unknownId_returnsFalse() {
        XCTAssertFalse(ImageManager.removeImageFromDisk(id: "missing", folderName: testFolderName))
    }

    // MARK: - styleIds + legacy adoption (createIfMissing)

    /// Writes a style the way pre-mapping builds did: `base64(id).jpg` on
    /// disk with NO `.id_mapping.json` record.
    private func saveLegacyStyle(id: String) {
        let fileManager = FileManager.default
        let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documentDirectory.appendingPathComponent(testFolderName, isDirectory: true)
        try? fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let data = TestImageFactory.createSolidColorImage(color: .red).jpegData(compressionQuality: 0.9)!
        try? data.write(to: folderURL.appendingPathComponent("\(id.base64Encoded()!).jpg"))
    }

    func testStyleIds_unionsMappingAndLegacyFilesOnDisk() {
        ImageManager.saveImagesToDisk(["mapped-id": TestImageFactory.createSolidColorImage(color: .blue)], folderName: testFolderName)
        saveLegacyStyle(id: "legacy-id")

        let ids = ImageManager.styleIds(folderName: testFolderName)

        XCTAssertEqual(ids, ["legacy-id", "mapped-id"], "Both mapped and legacy on-disk styles must be reported, sorted")
    }

    func testStyleIds_emptyFolder_returnsEmpty() {
        XCTAssertTrue(ImageManager.styleIds(folderName: testFolderName).isEmpty)
    }

    func testSetStyleTitle_createIfMissing_adoptsLegacyStyle_deleteStillWorks() {
        saveLegacyStyle(id: "legacy-id")

        XCTAssertFalse(ImageManager.setStyleTitle("Nope", source: .generated, for: "legacy-id", folderName: testFolderName),
                       "Without createIfMissing an unmapped id must still be a no-op")
        XCTAssertTrue(ImageManager.setStyleTitle("Sunset · Warm tones", source: .generated, labels: ["Sunset"], for: "legacy-id", folderName: testFolderName, createIfMissing: true))

        let metadata = ImageManager.styleMetadata(folderName: testFolderName)
        XCTAssertEqual(metadata["legacy-id"]?.title, "Sunset · Warm tones")

        // The adopted record must point at the legacy file so delete removes it.
        XCTAssertTrue(ImageManager.removeImageFromDisk(id: "legacy-id", folderName: testFolderName))
        let fileManager = FileManager.default
        let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let legacyURL = documentDirectory
            .appendingPathComponent(testFolderName, isDirectory: true)
            .appendingPathComponent("\("legacy-id".base64Encoded()!).jpg")
        XCTAssertFalse(fileManager.fileExists(atPath: legacyURL.path), "Deleting an adopted legacy style must remove its legacy-named file")
    }

    func testStyleMetadata_roundTripsTitlesSourcesAndLabels() {
        ImageManager.saveImagesToDisk([
            "id1": TestImageFactory.createSolidColorImage(color: .red),
            "id2": TestImageFactory.createSolidColorImage(color: .blue),
        ], folderName: testFolderName)
        ImageManager.setStyleTitle("Sunset · Warm tones", source: .generated, labels: ["Sunset"], for: "id1", folderName: testFolderName)
        ImageManager.setStyleTitle("My Look", source: .user, for: "id2", folderName: testFolderName)

        let metadata = ImageManager.styleMetadata(folderName: testFolderName)

        XCTAssertEqual(metadata["id1"], StyleMetadata(title: "Sunset · Warm tones", titleSource: .generated, labels: ["Sunset"]))
        XCTAssertEqual(metadata["id2"], StyleMetadata(title: "My Look", titleSource: .user, labels: nil))
    }
}
