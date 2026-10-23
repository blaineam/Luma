//
//  AppIntentsTests.swift
//  LumaTests
//
//  Hermetic tests for Luma's App Intents. The edit pipeline is mocked
//  (no Metal, no Photos, no disk) and settings use an isolated
//  UserDefaults suite.
//

import XCTest
import AppIntents
import Photos
@testable import Luma

// MARK: - Mock pipeline

final class MockEditPipeline: StyleEditPipelineProtocol {
    var styles: [String: UIImage] = [:]
    var metadata: [String: StyleMetadata] = [:]
    var developResult: UIImage?
    /// Ranking order returned by rankedMatches (defaults to sorted ids).
    /// Scores are deterministic: 90, 80, 70, … in rank order.
    var rankedOrder: [String]?

    private(set) var loadStylesCallCount = 0
    private(set) var rankedMatchesCallCount = 0
    private(set) var developCallCount = 0
    private(set) var lastIntensity: Float?
    private(set) var lastStyleImage: UIImage?
    private(set) var lastEditImage: UIImage?

    func loadStyles(maxWidth: CGFloat?) -> [String: UIImage] {
        loadStylesCallCount += 1
        return styles
    }

    func styleMetadata() -> [String: StyleMetadata] {
        metadata
    }

    func rankedMatches(for edit: UIImage) throws -> [StyleMatch] {
        rankedMatchesCallCount += 1
        guard !styles.isEmpty else { throw EditPipelineError.noStyles }
        let order = rankedOrder ?? styles.keys.sorted()
        return order.enumerated().compactMap { index, id in
            guard let image = styles[id] else { return nil }
            return StyleMatch(id: id, image: image, score: Float(90 - index * 10))
        }
    }

    private(set) var renderCallCount = 0
    private(set) var lastRenderedRecipe: LumaRecipe?

    func render(recipe: LumaRecipe, on edit: UIImage) throws -> UIImage {
        renderCallCount += 1
        lastRenderedRecipe = recipe
        lastEditImage = edit
        guard let result = developResult else { throw EditPipelineError.developFailed }
        return result
    }

    func develop(edit: UIImage, style: UIImage, intensity: Float) throws -> UIImage {
        developCallCount += 1
        lastIntensity = intensity
        lastStyleImage = style
        lastEditImage = edit
        guard let result = developResult else { throw EditPipelineError.developFailed }
        return result
    }
}

// MARK: - Mock latest-photo provider (Siri no-photo invocations)

final class MockLatestPhotoProvider: LatestPhotoProviding {
    var result: Result<LatestPhoto, LatestPhotoError> = .failure(.noAccess)
    private(set) var fetchCallCount = 0

    func fetchLatestPhoto() async throws -> LatestPhoto {
        fetchCallCount += 1
        return try result.get()
    }
}

// MARK: - Mock confirmer (records the Siri confirmation instead of presenting)

final class MockIntentConfirmer: IntentConfirming {
    /// Simulates the user declining the confirmation.
    var declines = false
    private(set) var confirmCallCount = 0
    private(set) var lastMessage: String?
    private(set) var lastThumbnailData: Data?

    struct Declined: Error {}

    func confirmLatestPhoto<Intent: AppIntent>(for intent: Intent, message: String, thumbnailData: Data?) async throws {
        confirmCallCount += 1
        lastMessage = message
        lastThumbnailData = thumbnailData
        if declines { throw Declined() }
    }
}

// MARK: - Mock edited-photo saver (the Photos-library save behind the intent)

final class MockEditedPhotoSaver: EditedPhotoSaving {
    /// When set, save throws this instead of succeeding.
    var error: Error?
    private(set) var saveCallCount = 0
    private(set) var lastJPEGData: Data?
    private(set) var lastFilename: String?

    func save(jpegData: Data, filename: String) async throws -> String? {
        saveCallCount += 1
        lastJPEGData = jpegData
        lastFilename = filename
        if let error { throw error }
        return "mock-asset-id"
    }
}

// MARK: - Tests

final class AppIntentsTests: XCTestCase {

    private var mock: MockEditPipeline!
    private var mockPhotoProvider: MockLatestPhotoProvider!
    private var mockConfirmer: MockIntentConfirmer!
    private var mockSaver: MockEditedPhotoSaver!
    private var testDefaults: UserDefaults!
    private let suiteName = "LumaAppIntentsTests"

    override func setUp() {
        super.setUp()
        mock = MockEditPipeline()
        EditPipelineProvider.make = { [unowned self] in self.mock }
        mockPhotoProvider = MockLatestPhotoProvider()
        LatestPhotoProviderFactory.make = { [unowned self] in self.mockPhotoProvider }
        mockConfirmer = MockIntentConfirmer()
        IntentConfirmerFactory.make = { [unowned self] in self.mockConfirmer }
        mockSaver = MockEditedPhotoSaver()
        EditedPhotoSaverFactory.make = { [unowned self] in self.mockSaver }
        testDefaults = UserDefaults(suiteName: suiteName)
        testDefaults.removePersistentDomain(forName: suiteName)
        LumaSettings.defaults = testDefaults
    }

    override func tearDown() {
        EditPipelineProvider.make = { LumaEditPipeline() }
        LatestPhotoProviderFactory.make = { PhotoKitLatestPhotoProvider() }
        IntentConfirmerFactory.make = { SiriIntentConfirmer() }
        EditedPhotoSaverFactory.make = { PhotoKitEditedPhotoSaver() }
        LumaSettings.defaults = .standard
        testDefaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func makePhotoFile(color: UIColor = .red) -> IntentFile {
        let image = TestImageFactory.createSolidColorImage(color: color, size: CGSize(width: 32, height: 32))
        return IntentFile(data: image.jpegData(compressionQuality: 0.9)!, filename: "input.jpg", type: .jpeg)
    }

    private func makeLatestPhoto(color: UIColor = .orange, filename: String = "IMG_0042.jpg", thumbnail: Bool = true) -> LatestPhoto {
        let image = TestImageFactory.createSolidColorImage(color: color, size: CGSize(width: 32, height: 32))
        let data = image.jpegData(compressionQuality: 0.9)!
        return LatestPhoto(
            data: data,
            filename: filename,
            thumbnailData: thumbnail ? data : nil
        )
    }

    // MARK: ApplyStyleIntent

    func testApplyStyle_withExplicitStyle_developsAndReturnsFile() async throws {
        let styleImage = TestImageFactory.createSolidColorImage(color: .blue)
        mock.styles = ["style-a": styleImage]
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)

        let intent = ApplyStyleIntent()
        intent.photo = makePhotoFile()
        intent.style = StyleEntity(id: "style-a", name: "Style 1", thumbnailData: nil)
        intent.intensity = 80

        let result = try await intent.perform()

        XCTAssertEqual(mock.developCallCount, 1)
        XCTAssertEqual(mock.rankedMatchesCallCount, 0, "Explicit style must not auto-match")
        XCTAssertEqual(mock.lastIntensity, 80)
        let file = try XCTUnwrap(result.value, "Should return an image file")
        XCTAssertGreaterThan(file.data.count, 0, "Should return a non-empty image file")
        XCTAssertTrue(file.filename.hasSuffix(".jpg"))
    }

    func testApplyStyle_withoutStyle_autoMatches() async throws {
        mock.styles = ["style-a": TestImageFactory.createSolidColorImage(color: .blue)]
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)

        let intent = ApplyStyleIntent()
        intent.photo = makePhotoFile()
        intent.style = nil
        intent.intensity = 25
        intent.matchRank = 1

        _ = try await intent.perform()

        XCTAssertEqual(mock.rankedMatchesCallCount, 1, "Empty style should auto-match via the ranking")
        XCTAssertEqual(mock.developCallCount, 1)
        XCTAssertEqual(mock.lastIntensity, 25)
    }

    // MARK: ApplyStyleIntent — saved + shown result (QA: Siri silent no-op)

    func testApplyStyle_savesDevelopedPhotoToLibrary() async throws {
        // Regression for the build-11 silent no-op: a bare Siri invocation
        // discards a value-only result, so the intent MUST persist the
        // developed photo itself.
        mock.styles = ["style-a": TestImageFactory.createSolidColorImage(color: .blue)]
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)

        let intent = ApplyStyleIntent()
        let input = makePhotoFile(color: .red)
        intent.photo = input
        intent.style = StyleEntity(id: "style-a", name: "Style 1", thumbnailData: nil)

        let result = try await intent.perform()

        XCTAssertEqual(mockSaver.saveCallCount, 1, "The developed photo must be saved to the photo library")
        XCTAssertEqual(mockSaver.lastFilename, "input (Luma).jpg")
        let savedData = try XCTUnwrap(mockSaver.lastJPEGData)
        let savedImage = try XCTUnwrap(UIImage(data: savedData), "Saved bytes must decode to an image")
        XCTAssertGreaterThan(savedImage.size.width, 0)
        XCTAssertNotEqual(savedData, input.data, "Saved image must be the developed output, not the input")
        XCTAssertEqual(try XCTUnwrap(result.value).data, savedData, "Returned file and saved photo must match")
    }

    func testApplyStyle_latestPhotoPath_alsoSaves() async throws {
        mock.styles = ["style-a": TestImageFactory.createSolidColorImage(color: .blue)]
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)
        mockPhotoProvider.result = .success(makeLatestPhoto())

        let intent = ApplyStyleIntent()
        intent.photo = nil
        intent.style = nil

        _ = try await intent.perform()

        XCTAssertEqual(mockSaver.saveCallCount, 1, "The Siri latest-photo path must save its result too")
        XCTAssertEqual(mockSaver.lastFilename, "IMG_0042 (Luma).jpg")
    }

    func testApplyStyle_saveAccessDenied_throwsInsteadOfSilentSuccess() async {
        mock.styles = ["style-a": TestImageFactory.createSolidColorImage(color: .blue)]
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)
        mockSaver.error = EditPipelineError.saveAccessDenied

        let intent = ApplyStyleIntent()
        intent.photo = makePhotoFile()
        intent.style = StyleEntity(id: "style-a", name: "Style 1", thumbnailData: nil)

        do {
            _ = try await intent.perform()
            XCTFail("A failed save must throw — a silent success is the bug this guards against")
        } catch let error as EditPipelineError {
            guard case .saveAccessDenied = error else { return XCTFail("Wrong error: \(error)") }
            XCTAssertTrue(
                String(localized: error.localizedStringResource).contains("Settings"),
                "Denied-save error must tell the user where to fix permissions"
            )
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }

    func testApplyStyle_saveFailure_propagatesWithReason() async {
        mock.styles = ["style-a": TestImageFactory.createSolidColorImage(color: .blue)]
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)
        mockSaver.error = EditPipelineError.saveFailed("disk full")

        let intent = ApplyStyleIntent()
        intent.photo = makePhotoFile()
        intent.style = StyleEntity(id: "style-a", name: "Style 1", thumbnailData: nil)

        do {
            _ = try await intent.perform()
            XCTFail("Expected saveFailed")
        } catch let error as EditPipelineError {
            guard case .saveFailed(let reason) = error else { return XCTFail("Wrong error: \(error)") }
            XCTAssertEqual(reason, "disk full")
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }

    func testEnsureAddOnlyAuthorization_grantedStatuses_passWithoutPrompting() async throws {
        for status in [PHAuthorizationStatus.authorized, .limited] {
            var requested = false
            try await PhotoKitEditedPhotoSaver.ensureAddOnlyAuthorization(status: status) {
                requested = true
                return .denied
            }
            XCTAssertFalse(requested, "\(status.rawValue) must not re-prompt")
        }
    }

    func testEnsureAddOnlyAuthorization_deniedAndRestricted_throwSaveAccessDenied() async {
        for status in [PHAuthorizationStatus.denied, .restricted] {
            do {
                try await PhotoKitEditedPhotoSaver.ensureAddOnlyAuthorization(status: status) { .authorized }
                XCTFail("\(status.rawValue) must surface saveAccessDenied")
            } catch let error as EditPipelineError {
                guard case .saveAccessDenied = error else { return XCTFail("Wrong error: \(error)") }
            } catch {
                XCTFail("Wrong error type: \(error)")
            }
        }
    }

    func testEnsureAddOnlyAuthorization_notDetermined_requestsAndHonorsAnswer() async throws {
        var requestCount = 0
        try await PhotoKitEditedPhotoSaver.ensureAddOnlyAuthorization(status: .notDetermined) {
            requestCount += 1
            return .authorized
        }
        XCTAssertEqual(requestCount, 1, "notDetermined must request authorization")

        do {
            try await PhotoKitEditedPhotoSaver.ensureAddOnlyAuthorization(status: .notDetermined) { .denied }
            XCTFail("A denied request must surface saveAccessDenied")
        } catch let error as EditPipelineError {
            guard case .saveAccessDenied = error else { return XCTFail("Wrong error: \(error)") }
        }
    }

    func testSavedDialogMessage_namesStyleOrAutoMatch() {
        XCTAssertEqual(
            ApplyStyleIntent.savedDialogMessage(styleName: "Sunset Look"),
            "Developed with Sunset Look and saved to your Photos."
        )
        XCTAssertEqual(
            ApplyStyleIntent.savedDialogMessage(styleName: nil),
            "Developed with the best-matching style and saved to your Photos."
        )
    }

    func testSnippetThumbnailData_boundedAndDecodable() throws {
        let large = TestImageFactory.createSolidColorImage(color: .purple, size: CGSize(width: 2048, height: 1024))
        let data = try XCTUnwrap(ApplyStyleIntent.snippetThumbnailData(from: large))
        let thumb = try XCTUnwrap(UIImage(data: data))
        XCTAssertLessThanOrEqual(thumb.size.width * thumb.scale, 513, "Snippet thumbnail must be downsampled to the 512 px cap")
    }

    // MARK: ApplyStyleIntent — Match Rank

    func testApplyStyle_matchRank2_usesSecondBestMatch() async throws {
        let best = TestImageFactory.createSolidColorImage(color: .red)
        let second = TestImageFactory.createSolidColorImage(color: .blue)
        mock.styles = ["best-id": best, "second-id": second]
        mock.rankedOrder = ["best-id", "second-id"]
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)

        let intent = ApplyStyleIntent()
        intent.photo = makePhotoFile()
        intent.style = nil
        intent.matchRank = 2

        _ = try await intent.perform()

        XCTAssertEqual(mock.rankedMatchesCallCount, 1)
        XCTAssertEqual(mock.lastStyleImage, second, "Rank 2 must develop with the second-best style")
    }

    func testApplyStyle_matchRankIgnoredWhenStyleExplicit() async throws {
        mock.styles = ["style-a": TestImageFactory.createSolidColorImage(color: .blue)]
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)

        let intent = ApplyStyleIntent()
        intent.photo = makePhotoFile()
        intent.style = StyleEntity(id: "style-a", name: "Style 1", thumbnailData: nil)
        intent.matchRank = 7 // would be out of range, but must be ignored

        _ = try await intent.perform()

        XCTAssertEqual(mock.rankedMatchesCallCount, 0, "Explicit style must not rank")
        XCTAssertEqual(mock.developCallCount, 1)
    }

    func testApplyStyle_matchRankBeyondStyleCount_throwsClearError() async {
        mock.styles = [
            "style-a": TestImageFactory.createSolidColorImage(color: .blue),
            "style-b": TestImageFactory.createSolidColorImage(color: .green),
        ]

        let intent = ApplyStyleIntent()
        intent.photo = makePhotoFile()
        intent.style = nil
        intent.matchRank = 3

        do {
            _ = try await intent.perform()
            XCTFail("Expected matchRankOutOfRange")
        } catch let error as EditPipelineError {
            guard case .matchRankOutOfRange(let rank, let count) = error else {
                return XCTFail("Wrong error: \(error)")
            }
            XCTAssertEqual(rank, 3)
            XCTAssertEqual(count, 2)
            XCTAssertTrue(String(localized: error.localizedStringResource).contains("between 1 and 2"))
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }

    func testApplyStyle_matchRankZero_throws() async {
        mock.styles = ["style-a": TestImageFactory.createSolidColorImage(color: .blue)]

        let intent = ApplyStyleIntent()
        intent.photo = makePhotoFile()
        intent.style = nil
        intent.matchRank = 0

        do {
            _ = try await intent.perform()
            XCTFail("Expected matchRankOutOfRange")
        } catch let error as EditPipelineError {
            guard case .matchRankOutOfRange = error else { return XCTFail("Wrong error: \(error)") }
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }

    // MARK: ApplyStyleIntent — Siri no-photo invocation (latest photo + fallback ladder)

    func testApplyStyle_noPhoto_developsLatestPhotoAfterConfirmation() async throws {
        mock.styles = ["style-a": TestImageFactory.createSolidColorImage(color: .blue)]
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)
        let latest = makeLatestPhoto()
        mockPhotoProvider.result = .success(latest)

        let intent = ApplyStyleIntent()
        intent.photo = nil
        intent.style = StyleEntity(id: "style-a", name: "Sunset Look", thumbnailData: nil)

        let result = try await intent.perform()

        XCTAssertEqual(mockPhotoProvider.fetchCallCount, 1)
        XCTAssertEqual(mockConfirmer.confirmCallCount, 1, "Latest-photo path must confirm before developing")
        XCTAssertEqual(mockConfirmer.lastMessage, "Edit your latest photo with Sunset Look?")
        XCTAssertEqual(mockConfirmer.lastThumbnailData, latest.thumbnailData, "Thumbnail should flow into the confirmation snippet")
        XCTAssertEqual(mock.developCallCount, 1)
        let file = try XCTUnwrap(result.value)
        XCTAssertEqual(file.filename, "IMG_0042 (Luma).jpg", "Output name should derive from the latest photo's filename")
    }

    func testApplyStyle_noPhotoNoStyle_confirmationNamesBestMatch_andAutoMatches() async throws {
        mock.styles = ["style-a": TestImageFactory.createSolidColorImage(color: .blue)]
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)
        mockPhotoProvider.result = .success(makeLatestPhoto())

        let intent = ApplyStyleIntent()
        intent.photo = nil
        intent.style = nil
        intent.matchRank = 1

        _ = try await intent.perform()

        XCTAssertEqual(mockConfirmer.lastMessage, "Edit your latest photo with the best-matching style?")
        XCTAssertEqual(mock.rankedMatchesCallCount, 1, "No style + latest photo should still auto-match")
        XCTAssertEqual(mock.developCallCount, 1)
    }

    func testApplyStyle_noPhoto_confirmationDeclined_doesNotDevelop() async {
        mock.styles = ["style-a": TestImageFactory.createSolidColorImage(color: .blue)]
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)
        mockPhotoProvider.result = .success(makeLatestPhoto())
        mockConfirmer.declines = true

        let intent = ApplyStyleIntent()
        intent.photo = nil
        intent.style = nil

        do {
            _ = try await intent.perform()
            XCTFail("Declining the confirmation must cancel the intent")
        } catch {
            XCTAssertTrue(error is MockIntentConfirmer.Declined, "Decline error should propagate, got \(error)")
        }
        XCTAssertEqual(mock.developCallCount, 0, "Nothing may be developed after a decline")
    }

    func testApplyStyle_explicitPhoto_neverTouchesProviderOrConfirmation() async throws {
        mock.styles = ["style-a": TestImageFactory.createSolidColorImage(color: .blue)]
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)

        let intent = ApplyStyleIntent()
        intent.photo = makePhotoFile()
        intent.style = StyleEntity(id: "style-a", name: "Style 1", thumbnailData: nil)

        _ = try await intent.perform()

        XCTAssertEqual(mockPhotoProvider.fetchCallCount, 0, "Shortcuts invocations with a photo must be unchanged")
        XCTAssertEqual(mockConfirmer.confirmCallCount, 0, "No confirmation when the photo is explicit")
        XCTAssertEqual(mock.developCallCount, 1)
    }

    func testApplyStyle_noPhoto_noAccess_fallsBackToOpenAppWithoutDeveloping() async {
        mock.styles = ["style-a": TestImageFactory.createSolidColorImage(color: .blue)]
        mockPhotoProvider.result = .failure(.noAccess)

        let intent = ApplyStyleIntent()
        intent.photo = nil
        intent.style = nil

        do {
            _ = try await intent.perform()
            XCTFail("No Photos access must trigger the continue-in-app fallback (thrown error)")
        } catch {
            // Expected: the foreground-continuation error. The continuation
            // closure only runs when the system actually opens the app.
        }
        XCTAssertEqual(mockConfirmer.confirmCallCount, 0, "No confirmation without a latest photo")
        XCTAssertEqual(mock.developCallCount, 0)
    }

    func testResolvePhotoSource_explicitPhotoWins_withoutTouchingProvider() async throws {
        let provided = makePhotoFile()

        let source = await ApplyStyleIntent.resolvePhotoSource(provided: provided, provider: mockPhotoProvider)

        guard case .provided(let file) = source else { return XCTFail("Expected .provided, got \(source)") }
        XCTAssertEqual(file.filename, provided.filename)
        XCTAssertEqual(mockPhotoProvider.fetchCallCount, 0, "Provider must not be consulted when a photo is supplied")
    }

    func testResolvePhotoSource_noPhoto_usesLatestFromProvider() async throws {
        mockPhotoProvider.result = .success(makeLatestPhoto(filename: "IMG_0099.HEIC"))

        let source = await ApplyStyleIntent.resolvePhotoSource(provided: nil, provider: mockPhotoProvider)

        guard case .latest(let latest) = source else { return XCTFail("Expected .latest, got \(source)") }
        XCTAssertEqual(latest.filename, "IMG_0099.HEIC")
        XCTAssertGreaterThan(latest.data.count, 0)
    }

    func testResolvePhotoSource_fallbackLadder_everyProviderFailureOpensApp() async {
        for failure in [LatestPhotoError.noAccess, .noPhotos, .loadFailed] {
            mockPhotoProvider.result = .failure(failure)

            let source = await ApplyStyleIntent.resolvePhotoSource(provided: nil, provider: mockPhotoProvider)

            guard case .openApp = source else {
                return XCTFail("\(failure) must fall back to opening the app, got \(source)")
            }
        }
        XCTAssertEqual(mockPhotoProvider.fetchCallCount, 3)
    }

    func testLatestPhotoConfirmationMessage_describesStyleChoice() {
        XCTAssertEqual(
            ApplyStyleIntent.latestPhotoConfirmationMessage(styleName: "Forest · Cool blues"),
            "Edit your latest photo with Forest · Cool blues?"
        )
        XCTAssertEqual(
            ApplyStyleIntent.latestPhotoConfirmationMessage(styleName: nil),
            "Edit your latest photo with the best-matching style?"
        )
    }

    func testEditPickerRouter_carriesAndConsumesPendingStyle() {
        let router = EditPickerRouter()

        router.requestEditPicker(styleID: "style-a")
        XCTAssertTrue(router.editPickerRequested)
        XCTAssertEqual(router.pendingStyleID, "style-a")

        XCTAssertEqual(router.consumePendingStyle(), "style-a")
        XCTAssertNil(router.pendingStyleID, "Pending style must be one-shot")
        XCTAssertNil(router.consumePendingStyle())

        router.requestEditPicker(styleID: nil)
        XCTAssertTrue(router.editPickerRequested)
        XCTAssertNil(router.consumePendingStyle(), "Auto-match request carries no style")
    }

    // MARK: Intent image normalization (Siri full-res / HEIC / odd-orientation crash)

    /// A landscape gradient whose width != height so orientation swaps are
    /// observable. Rendered at scale 1 so pixel dimensions are deterministic
    /// (the shared factory renders at screen scale).
    private func makeLandscapeImage(width: CGFloat = 80, height: CGFloat = 50) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: width, height: height)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        }
    }

    func testNormalizer_orientedJPEG_decodesUprightWithBakedOrientation() throws {
        // EXIF orientation 6 (.right) — the camera's portrait tag that the
        // Metal texture path can't honor without an explicit fix-up.
        let data = try XCTUnwrap(TestImageFactory.encodedData(
            image: makeLandscapeImage(), type: .jpeg, exifOrientation: .right
        ))
        // Sanity: a plain UIImage decode sees the rotated orientation.
        XCTAssertEqual(UIImage(data: data)?.imageOrientation, .right)

        let normalized = try XCTUnwrap(IntentImageNormalizer.normalizedImage(from: data))

        XCTAssertEqual(normalized.imageOrientation, .up, "Orientation must be baked into the pixels")
        XCTAssertEqual(normalized.size.width, 50, accuracy: 1, "Width/height must swap for a 90° EXIF rotation")
        XCTAssertEqual(normalized.size.height, 80, accuracy: 1)
    }

    func testNormalizer_heic_decodesUpright() throws {
        guard let data = TestImageFactory.encodedData(
            image: makeLandscapeImage(), type: .heic, exifOrientation: .right
        ) else {
            throw XCTSkip("HEIC encoding unavailable in this environment")
        }

        let normalized = try XCTUnwrap(
            IntentImageNormalizer.normalizedImage(from: data),
            "HEIC input must decode through the normalizer"
        )

        XCTAssertEqual(normalized.imageOrientation, .up)
        XCTAssertEqual(normalized.size.width, 50, accuracy: 1)
        XCTAssertEqual(normalized.size.height, 80, accuracy: 1)
    }

    func testNormalizer_oversizedPhoto_downsamplesToCapPreservingAspect() throws {
        // 3200×1600 stands in for a full-res library photo (the real crash
        // input was 24–48 MP); the long edge must come down to the cap.
        let data = try XCTUnwrap(TestImageFactory.encodedData(
            image: makeLandscapeImage(width: 3200, height: 1600), type: .jpeg
        ))

        let normalized = try XCTUnwrap(IntentImageNormalizer.normalizedImage(from: data))

        let maxEdge = max(normalized.size.width, normalized.size.height) * normalized.scale
        XCTAssertLessThanOrEqual(maxEdge, IntentImageNormalizer.maxPixelSize)
        XCTAssertEqual(
            normalized.size.width / normalized.size.height, 2.0, accuracy: 0.01,
            "Downsampling must preserve the aspect ratio"
        )
    }

    func testNormalizer_smallPhoto_isNotUpscaled() throws {
        let data = try XCTUnwrap(TestImageFactory.encodedData(image: makeLandscapeImage(), type: .jpeg))

        let normalized = try XCTUnwrap(IntentImageNormalizer.normalizedImage(from: data))

        XCTAssertEqual(normalized.size.width, 80, accuracy: 1, "Photos under the cap keep their size")
        XCTAssertEqual(normalized.size.height, 50, accuracy: 1)
    }

    func testNormalizer_junkData_returnsNil() {
        XCTAssertNil(IntentImageNormalizer.normalizedImage(from: Data("not an image".utf8)))
    }

    func testApplyStyle_orientedLatestPhoto_developReceivesUprightBoundedImage() async throws {
        // End-to-end through the Siri latest-photo path: the image handed to
        // the pipeline must already be upright and capped — the develop step
        // is exactly where the unbounded full-res decode used to crash.
        mock.styles = ["style-a": TestImageFactory.createSolidColorImage(color: .blue)]
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)
        let data = try XCTUnwrap(TestImageFactory.encodedData(
            image: makeLandscapeImage(), type: .jpeg, exifOrientation: .right
        ))
        mockPhotoProvider.result = .success(
            LatestPhoto(data: data, filename: "IMG_0042.HEIC", thumbnailData: nil)
        )

        let intent = ApplyStyleIntent()
        intent.photo = nil
        intent.style = StyleEntity(id: "style-a", name: "Style 1", thumbnailData: nil)

        _ = try await intent.perform()

        let edit = try XCTUnwrap(mock.lastEditImage)
        XCTAssertEqual(edit.imageOrientation, .up, "Pipeline must receive an orientation-normalized image")
        XCTAssertEqual(edit.size.width, 50, accuracy: 1)
        XCTAssertEqual(edit.size.height, 80, accuracy: 1)
        XCTAssertLessThanOrEqual(
            max(edit.size.width, edit.size.height) * edit.scale,
            IntentImageNormalizer.maxPixelSize,
            "Pipeline input must be capped to the intent-safe size"
        )
    }

    // MARK: ListStyleMatchesIntent

    func testListStyleMatches_returnsRankedOrderWithScores() async throws {
        mock.styles = [
            "a-id": TestImageFactory.createSolidColorImage(color: .red),
            "b-id": TestImageFactory.createSolidColorImage(color: .green),
            "c-id": TestImageFactory.createSolidColorImage(color: .blue),
        ]
        mock.rankedOrder = ["c-id", "a-id", "b-id"]

        let intent = ListStyleMatchesIntent()
        intent.photo = makePhotoFile()
        intent.limit = nil

        let result = try await intent.perform()
        let matches = try XCTUnwrap(result.value)

        XCTAssertEqual(matches.map(\.id), ["c-id", "a-id", "b-id"], "Must be ordered best-first")
        XCTAssertEqual(matches.map(\.matchScore), [90, 80, 70])
        let subtitle = try XCTUnwrap(matches[0].displayRepresentation.subtitle)
        XCTAssertEqual(String(localized: subtitle), "90% match", "Score should surface in the display subtitle")
    }

    func testListStyleMatches_respectsLimit() async throws {
        mock.styles = [
            "a-id": TestImageFactory.createSolidColorImage(color: .red),
            "b-id": TestImageFactory.createSolidColorImage(color: .green),
            "c-id": TestImageFactory.createSolidColorImage(color: .blue),
        ]
        mock.rankedOrder = ["b-id", "c-id", "a-id"]

        let intent = ListStyleMatchesIntent()
        intent.photo = makePhotoFile()
        intent.limit = 2

        let result = try await intent.perform()
        let matches = try XCTUnwrap(result.value)

        XCTAssertEqual(matches.map(\.id), ["b-id", "c-id"])
    }

    func testListStyleMatches_usesDescriptiveTitles() async throws {
        mock.styles = ["a-id": TestImageFactory.createSolidColorImage(color: .red)]
        mock.metadata = ["a-id": StyleMetadata(title: "Sunset · Beach · Warm tones", titleSource: .generated, labels: ["Sunset", "Beach"])]

        let intent = ListStyleMatchesIntent()
        intent.photo = makePhotoFile()

        let result = try await intent.perform()
        let matches = try XCTUnwrap(result.value)

        XCTAssertEqual(matches.first?.name, "Sunset · Beach · Warm tones")
    }

    func testListStyleMatches_invalidImage_throws() async {
        mock.styles = ["a-id": TestImageFactory.createSolidColorImage(color: .red)]

        let intent = ListStyleMatchesIntent()
        intent.photo = IntentFile(data: Data("junk".utf8), filename: "junk.jpg", type: .jpeg)

        do {
            _ = try await intent.perform()
            XCTFail("Expected invalidImage")
        } catch let error as EditPipelineError {
            guard case .invalidImage = error else { return XCTFail("Wrong error: \(error)") }
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }

    func testListStyleMatches_noStyles_throwsNoStyles() async {
        mock.styles = [:]

        let intent = ListStyleMatchesIntent()
        intent.photo = makePhotoFile()

        do {
            _ = try await intent.perform()
            XCTFail("Expected noStyles")
        } catch let error as EditPipelineError {
            guard case .noStyles = error else { return XCTFail("Wrong error: \(error)") }
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }

    func testApplyStyle_withoutIntensity_usesDefaultSetting() async throws {
        LumaSettings.defaultIntensity = 70
        mock.styles = ["style-a": TestImageFactory.createSolidColorImage(color: .blue)]
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)

        let intent = ApplyStyleIntent()
        intent.photo = makePhotoFile()
        intent.style = StyleEntity(id: "style-a", name: "Style 1", thumbnailData: nil)
        intent.intensity = nil

        _ = try await intent.perform()

        XCTAssertEqual(mock.lastIntensity, 70)
    }

    func testApplyStyle_unknownStyle_throwsStyleNotFound() async {
        mock.styles = ["style-a": TestImageFactory.createSolidColorImage(color: .blue)]

        let intent = ApplyStyleIntent()
        intent.photo = makePhotoFile()
        intent.style = StyleEntity(id: "missing", name: "Style 9", thumbnailData: nil)

        do {
            _ = try await intent.perform()
            XCTFail("Expected styleNotFound")
        } catch let error as EditPipelineError {
            guard case .styleNotFound = error else { return XCTFail("Wrong error: \(error)") }
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }

    func testApplyStyle_noStylesSaved_throwsNoStyles() async {
        mock.styles = [:]

        let intent = ApplyStyleIntent()
        intent.photo = makePhotoFile()
        intent.style = nil

        do {
            _ = try await intent.perform()
            XCTFail("Expected noStyles")
        } catch let error as EditPipelineError {
            guard case .noStyles = error else { return XCTFail("Wrong error: \(error)") }
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }

    func testApplyStyle_invalidImageData_throwsInvalidImage() async {
        mock.styles = ["style-a": TestImageFactory.createSolidColorImage(color: .blue)]

        let intent = ApplyStyleIntent()
        intent.photo = IntentFile(data: Data("not an image".utf8), filename: "junk.jpg", type: .jpeg)
        intent.style = StyleEntity(id: "style-a", name: "Style 1", thumbnailData: nil)

        do {
            _ = try await intent.perform()
            XCTFail("Expected invalidImage")
        } catch let error as EditPipelineError {
            guard case .invalidImage = error else { return XCTFail("Wrong error: \(error)") }
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }

    // MARK: ListStylesIntent / StyleEntity

    func testListStyles_returnsAllStylesSortedWithStableNames() async throws {
        mock.styles = [
            "b-id": TestImageFactory.createSolidColorImage(color: .green),
            "a-id": TestImageFactory.createSolidColorImage(color: .red),
        ]

        let result = try await ListStylesIntent().perform()

        let styles = try XCTUnwrap(result.value, "Should return styles")
        XCTAssertEqual(styles.map(\.id), ["a-id", "b-id"])
        XCTAssertEqual(styles.map(\.name), ["Style 1", "Style 2"])
        XCTAssertTrue(styles.allSatisfy { ($0.thumbnailData?.count ?? 0) > 0 })
    }

    func testStyleEntityQuery_entitiesForIdentifiers_filters() async throws {
        mock.styles = [
            "a-id": TestImageFactory.createSolidColorImage(color: .red),
            "b-id": TestImageFactory.createSolidColorImage(color: .green),
        ]

        let entities = try await StyleEntityQuery().entities(for: ["b-id"])

        XCTAssertEqual(entities.map(\.id), ["b-id"])
    }

    func testStyleEntity_usesGeneratedTitleAndFallsBackToStyleN() {
        mock.styles = [
            "a-id": TestImageFactory.createSolidColorImage(color: .red),
            "b-id": TestImageFactory.createSolidColorImage(color: .green),
        ]
        mock.metadata = ["a-id": StyleMetadata(title: "Sunset · Beach · Warm tones", titleSource: .generated, labels: ["Sunset", "Beach"])]

        let styles = StyleEntity.allStyles()

        XCTAssertEqual(styles.map(\.name), ["Sunset · Beach · Warm tones", "Style 2"])
        XCTAssertEqual(styles[0].keywords, ["Sunset", "Beach"], "Labels should become Spotlight keywords")
        XCTAssertTrue(styles[0].attributeSet.keywords?.contains("Sunset") ?? false)
    }

    func testStyleEntity_userTitleBeatsGenerated() {
        mock.styles = ["a-id": TestImageFactory.createSolidColorImage(color: .red)]
        mock.metadata = ["a-id": StyleMetadata(title: "My Favorite Look", titleSource: .user, labels: ["Sunset"])]

        let styles = StyleEntity.allStyles()

        XCTAssertEqual(styles.first?.name, "My Favorite Look")
    }

    func testStyleEntityQuery_matchingString_partialCaseInsensitiveOnGeneratedName() async throws {
        mock.styles = [
            "a-id": TestImageFactory.createSolidColorImage(color: .red),
            "b-id": TestImageFactory.createSolidColorImage(color: .blue),
        ]
        mock.metadata = [
            "a-id": StyleMetadata(title: "Sunset · Beach · Warm tones", titleSource: .generated, labels: ["Sunset", "Beach"]),
            "b-id": StyleMetadata(title: "Forest · Cool blues", titleSource: .generated, labels: ["Forest"]),
        ]

        let sunset = try await StyleEntityQuery().entities(matching: "sunset")
        XCTAssertEqual(sunset.map(\.id), ["a-id"], "'sunset' should find the generated title, case-insensitively")

        let partial = try await StyleEntityQuery().entities(matching: "COOL BLUE")
        XCTAssertEqual(partial.map(\.id), ["b-id"], "Partial, case-insensitive matches should work")

        let none = try await StyleEntityQuery().entities(matching: "zebra")
        XCTAssertTrue(none.isEmpty)
    }

    func testStyleEntityQuery_matchingString_alsoSearchesKeywords() async throws {
        mock.styles = ["a-id": TestImageFactory.createSolidColorImage(color: .red)]
        mock.metadata = ["a-id": StyleMetadata(title: "My Favorite Look", titleSource: .user, labels: ["Sunset", "Beach"])]

        let entities = try await StyleEntityQuery().entities(matching: "beach")

        XCTAssertEqual(entities.map(\.id), ["a-id"], "Classification labels should stay searchable after a user rename")
    }

    // MARK: Settings intents

    func testGetSetting_defaultIntensity_defaultsTo70() async throws {
        let result = try await {
            let intent = GetLumaSettingIntent()
            intent.setting = .defaultIntensity
            return try await intent.perform()
        }()
        XCTAssertEqual(result.value, "70")
    }

    func testSetThenGetSetting_defaultIntensity_roundTrips() async throws {
        let set = SetLumaSettingIntent()
        set.setting = .defaultIntensity
        set.value = "80"
        let setResult = try await set.perform()
        XCTAssertEqual(setResult.value, "80")

        let get = GetLumaSettingIntent()
        get.setting = .defaultIntensity
        let getResult = try await get.perform()
        XCTAssertEqual(getResult.value, "80")
        XCTAssertEqual(LumaSettings.defaultIntensity, 80)
    }

    func testSetSetting_intensityOutOfRange_throws() async {
        let set = SetLumaSettingIntent()
        set.setting = .defaultIntensity
        set.value = "150"
        do {
            _ = try await set.perform()
            XCTFail("Expected invalidIntensity")
        } catch let error as SettingIntentError {
            guard case .invalidIntensity = error else { return XCTFail("Wrong error: \(error)") }
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }

    func testSetThenGetSetting_updateOriginals_parsesBoolSpellings() async throws {
        for (input, expected) in [("off", "off"), ("TRUE", "on"), ("no", "off"), ("1", "on")] {
            let set = SetLumaSettingIntent()
            set.setting = .updateOriginals
            set.value = input
            let result = try await set.perform()
            XCTAssertEqual(result.value, expected, "input \(input)")
        }
    }

    func testSetSetting_updateOriginalsGarbage_throws() async {
        let set = SetLumaSettingIntent()
        set.setting = .updateOriginals
        set.value = "maybe"
        do {
            _ = try await set.perform()
            XCTFail("Expected invalidBool")
        } catch let error as SettingIntentError {
            guard case .invalidBool = error else { return XCTFail("Wrong error: \(error)") }
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }
}

// MARK: - Recipe intents

/// Apply Recipe, Save Recipe as Preset and Edit Recipe in Luma, over the
/// same mocks: no Metal, no Photos, a scratch preset store.
final class RecipeIntentsTests: XCTestCase {

    private var mock: MockEditPipeline!
    private var mockPhotoProvider: MockLatestPhotoProvider!
    private var mockConfirmer: MockIntentConfirmer!
    private var mockSaver: MockEditedPhotoSaver!

    override func setUp() {
        super.setUp()
        mock = MockEditPipeline()
        EditPipelineProvider.make = { [unowned self] in self.mock }
        mockPhotoProvider = MockLatestPhotoProvider()
        LatestPhotoProviderFactory.make = { [unowned self] in self.mockPhotoProvider }
        mockConfirmer = MockIntentConfirmer()
        IntentConfirmerFactory.make = { [unowned self] in self.mockConfirmer }
        mockSaver = MockEditedPhotoSaver()
        EditedPhotoSaverFactory.make = { [unowned self] in self.mockSaver }
        for preset in PresetStore.all() { PresetStore.delete(preset.id) }
    }

    override func tearDown() {
        EditPipelineProvider.make = { LumaEditPipeline() }
        LatestPhotoProviderFactory.make = { PhotoKitLatestPhotoProvider() }
        IntentConfirmerFactory.make = { SiriIntentConfirmer() }
        EditedPhotoSaverFactory.make = { PhotoKitEditedPhotoSaver() }
        for preset in PresetStore.all() { PresetStore.delete(preset.id) }
        super.tearDown()
    }

    private func photoFile(name: String = "IMG_0100.heic") -> IntentFile {
        let image = TestImageFactory.createSolidColorImage(color: .red, size: CGSize(width: 32, height: 32))
        return IntentFile(data: image.jpegData(compressionQuality: 0.9)!, filename: name, type: .jpeg)
    }

    private let moodyFilm = #"{"name": "Moody Film", "exposure": -0.1, "contrast": 0.3, "saturation": -0.2, "grain": 0.4, "splitToning": {"shadowHue": 210, "shadowStrength": 0.25}}"#

    func testApplyRecipe_rendersScaledRecipe_savesAndReturnsFile() async throws {
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)

        let intent = ApplyRecipeIntent()
        intent.photo = photoFile()
        intent.recipe = moodyFilm
        intent.intensity = 50

        let result = try await intent.perform()

        XCTAssertEqual(mock.renderCallCount, 1)
        XCTAssertEqual(mock.developCallCount, 0, "a recipe is rendered, never solved")
        XCTAssertEqual(mock.rankedMatchesCallCount, 0)
        let rendered = try XCTUnwrap(mock.lastRenderedRecipe)
        XCTAssertEqual(rendered.base.contrast, 0.15, accuracy: 1e-6, "Intensity scales the recipe, as the slider does")
        XCTAssertEqual(rendered.base.grain, 0.2, accuracy: 1e-6)
        XCTAssertEqual(rendered.base.splitToning.shadowHue, 210, "a hue is a direction, not an amount — it does not scale")
        XCTAssertTrue(rendered.geometry.isIdentity)

        let file = try XCTUnwrap(result.value)
        XCTAssertEqual(file.filename, "IMG_0100 (Luma).jpg")
        XCTAssertGreaterThan(file.data.count, 0)
        XCTAssertEqual(mockSaver.saveCallCount, 1)
        XCTAssertEqual(mockSaver.lastFilename, "IMG_0100 (Luma).jpg")
        XCTAssertTrue(PresetStore.all().isEmpty, "no preset unless asked")
        XCTAssertEqual(ApplyRecipeIntent.savedDialogMessage(title: "Moody Film", presetName: nil),
                       "Developed with Moody Film and saved to your Photos.")
        XCTAssertEqual(ApplyRecipeIntent.savedDialogMessage(title: "Moody Film", presetName: "Ari Moody"),
                       "Developed with Moody Film, saved to your Photos, and kept as the preset Ari Moody.")
    }

    func testApplyRecipe_keepsPresetWhenNamed() async throws {
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)
        let intent = ApplyRecipeIntent()
        intent.photo = photoFile()
        intent.recipe = moodyFilm
        intent.presetName = "Ari Moody"

        _ = try await intent.perform()

        let presets = PresetStore.all()
        XCTAssertEqual(presets.map(\.name), ["Ari Moody"])
        XCTAssertEqual(presets.first?.recipe.base.contrast ?? 0, 0.3, accuracy: 1e-6, "the preset is the whole recipe, not the scaled render")
    }

    func testApplyRecipe_badRecipe_failsBeforeTouchingPhotos() async {
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)
        let intent = ApplyRecipeIntent()
        intent.recipe = #"{"contrast": 1.4}"#

        do {
            _ = try await intent.perform()
            XCTFail("Expected a refusal")
        } catch let error as RecipeIntentError {
            guard case .badRecipe(let reason) = error else { return XCTFail("Wrong error: \(error)") }
            XCTAssertEqual(reason, "contrast is 1.4, outside its range of -1…1.")
        } catch {
            XCTFail("Wrong error: \(error)")
        }
        XCTAssertEqual(mockPhotoProvider.fetchCallCount, 0)
        XCTAssertEqual(mock.renderCallCount, 0)
        XCTAssertEqual(mockSaver.saveCallCount, 0)
    }

    func testApplyRecipe_noPhoto_usesLatestBehindConfirmation() async throws {
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)
        let image = TestImageFactory.createSolidColorImage(color: .orange, size: CGSize(width: 32, height: 32))
        let data = image.jpegData(compressionQuality: 0.9)!
        mockPhotoProvider.result = .success(LatestPhoto(data: data, filename: "IMG_0042.jpg", thumbnailData: data))

        let intent = ApplyRecipeIntent()
        intent.recipe = moodyFilm
        let result = try await intent.perform()

        XCTAssertEqual(mockConfirmer.confirmCallCount, 1)
        XCTAssertEqual(mockConfirmer.lastMessage, "Develop your latest photo with Moody Film?")
        XCTAssertEqual(result.value?.filename, "IMG_0042 (Luma).jpg")
    }

    func testSaveRecipePreset_listsUnderPresets() async throws {
        let intent = SaveRecipePresetIntent()
        intent.name = "  Golden Hour "
        intent.recipe = #"{"warmth": 0.3, "vibrance": 0.2}"#

        let result = try await intent.perform()

        XCTAssertEqual(result.value, "Golden Hour")
        let presets = PresetStore.all()
        XCTAssertEqual(presets.map(\.name), ["Golden Hour"])
        XCTAssertEqual(presets.first?.recipe.base.warmth ?? 0, 0.3, accuracy: 1e-6)
    }

    func testSaveRecipePreset_refusesEmptyNameAndBadRecipe() async {
        let intent = SaveRecipePresetIntent()
        intent.name = "   "
        intent.recipe = #"{"warmth": 0.3}"#
        do { _ = try await intent.perform(); XCTFail("Expected a refusal") } catch {}
        XCTAssertTrue(PresetStore.all().isEmpty)

        intent.name = "Bad"
        intent.recipe = #"{"warmth": 3}"#
        do { _ = try await intent.perform(); XCTFail("Expected a refusal") } catch {}
        XCTAssertTrue(PresetStore.all().isEmpty)
    }

    @MainActor
    func testEditRecipe_stagesTheRecipeForTheBoard() async throws {
        defer { RecipeInbox.shared.clear() }
        let intent = EditRecipeIntent()
        intent.recipe = #"{"exposure": 0.2}"#
        intent.name = "From Shortcuts"
        intent.intensity = 70

        _ = try await intent.perform()

        let pending = try XCTUnwrap(RecipeInbox.shared.pending)
        XCTAssertEqual(pending.name, "From Shortcuts")
        XCTAssertEqual(pending.intensity, 70)
        XCTAssertEqual(pending.recipe.base.exposure, 0.2, accuracy: 1e-6)
    }
}
