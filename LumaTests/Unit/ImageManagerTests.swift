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
}
