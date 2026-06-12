//
//  StyleTitleGeneratorTests.swift
//  LumaTests
//
//  Hermetic tests for Vision-generated style titles: title composition
//  from mocked classifications + deterministic tone buckets, the naming
//  engine's precedence rules (user beats generated), and the one-shot
//  launch migration's idempotence. No Vision, no Photos.
//

import XCTest
@testable import Luma

// MARK: - Mock classifier

final class MockStyleClassifier: StyleImageClassifying {
    var results: [StyleClassification] = []
    /// Per-style results keyed by a solid fill color's rough red component, unused unless set.
    private(set) var classifyCallCount = 0

    init(_ results: [StyleClassification] = []) {
        self.results = results
    }

    func classify(_ image: UIImage) -> [StyleClassification] {
        classifyCallCount += 1
        return results
    }
}

final class StyleTitleGeneratorTests: XCTestCase {

    let testFolderName = "TestStyles_\(UUID().uuidString)"
    private var testDefaults: UserDefaults!
    private let suiteName = "LumaStyleTitleTests"

    override func setUp() {
        super.setUp()
        testDefaults = UserDefaults(suiteName: suiteName)
        testDefaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        ImageManager.clearImagesOnDisk(folderName: testFolderName)
        let fileManager = FileManager.default
        let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? fileManager.removeItem(at: documentDirectory.appendingPathComponent(testFolderName, isDirectory: true))
        testDefaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    // MARK: - Tone buckets (deterministic dominant-color analysis)

    func testToneLabel_redImage_isWarmTones() {
        let image = TestImageFactory.createSolidColorImage(color: .red)
        XCTAssertEqual(StyleTitleGenerator.toneLabel(for: image), "Warm tones")
    }

    func testToneLabel_orangeImage_isWarmTones() {
        let image = TestImageFactory.createSolidColorImage(color: .orange)
        XCTAssertEqual(StyleTitleGenerator.toneLabel(for: image), "Warm tones")
    }

    func testToneLabel_blueImage_isCoolBlues() {
        let image = TestImageFactory.createSolidColorImage(color: .blue)
        XCTAssertEqual(StyleTitleGenerator.toneLabel(for: image), "Cool blues")
    }

    func testToneLabel_cyanImage_isCoolBlues() {
        let image = TestImageFactory.createSolidColorImage(color: .cyan)
        XCTAssertEqual(StyleTitleGenerator.toneLabel(for: image), "Cool blues")
    }

    func testToneLabel_grayImage_isMuted() {
        let image = TestImageFactory.createGrayscaleImage(brightness: 0.5)
        XCTAssertEqual(StyleTitleGenerator.toneLabel(for: image), "Muted")
    }

    func testToneLabel_saturatedGreenImage_isVibrant() {
        let image = TestImageFactory.createSolidColorImage(color: .green)
        XCTAssertEqual(StyleTitleGenerator.toneLabel(for: image), "Vibrant")
    }

    func testToneLabel_isDeterministic() {
        let image = TestImageFactory.createGradientImage(startColor: .red, endColor: .orange)
        let first = StyleTitleGenerator.toneLabel(for: image)
        for _ in 0..<5 {
            XCTAssertEqual(StyleTitleGenerator.toneLabel(for: image), first)
        }
    }

    // MARK: - Title composition

    func testComposeTitle_topLabelsPlusTone() {
        let classifications = [
            StyleClassification(identifier: "sunset", confidence: 0.9),
            StyleClassification(identifier: "beach", confidence: 0.7),
        ]
        let (title, labels) = StyleTitleGenerator.composeTitle(classifications: classifications, tone: "Warm tones")
        XCTAssertEqual(title, "Sunset · Beach · Warm tones")
        XCTAssertEqual(labels, ["Sunset", "Beach"])
    }

    func testComposeTitle_filtersLowConfidenceLabels() {
        let classifications = [
            StyleClassification(identifier: "sunset", confidence: 0.9),
            StyleClassification(identifier: "zebra", confidence: 0.1),
        ]
        let (title, labels) = StyleTitleGenerator.composeTitle(classifications: classifications, tone: "Warm tones")
        XCTAssertEqual(title, "Sunset · Warm tones")
        XCTAssertEqual(labels, ["Sunset"])
    }

    // MARK: Fallback ladder — a descriptive title is ALWAYS produced

    func testComposeTitle_nothingConfident_fallsBackToTopOneLabel() {
        let classifications = [
            StyleClassification(identifier: "harbor", confidence: 0.22),
            StyleClassification(identifier: "boat", confidence: 0.18),
        ]
        let (title, labels) = StyleTitleGenerator.composeTitle(classifications: classifications, tone: "Cool blues")
        XCTAssertEqual(title, "Harbor · Cool blues", "Below-threshold top-1 label must still title the style")
        XCTAssertEqual(labels, ["Harbor"])
    }

    func testComposeTitle_onlyNoiseBelowFloor_isToneOnly() {
        let classifications = [StyleClassification(identifier: "zebra", confidence: 0.01)]
        let (title, labels) = StyleTitleGenerator.composeTitle(classifications: classifications, tone: "Muted")
        XCTAssertEqual(title, "Muted", "Sub-floor noise must not name the style")
        XCTAssertTrue(labels.isEmpty)
    }

    func testComposeTitle_capsLabelsAtTwo_bestFirst() {
        let classifications = [
            StyleClassification(identifier: "ocean", confidence: 0.5),
            StyleClassification(identifier: "sunset", confidence: 0.9),
            StyleClassification(identifier: "beach", confidence: 0.7),
        ]
        let (title, _) = StyleTitleGenerator.composeTitle(classifications: classifications, tone: "Warm tones")
        XCTAssertEqual(title, "Sunset · Beach · Warm tones", "Top-2 labels by confidence, best first")
    }

    func testComposeTitle_noConfidentLabels_isToneOnly() {
        let (title, labels) = StyleTitleGenerator.composeTitle(classifications: [], tone: "Cool blues")
        XCTAssertEqual(title, "Cool blues")
        XCTAssertTrue(labels.isEmpty)
    }

    func testComposeTitle_cleansUnderscoredIdentifiers() {
        let classifications = [StyleClassification(identifier: "outdoor_mountain", confidence: 0.8)]
        let (title, labels) = StyleTitleGenerator.composeTitle(classifications: classifications, tone: "Muted")
        XCTAssertEqual(title, "Outdoor Mountain · Muted")
        XCTAssertEqual(labels, ["Outdoor Mountain"])
    }

    func testGenerateTitle_combinesClassifierAndTone() {
        let classifier = MockStyleClassifier([
            StyleClassification(identifier: "sunset", confidence: 0.9),
            StyleClassification(identifier: "beach", confidence: 0.6),
        ])
        let redImage = TestImageFactory.createSolidColorImage(color: .red)

        let (title, labels) = StyleTitleGenerator.generateTitle(for: redImage, classifier: classifier)

        XCTAssertEqual(title, "Sunset · Beach · Warm tones")
        XCTAssertEqual(labels, ["Sunset", "Beach"])
        XCTAssertEqual(classifier.classifyCallCount, 1)
    }

    // MARK: - Naming engine (precedence + persistence)

    func testNameStyles_titlesUntitledStylesOnly() {
        ImageManager.saveImagesToDisk([
            "style-a": TestImageFactory.createSolidColorImage(color: .red),
            "style-b": TestImageFactory.createSolidColorImage(color: .blue),
        ], folderName: testFolderName)
        ImageManager.setStyleTitle("Already Named", source: .user, for: "style-b", folderName: testFolderName)

        let classifier = MockStyleClassifier([StyleClassification(identifier: "sunset", confidence: 0.9)])
        StyleTitleGenerator.nameStyles(folderName: testFolderName, classifier: classifier)

        let metadata = ImageManager.styleMetadata(folderName: testFolderName)
        XCTAssertEqual(metadata["style-a"]?.title, "Sunset · Warm tones")
        XCTAssertEqual(metadata["style-a"]?.titleSource, .generated)
        XCTAssertEqual(metadata["style-a"]?.labels, ["Sunset"])
        XCTAssertEqual(metadata["style-b"]?.title, "Already Named", "User titles must never be regenerated")
        XCTAssertEqual(metadata["style-b"]?.titleSource, .user)
        XCTAssertEqual(classifier.classifyCallCount, 1, "Only the untitled style should be classified")
    }

    func testNameStyles_regenerateRefreshesGeneratedButNotUserTitles() {
        ImageManager.saveImagesToDisk([
            "style-a": TestImageFactory.createSolidColorImage(color: .red),
            "style-b": TestImageFactory.createSolidColorImage(color: .blue),
        ], folderName: testFolderName)
        ImageManager.setStyleTitle("Old Generated", source: .generated, for: "style-a", folderName: testFolderName)
        ImageManager.setStyleTitle("Hand Picked", source: .user, for: "style-b", folderName: testFolderName)

        let classifier = MockStyleClassifier([StyleClassification(identifier: "forest", confidence: 0.8)])
        StyleTitleGenerator.nameStyles(folderName: testFolderName, classifier: classifier, regenerate: true)

        let metadata = ImageManager.styleMetadata(folderName: testFolderName)
        XCTAssertEqual(metadata["style-a"]?.title, "Forest · Warm tones", "regenerate should refresh generated titles")
        XCTAssertEqual(metadata["style-b"]?.title, "Hand Picked", "regenerate must not touch user titles")
    }

    func testRenameOverride_userTitleBeatsLaterGeneratedTitle() {
        ImageManager.saveImagesToDisk(["style-a": TestImageFactory.createSolidColorImage(color: .red)], folderName: testFolderName)
        ImageManager.setStyleTitle("Golden Hour", source: .user, for: "style-a", folderName: testFolderName)

        let changed = ImageManager.setStyleTitle("Sunset · Warm tones", source: .generated, labels: ["Sunset"], for: "style-a", folderName: testFolderName)

        XCTAssertFalse(changed, "Generated title must not overwrite a user title")
        let metadata = ImageManager.styleMetadata(folderName: testFolderName)
        XCTAssertEqual(metadata["style-a"]?.title, "Golden Hour")
        XCTAssertEqual(metadata["style-a"]?.titleSource, .user)
        XCTAssertEqual(metadata["style-a"]?.labels, ["Sunset"], "Keywords still refresh for Spotlight")
    }

    func testRename_emptyUserTitle_clearsOverrideSoRegenerationApplies() {
        ImageManager.saveImagesToDisk(["style-a": TestImageFactory.createSolidColorImage(color: .red)], folderName: testFolderName)
        ImageManager.setStyleTitle("Golden Hour", source: .user, for: "style-a", folderName: testFolderName)

        ImageManager.setStyleTitle("", source: .user, for: "style-a", folderName: testFolderName)
        XCTAssertNil(ImageManager.styleMetadata(folderName: testFolderName)["style-a"]?.title)

        let classifier = MockStyleClassifier([StyleClassification(identifier: "sunset", confidence: 0.9)])
        StyleTitleGenerator.nameStyles(folderName: testFolderName, classifier: classifier)

        XCTAssertEqual(ImageManager.styleMetadata(folderName: testFolderName)["style-a"]?.title, "Sunset · Warm tones")
    }

    func testNameStyles_isIdempotent() {
        ImageManager.saveImagesToDisk(["style-a": TestImageFactory.createSolidColorImage(color: .red)], folderName: testFolderName)

        let classifier = MockStyleClassifier([StyleClassification(identifier: "sunset", confidence: 0.9)])
        StyleTitleGenerator.nameStyles(folderName: testFolderName, classifier: classifier)
        StyleTitleGenerator.nameStyles(folderName: testFolderName, classifier: classifier)

        XCTAssertEqual(classifier.classifyCallCount, 1, "Second pass must not re-classify titled styles")
    }

    // MARK: - Legacy (pre-mapping) styles

    /// Writes a style the way pre-mapping builds did: `base64(id).jpg` on
    /// disk with NO `.id_mapping.json` record.
    @discardableResult
    private func saveLegacyStyle(id: String, data: Data) -> URL {
        let fileManager = FileManager.default
        let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documentDirectory.appendingPathComponent(testFolderName, isDirectory: true)
        try? fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let url = folderURL.appendingPathComponent("\(id.base64Encoded()!).jpg")
        try? data.write(to: url)
        return url
    }

    func testNameStyles_namesLegacyPreMappingStyles() {
        let jpeg = TestImageFactory.createSolidColorImage(color: .red).jpegData(compressionQuality: 0.9)!
        saveLegacyStyle(id: "legacy-style", data: jpeg)

        let classifier = MockStyleClassifier([StyleClassification(identifier: "sunset", confidence: 0.9)])
        XCTAssertTrue(StyleTitleGenerator.nameStyles(folderName: testFolderName, classifier: classifier))

        let metadata = ImageManager.styleMetadata(folderName: testFolderName)
        XCTAssertEqual(metadata["legacy-style"]?.title, "Sunset · Warm tones",
                       "Styles that predate the id-mapping file must still get names")
        XCTAssertEqual(metadata["legacy-style"]?.titleSource, .generated)
    }

    func testNameStyles_unreadableImage_reportsFailure() {
        saveLegacyStyle(id: "broken-style", data: Data("not a jpeg".utf8))

        let classifier = MockStyleClassifier([StyleClassification(identifier: "sunset", confidence: 0.9)])
        XCTAssertFalse(StyleTitleGenerator.nameStyles(folderName: testFolderName, classifier: classifier),
                       "A style that could not be titled must report failure so the migration retries")
        XCTAssertEqual(classifier.classifyCallCount, 0)
    }

    // MARK: - Regenerate (My Styles action)

    func testRegenerateTitle_replacesUserTitleOnExplicitRequest() {
        ImageManager.saveImagesToDisk(["style-a": TestImageFactory.createSolidColorImage(color: .red)], folderName: testFolderName)
        ImageManager.setStyleTitle("Hand Picked", source: .user, for: "style-a", folderName: testFolderName)

        let classifier = MockStyleClassifier([StyleClassification(identifier: "sunset", confidence: 0.9)])
        let title = StyleTitleGenerator.regenerateTitle(for: "style-a", folderName: testFolderName, classifier: classifier)

        XCTAssertEqual(title, "Sunset · Warm tones")
        let metadata = ImageManager.styleMetadata(folderName: testFolderName)
        XCTAssertEqual(metadata["style-a"]?.title, "Sunset · Warm tones",
                       "Regenerate is an explicit user request — it replaces a user title")
        XCTAssertEqual(metadata["style-a"]?.titleSource, .generated)
    }

    func testRegenerateTitle_worksForLegacyStyle() {
        let jpeg = TestImageFactory.createSolidColorImage(color: .blue).jpegData(compressionQuality: 0.9)!
        saveLegacyStyle(id: "legacy-style", data: jpeg)

        let classifier = MockStyleClassifier([StyleClassification(identifier: "ocean", confidence: 0.8)])
        let title = StyleTitleGenerator.regenerateTitle(for: "legacy-style", folderName: testFolderName, classifier: classifier)

        XCTAssertEqual(title, "Ocean · Cool blues")
        XCTAssertEqual(ImageManager.styleMetadata(folderName: testFolderName)["legacy-style"]?.title, "Ocean · Cool blues")
    }

    func testRegenerateTitle_missingStyle_returnsNil() {
        XCTAssertNil(StyleTitleGenerator.regenerateTitle(for: "ghost", folderName: testFolderName, classifier: MockStyleClassifier()))
    }

    // MARK: - One-shot launch migration

    func testMigration_namesExistingStylesOnceAndSetsFlag() {
        ImageManager.saveImagesToDisk([
            "style-a": TestImageFactory.createSolidColorImage(color: .red),
            "style-b": TestImageFactory.createSolidColorImage(color: .blue),
        ], folderName: testFolderName)

        let classifier = MockStyleClassifier([StyleClassification(identifier: "sunset", confidence: 0.9)])
        let ran = StyleTitleMigrator.runIfNeeded(folderName: testFolderName, classifier: classifier, defaults: testDefaults)

        XCTAssertTrue(ran)
        XCTAssertTrue(testDefaults.bool(forKey: StyleTitleMigrator.migrationFlagKey))
        let metadata = ImageManager.styleMetadata(folderName: testFolderName)
        XCTAssertEqual(metadata["style-a"]?.titleSource, .generated)
        XCTAssertEqual(metadata["style-b"]?.titleSource, .generated)
        XCTAssertEqual(classifier.classifyCallCount, 2)
    }

    func testMigration_isIdempotent_secondRunIsNoOp() {
        ImageManager.saveImagesToDisk(["style-a": TestImageFactory.createSolidColorImage(color: .red)], folderName: testFolderName)

        let classifier = MockStyleClassifier([StyleClassification(identifier: "sunset", confidence: 0.9)])
        XCTAssertTrue(StyleTitleMigrator.runIfNeeded(folderName: testFolderName, classifier: classifier, defaults: testDefaults))
        XCTAssertFalse(StyleTitleMigrator.runIfNeeded(folderName: testFolderName, classifier: classifier, defaults: testDefaults))

        XCTAssertEqual(classifier.classifyCallCount, 1, "Migration must be one-shot")
    }

    func testMigration_namesLegacyStylesWithNoMappingFile() {
        let jpeg = TestImageFactory.createSolidColorImage(color: .red).jpegData(compressionQuality: 0.9)!
        saveLegacyStyle(id: "legacy-style", data: jpeg)

        let classifier = MockStyleClassifier([StyleClassification(identifier: "sunset", confidence: 0.9)])
        XCTAssertTrue(StyleTitleMigrator.runIfNeeded(folderName: testFolderName, classifier: classifier, defaults: testDefaults))

        XCTAssertEqual(ImageManager.styleMetadata(folderName: testFolderName)["legacy-style"]?.title, "Sunset · Warm tones",
                       "The migration must see legacy on-disk styles, not just the mapping file")
        XCTAssertTrue(testDefaults.bool(forKey: StyleTitleMigrator.migrationFlagKey))
    }

    func testMigration_reRunsWhenFlagSetButStylesAreUntitled() {
        // Simulate the shipped bug: flag was set even though styles never got
        // titles (they show the default "Style n" pattern).
        testDefaults.set(true, forKey: StyleTitleMigrator.migrationFlagKey)
        let jpeg = TestImageFactory.createSolidColorImage(color: .red).jpegData(compressionQuality: 0.9)!
        saveLegacyStyle(id: "legacy-style", data: jpeg)

        let classifier = MockStyleClassifier([StyleClassification(identifier: "sunset", confidence: 0.9)])
        XCTAssertTrue(StyleTitleMigrator.runIfNeeded(folderName: testFolderName, classifier: classifier, defaults: testDefaults),
                      "Untitled styles must force a re-run even with the flag set")
        XCTAssertEqual(ImageManager.styleMetadata(folderName: testFolderName)["legacy-style"]?.title, "Sunset · Warm tones")
    }

    func testMigration_doesNotSetFlagOnFailure_retriesNextLaunch() {
        saveLegacyStyle(id: "broken-style", data: Data("not a jpeg".utf8))

        let classifier = MockStyleClassifier([StyleClassification(identifier: "sunset", confidence: 0.9)])
        XCTAssertTrue(StyleTitleMigrator.runIfNeeded(folderName: testFolderName, classifier: classifier, defaults: testDefaults))
        XCTAssertFalse(testDefaults.bool(forKey: StyleTitleMigrator.migrationFlagKey),
                       "The done-flag must only persist after a fully successful pass")
        XCTAssertTrue(StyleTitleMigrator.runIfNeeded(folderName: testFolderName, classifier: classifier, defaults: testDefaults),
                      "A failed pass must be retried on the next launch")
    }

    func testMigration_preservesUserTitles() {
        ImageManager.saveImagesToDisk(["style-a": TestImageFactory.createSolidColorImage(color: .red)], folderName: testFolderName)
        ImageManager.setStyleTitle("My Look", source: .user, for: "style-a", folderName: testFolderName)

        let classifier = MockStyleClassifier([StyleClassification(identifier: "sunset", confidence: 0.9)])
        StyleTitleMigrator.runIfNeeded(folderName: testFolderName, classifier: classifier, defaults: testDefaults)

        XCTAssertEqual(ImageManager.styleMetadata(folderName: testFolderName)["style-a"]?.title, "My Look")
        XCTAssertEqual(classifier.classifyCallCount, 0)
    }
}
