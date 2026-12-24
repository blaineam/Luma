//
//  SupportingUnitsTests.swift
//  LumaTests
//
//  The smaller pieces around the edit pipeline: the style picker's library,
//  the Shortcuts thumbnail, legacy base64 filenames, the diagnostics log,
//  the export sheet's "what is left out" message, horizon detection, and the
//  guarantee that a test run never touches a real library.
//

import XCTest
import ImageIO
@testable import Luma

final class StyleLibraryPickerTests: XCTestCase {

    private let folder = "StyleLibraryPickerTests_\(UUID().uuidString)"

    override func tearDown() {
        ImageManager.clearImagesOnDisk(folderName: folder)
        try? FileManager.default.removeItem(at: LumaStorage.folderURL(folder))
        super.tearDown()
    }

    private func image(_ color: UIColor, width: CGFloat = 800) -> UIImage {
        TestImageFactory.createSolidColorImage(color: color, size: CGSize(width: width, height: width / 2))
    }

    func testAnEmptyLibraryHasNoItems() {
        XCTAssertTrue(StyleLibrary.pickerItems(folderName: folder).isEmpty)
    }

    func testItemsAreTitledAndSortedByName() {
        ImageManager.saveImagesToDisk(["id-b": image(.red), "id-a": image(.blue), "id-c": image(.green)],
                                      folderName: folder)
        ImageManager.setStyleTitle("zebra stripes", source: .user, for: "id-a", folderName: folder, createIfMissing: true)
        ImageManager.setStyleTitle("Autumn", source: .generated, for: "id-c", folderName: folder, createIfMissing: true)

        let items = StyleLibrary.pickerItems(folderName: folder)
        XCTAssertEqual(items.count, 3)
        // "id-b" has no title, so it is "Style n" by its place among the ids.
        XCTAssertEqual(items.map(\.title), ["Autumn", "Style 2", "zebra stripes"],
                       "case-insensitive by title; untitled styles numbered by id order")
        XCTAssertEqual(items.map(\.id), ["id-c", "id-b", "id-a"])
        XCTAssertTrue(items.allSatisfy { $0.score == -1 }, "no photo selected, so no score")
    }

    func testDecodesAreBoundedByMaxWidth() throws {
        ImageManager.saveImagesToDisk(["big": image(.orange, width: 1200)], folderName: folder)
        let item = try XCTUnwrap(StyleLibrary.pickerItems(maxWidth: 128, folderName: folder).first)
        XCTAssertLessThanOrEqual(item.image.size.width * item.image.scale, 128 + 1)
    }
}

final class LatestPhotoThumbnailTests: XCTestCase {

    func testTheThumbnailIsBoundedAndDecodable() throws {
        let big = TestImageFactory.createGradientImage(startColor: .red, endColor: .yellow,
                                                       size: CGSize(width: 1200, height: 800))
        let data = try XCTUnwrap(big.jpegData(compressionQuality: 0.9))
        let thumb = try XCTUnwrap(PhotoKitLatestPhotoProvider.thumbnailData(from: data, maxPixelSize: 200))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(thumb as CFData, nil))
        let cg = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertLessThanOrEqual(max(cg.width, cg.height), 200)
        XCTAssertEqual(Double(cg.width) / Double(cg.height), 1.5, accuracy: 0.05, "aspect is kept")
        XCTAssertLessThan(thumb.count, data.count)
    }

    func testTheThumbnailIsUprightForARotatedPhoto() throws {
        let photo = TestImageFactory.createGradientImage(startColor: .red, endColor: .blue,
                                                         size: CGSize(width: 300, height: 200))
        let data = try XCTUnwrap(TestImageFactory.encodedData(image: photo, type: .jpeg, exifOrientation: .right))
        let thumb = try XCTUnwrap(PhotoKitLatestPhotoProvider.thumbnailData(from: data, maxPixelSize: 150))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(thumb as CFData, nil))
        let cg = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertLessThan(cg.width, cg.height, "the stored landscape is shown portrait, as Photos does")
    }

    func testJunkGivesNoThumbnail() {
        XCTAssertNil(PhotoKitLatestPhotoProvider.thumbnailData(from: Data()))
        XCTAssertNil(PhotoKitLatestPhotoProvider.thumbnailData(from: Data("definitely not an image".utf8)))
    }
}

final class Base64FilenameTests: XCTestCase {

    func testRoundTripsAPhotosIdentifier() {
        let id = "9F983DBA-EC35-42B8-8773-B597CF782EDD/L0/001"
        let encoded = id.base64Encoded()
        XCTAssertNotNil(encoded)
        XCTAssertNotEqual(encoded, id)
        XCTAssertEqual(encoded?.base64Decoded(), id)
        XCTAssertEqual("hello".base64Encoded(), "aGVsbG8=")
        XCTAssertEqual("aGVsbG8=".base64Decoded(), "hello")
    }

    func testRoundTripsUnicode() {
        XCTAssertEqual("Café · 日本".base64Encoded()?.base64Decoded(), "Café · 日本")
    }

    func testInvalidInputDecodesToNil() {
        XCTAssertNil("not base64!!".base64Decoded())
        XCTAssertNil("/w==".base64Decoded(), "valid base64 of bytes that are not UTF-8")
    }

    func testEmptyString() {
        XCTAssertEqual("".base64Encoded(), "")
        XCTAssertEqual("".base64Decoded(), "")
    }
}

final class LumaDiagnosticsTests: XCTestCase {

    override func setUp() {
        super.setUp()
        LumaDiagnostics.flush()
        try? FileManager.default.removeItem(at: LumaDiagnostics.fileURL)
    }

    override func tearDown() {
        LumaDiagnostics.flush()
        try? FileManager.default.removeItem(at: LumaDiagnostics.fileURL)
        super.tearDown()
    }

    private func contents() -> String {
        LumaDiagnostics.flush()
        return (try? String(contentsOf: LumaDiagnostics.fileURL, encoding: .utf8)) ?? ""
    }

    func testALineIsWrittenWithItsCategory() {
        let marker = UUID().uuidString
        LumaDiagnostics.log("probe \(marker)", category: "studio")
        let text = contents()
        XCTAssertTrue(text.contains("studio: probe \(marker)"))
        XCTAssertTrue(text.hasSuffix("\n"))
    }

    func testNewlinesInAMessageCannotForgeALogLine() {
        let marker = UUID().uuidString
        LumaDiagnostics.log("recipe refused: \(marker)\n2026-01-01T00:00:00Z [Luma] save: forged\r\tend", category: "recipe")
        let text = contents()
        XCTAssertTrue(text.contains(marker))
        XCTAssertFalse(text.split(separator: "\n").contains { $0.hasPrefix("2026-01-01T00:00:00Z [Luma] save: forged") })
        XCTAssertEqual(text.split(separator: "\n").count, 1)
    }

    func testAnOverlongMessageIsCut() {
        LumaDiagnostics.log(String(repeating: "x", count: 5000))
        XCTAssertLessThan(contents().count, LumaDiagnostics.maximumMessageLength + 200)
    }

    func testTheFileLivesWhereDevicectlCanReachIt() {
        XCTAssertEqual(LumaDiagnostics.fileURL.deletingLastPathComponent().lastPathComponent, "Library")
    }

    func testLinesAppendInOrder() {
        LumaDiagnostics.log("first")
        LumaDiagnostics.log("second")
        let text = contents()
        let first = text.range(of: "save: first")
        let second = text.range(of: "save: second")
        XCTAssertNotNil(first)
        XCTAssertNotNil(second)
        if let first, let second { XCTAssertLessThan(first.lowerBound, second.lowerBound) }
    }

    func testTheLogIsTrimmedAndKeepsTheNewestLines() throws {
        // Each entry is capped at `maximumMessageLength`, so it takes many to pass the 64 KB cap.
        let filler = String(repeating: "x", count: LumaDiagnostics.maximumMessageLength - 20)
        for i in 0..<400 { LumaDiagnostics.log("line \(i) \(filler)") }
        LumaDiagnostics.log("the newest line")
        LumaDiagnostics.flush()
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: LumaDiagnostics.fileURL.path)[.size] as? Int)
        XCTAssertLessThanOrEqual(size, LumaDiagnostics.maximumBytes + 2048, "bounded near the cap")
        let text = contents()
        XCTAssertTrue(text.contains("the newest line"))
        XCTAssertFalse(text.contains("line 0 "), "the oldest lines are the ones dropped")
    }
}

final class ExportNoticeTests: XCTestCase {

    private func recipe(layers: Int, spots: Int) -> LumaRecipe {
        var recipe = LumaRecipe()
        recipe.base.exposure = 0.2
        for _ in 0..<layers {
            var layer = MaskedLayer(mask: LumaMask(kind: .linearGradient))
            layer.adjustments.exposure = 0.3
            recipe.layers.append(layer)
        }
        for i in 0..<spots {
            recipe.retouch.append(HealSpot(center: NormalizedPoint(x: 0.1 * Float(i + 1), y: 0.5), radius: 0.03))
        }
        return recipe
    }

    private func requireEnglish() throws {
        try XCTSkipUnless(Locale.current.language.languageCode == .english, "wording is checked in English")
    }

    func testAGlobalOnlyEditWarnsAboutNothing() throws {
        try requireEnglish()
        let message = EditCard.exportMessage(for: recipe(layers: 0, spots: 0))
        XCTAssertFalse(message.contains("mask"))
        XCTAssertFalse(message.contains("retouch"))
    }

    func testMasksAreNamedWithTheirCount() throws {
        try requireEnglish()
        let message = EditCard.exportMessage(for: recipe(layers: 2, spots: 0))
        XCTAssertTrue(message.contains("masks"))
        XCTAssertTrue(message.contains("2 masked adjustments"))
        XCTAssertFalse(message.contains("retouching"))
    }

    func testRetouchIsNamedWithItsCount() throws {
        try requireEnglish()
        let message = EditCard.exportMessage(for: recipe(layers: 0, spots: 3))
        XCTAssertTrue(message.contains("retouching"))
        XCTAssertTrue(message.contains("3 repaired spots"))
    }

    func testBothAreNamedTogether() throws {
        try requireEnglish()
        let message = EditCard.exportMessage(for: recipe(layers: 1, spots: 4))
        XCTAssertTrue(message.contains("masks or retouching"))
        XCTAssertTrue(message.contains("1 masked adjustments"))
        XCTAssertTrue(message.contains("4 repaired spots"))
    }

    func testADisabledLayerIsNotCountedAsLeftOut() throws {
        try requireEnglish()
        var withOff = recipe(layers: 2, spots: 0)
        withOff.layers[1].isEnabled = false
        XCTAssertTrue(EditCard.exportMessage(for: withOff).contains("1 masked adjustments"))
    }
}

final class AutoStraightenFixtureTests: XCTestCase {

    /// A sky over a sea, with the horizon tilted by `degrees`.
    private func horizon(tilted degrees: CGFloat) -> UIImage {
        let size = CGSize(width: 640, height: 480)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor(red: 0.55, green: 0.75, blue: 0.95, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let cg = context.cgContext
            cg.translateBy(x: size.width / 2, y: size.height / 2)
            cg.rotate(by: degrees * .pi / 180)
            UIColor(red: 0.05, green: 0.2, blue: 0.35, alpha: 1).setFill()
            cg.fill(CGRect(x: -size.width, y: 0, width: size.width * 2, height: size.height))
        }
    }

    func testATiltedHorizonIsFoundAndItsAngleRecovered() throws {
        let tilt: Float = 6
        guard let angle = AutoStraighten.angle(for: horizon(tilted: CGFloat(tilt))) else {
            #if targetEnvironment(simulator)
            throw XCTSkip("VNDetectHorizonRequest finds no horizon on the Simulator; the mac suite runs this for real")
            #else
            return XCTFail("a clean 6° horizon must be detected")
            #endif
        }
        XCTAssertEqual(abs(angle), tilt, accuracy: 2, "recovers the tilt within two degrees")
        // And the opposite tilt gives the opposite answer.
        let opposite = try XCTUnwrap(AutoStraighten.angle(for: horizon(tilted: CGFloat(-tilt))))
        XCTAssertEqual(opposite, -angle, accuracy: 2)
    }

    /// A level horizon must not be reported as a tilt. Vision may answer
    /// "no horizon" for one that is already level, which is fine — the
    /// editor then leaves the photo alone; what must never happen is a
    /// confident non-zero angle.
    func testALevelHorizonIsNotReportedAsATilt() {
        if let angle = AutoStraighten.angle(for: horizon(tilted: 0)) {
            XCTAssertEqual(angle, 0, accuracy: 1.5)
        }
    }
}

final class TestStorageIsolationTests: XCTestCase {

    /// A test run must never touch a real library. On the Mac an unsigned,
    /// unsandboxed test host would otherwise resolve the shipping app's real
    /// App Group container — and tests here clear presets and style folders.
    func testATestRunUsesAScratchStore() {
        XCTAssertTrue(LumaStorage.isHostingTests)
        XCTAssertEqual(LumaStorage.root, LumaStorage.testRoot)
        XCTAssertTrue(LumaStorage.root.path.hasPrefix(FileManager.default.temporaryDirectory.path))
        if let real = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: LumaStorage.appGroupIdentifier) {
            XCTAssertNotEqual(LumaStorage.root.standardizedFileURL, real.standardizedFileURL)
        }
    }

    /// The same rule for the Photos library. The unsigned Mac Catalyst host
    /// shares the shipping app's bundle id and so inherits the owner's real
    /// Photos access; tests that need Photos would create, edit and delete
    /// pictures in that real library. Under XCTest on the Mac the library
    /// reads as off-limits unless a run opts in explicitly.
    func testATestRunOnTheMacLeavesTheRealPhotosLibraryAlone() throws {
        #if targetEnvironment(macCatalyst)
        try XCTSkipIf(ProcessInfo.processInfo.environment["LUMA_TESTS_USE_REAL_PHOTOS"] == "1",
                      "this run opted into the real Photos library")
        XCTAssertEqual(PhotoLibraryManager.readWriteAuthorizationStatus, .denied)
        XCTAssertFalse(PhotoLibraryManager.isLibraryReadable)
        XCTAssertTrue(PhotoLibraryManager.shared.fetchEdits().isEmpty)
        #else
        throw XCTSkip("the Simulator's test host has its own, empty Photos library")
        #endif
    }
}

/// The welcome wall's position is read off the clock, not animated (an
/// animation in flight made the Mac ignore clicks on alerts).
final class WelcomeWallTests: XCTestCase {
    func testTheWallTravelsOneLapPerPeriodAndStartsOver() {
        let period = WelcomeView.wallPeriod
        XCTAssertEqual(WelcomeView.wallOffset(at: 0, travel: -800), 0)
        XCTAssertEqual(WelcomeView.wallOffset(at: period / 4, travel: -800), -200, accuracy: 0.001)
        XCTAssertEqual(WelcomeView.wallOffset(at: period, travel: -800), 0, accuracy: 0.001)
        XCTAssertEqual(WelcomeView.wallOffset(at: period * 2.5, travel: -800), -400, accuracy: 0.001)
    }
}
