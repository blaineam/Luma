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
@testable import Luma

// MARK: - Mock pipeline

final class MockEditPipeline: StyleEditPipelineProtocol {
    var styles: [String: UIImage] = [:]
    var developResult: UIImage?
    var bestMatchId: String?

    private(set) var loadStylesCallCount = 0
    private(set) var bestMatchCallCount = 0
    private(set) var developCallCount = 0
    private(set) var lastIntensity: Float?
    private(set) var lastStyleImage: UIImage?

    func loadStyles(maxWidth: CGFloat?) -> [String: UIImage] {
        loadStylesCallCount += 1
        return styles
    }

    func bestMatchStyle(for edit: UIImage) throws -> (id: String, image: UIImage) {
        bestMatchCallCount += 1
        guard !styles.isEmpty else { throw EditPipelineError.noStyles }
        let id = bestMatchId ?? styles.keys.sorted()[0]
        guard let image = styles[id] else { throw EditPipelineError.styleNotFound(id) }
        return (id, image)
    }

    func develop(edit: UIImage, style: UIImage, intensity: Float) throws -> UIImage {
        developCallCount += 1
        lastIntensity = intensity
        lastStyleImage = style
        guard let result = developResult else { throw EditPipelineError.developFailed }
        return result
    }
}

// MARK: - Tests

final class AppIntentsTests: XCTestCase {

    private var mock: MockEditPipeline!
    private var testDefaults: UserDefaults!
    private let suiteName = "LumaAppIntentsTests"

    override func setUp() {
        super.setUp()
        mock = MockEditPipeline()
        EditPipelineProvider.make = { [unowned self] in self.mock }
        testDefaults = UserDefaults(suiteName: suiteName)
        testDefaults.removePersistentDomain(forName: suiteName)
        LumaSettings.defaults = testDefaults
    }

    override func tearDown() {
        EditPipelineProvider.make = { LumaEditPipeline() }
        LumaSettings.defaults = .standard
        testDefaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func makePhotoFile(color: UIColor = .red) -> IntentFile {
        let image = TestImageFactory.createSolidColorImage(color: color, size: CGSize(width: 32, height: 32))
        return IntentFile(data: image.jpegData(compressionQuality: 0.9)!, filename: "input.jpg", type: .jpeg)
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
        XCTAssertEqual(mock.bestMatchCallCount, 0, "Explicit style must not auto-match")
        XCTAssertEqual(mock.lastIntensity, 80)
        let file = try XCTUnwrap(result.value, "Should return an image file")
        XCTAssertGreaterThan(file.data.count, 0, "Should return a non-empty image file")
        XCTAssertTrue(file.filename.hasSuffix(".jpg"))
    }

    func testApplyStyle_withoutStyle_autoMatches() async throws {
        mock.styles = ["style-a": TestImageFactory.createSolidColorImage(color: .blue)]
        mock.bestMatchId = "style-a"
        mock.developResult = TestImageFactory.createSolidColorImage(color: .purple)

        let intent = ApplyStyleIntent()
        intent.photo = makePhotoFile()
        intent.style = nil
        intent.intensity = 25

        _ = try await intent.perform()

        XCTAssertEqual(mock.bestMatchCallCount, 1, "Empty style should auto-match")
        XCTAssertEqual(mock.developCallCount, 1)
        XCTAssertEqual(mock.lastIntensity, 25)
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

    // MARK: Settings intents

    func testGetSetting_defaultIntensity_defaultsTo50() async throws {
        let result = try await {
            let intent = GetLumaSettingIntent()
            intent.setting = .defaultIntensity
            return try await intent.perform()
        }()
        XCTAssertEqual(result.value, "50")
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
