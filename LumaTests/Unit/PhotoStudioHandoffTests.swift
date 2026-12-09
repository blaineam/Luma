import XCTest
import ImageIO
import CoreImage
@testable import Luma

/// The cross-app contract, exercised from Luma's side.
///
/// Both halves are written against docs-photo-studio-handoff.md; this checks
/// Luma actually produces what that document promises, because a contract
/// nobody tests is a document two apps disagree with separately.
final class PhotoStudioHandoffTests: XCTestCase {

    /// A temporary folder standing in for the shared App Group container.
    ///
    /// These tests used to read the real container and skip when there was
    /// none — which is always, under an unsigned (CODE_SIGNING_ALLOWED=NO)
    /// test host, so the contract they guard was never actually checked.
    private var container: URL?

    override func setUpWithError() throws {
        try super.setUpWithError()
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoStudioHandoffTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        container = folder
        PhotoStudioHandoff.containerOverride = folder
    }

    override func tearDownWithError() throws {
        PhotoStudioHandoff.containerOverride = nil
        if let container { try? FileManager.default.removeItem(at: container) }
        container = nil
        try super.tearDownWithError()
    }

    /// The URL Ari is asked to open, and the files it will look for.
    ///
    /// This is the whole contract in one test: Ari routes on the host,
    /// reads the `handoff` query, and opens `<id>.heic` / `<id>.json` in the
    /// shared container. If any of those four things move, the other app
    /// silently stops working, and nothing in Luma would otherwise notice.
    func testItWritesWhatAriWillLookFor() throws {

        let image = TestImageFactory.createGradientImage(startColor: .red, endColor: .blue,
                                                         size: CGSize(width: 64, height: 64))
        let handoff = try PhotoStudioHandoff.prepare(image, assetIdentifier: "ABC/L0/001")

        XCTAssertEqual(handoff.url.scheme, "ari")
        XCTAssertEqual(handoff.url.host(), "photo-studio")
        let id = try XCTUnwrap(URLComponents(url: handoff.url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "handoff" })?.value)
        XCTAssertEqual(id, handoff.id)
        XCTAssertNotNil(UUID(uuidString: id), "the id must be a plain UUID — Ari rejects anything else")

        let directory = try XCTUnwrap(container).appendingPathComponent("PhotoStudioHandoff")
        let imageURL = directory.appendingPathComponent("\(id).heic")
        let manifestURL = directory.appendingPathComponent("\(id).json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: imageURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifestURL.path))

        // Decoded the way Ari decodes it, not the way Luma encoded it.
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let raw = try Data(contentsOf: manifestURL)
        // With the decoder Ari uses. This line previously built that decoder
        // and then decoded with a plain one, which is how a manifest Ari
        // could not read passed the test for the contract.
        let manifest = try decoder.decode(PhotoStudioHandoff.Manifest.self, from: raw)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        XCTAssertTrue(json["createdAt"] is String,
                      "createdAt must be an ISO 8601 string — Ari fails the whole manifest otherwise")
        XCTAssertEqual(manifest.assetIdentifier, "ABC/L0/001")
        XCTAssertEqual(manifest.intent, .removeObject)
        // The way home. Without it Ari finishes in the library and the edit
        // you left is still sitting here unfinished.
        let returnURL = try XCTUnwrap(manifest.returnURL.flatMap(URL.init(string:)))
        XCTAssertEqual(PhotoStudioHandoff.returningHandoff(from: returnURL), id)

        // The image has to be readable by CGImageSource, which is what Ari
        // uses — encoding it in a format only Luma can open would fail only
        // on the far side of an app switch.
        let data = try Data(contentsOf: imageURL)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertNotNil(CGImageSourceCreateImageAtIndex(source, 0, nil))

        try? FileManager.default.removeItem(at: imageURL)
        try? FileManager.default.removeItem(at: manifestURL)
    }

    /// Availability is container AND the other app, never one of them.
    /// A photo sent to Ari and never collected must not wait for the next
    /// handoff to be cleared: the launch sweep removes it once it is old.
    func testLaunchSweepClearsAnAbandonedHandoffButKeepsAFreshOne() throws {
        let folder = try XCTUnwrap(container).appendingPathComponent("PhotoStudioHandoff", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = folder.appendingPathComponent("aaaa.heic")
        let fresh = folder.appendingPathComponent("bbbb.heic")
        try Data([1]).write(to: old)
        try Data([1]).write(to: fresh)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-PhotoStudioHandoff.lifetime - 60)],
            ofItemAtPath: old.path)

        PhotoStudioHandoff.sweepExpired()

        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path))
    }

    func testAvailabilityNeedsBothHalves() throws {
        XCTAssertTrue(PhotoStudioHandoff.isAvailable { _ in true })
        XCTAssertFalse(PhotoStudioHandoff.isAvailable { _ in false },
                       "a container without Ari installed is still a door to nowhere")
    }

    /// The manifest is the part the other app parses, so its shape is the
    /// contract and must survive a round trip byte for byte.
    func testTheManifestRoundTrips() throws {
        let manifest = PhotoStudioHandoff.Manifest(assetIdentifier: "ABC-123/L0/001",
                                                   intent: .removeObject)
        let data = try JSONEncoder().encode(manifest)
        let decoded = try JSONDecoder().decode(PhotoStudioHandoff.Manifest.self, from: data)
        XCTAssertEqual(decoded.assetIdentifier, "ABC-123/L0/001")
        XCTAssertEqual(decoded.intent, .removeObject)
        XCTAssertEqual(decoded.sourceApp, "Luma Editor")
    }

    /// Ari keys off these exact strings; renaming a case silently breaks the
    /// other app, which is the failure this catches.
    func testTheIntentWireNamesAreStable() {
        XCTAssertEqual(PhotoStudioHandoff.Manifest.Intent.removeObject.rawValue, "removeObject")
        XCTAssertEqual(PhotoStudioHandoff.Manifest.Intent.open.rawValue, "open")
    }

    /// A return URL naming a path, not an id, must be refused — both sides
    /// delete what they read.
    func testAReturnURLCannotCarryAPath() {
        let bad = URL(string: "luma://photo-studio-return?handoff=../../etc/passwd")!
        XCTAssertNil(PhotoStudioHandoff.returningHandoff(from: bad))
        XCTAssertNil(PhotoStudioHandoff.returningHandoff(from: URL(string: "luma://something-else?handoff=abc")!))
        XCTAssertNil(PhotoStudioHandoff.returningHandoff(from: URL(string: "ari://photo-studio?handoff=abc")!))
    }

    func testTheSharedGroupAndSchemeAreTheOnesAriExpects() {
        XCTAssertEqual(PhotoStudioHandoff.sharedGroup, "group.com.blainemiller.photostudio")
        XCTAssertEqual(PhotoStudioHandoff.scheme, "ari")
        XCTAssertEqual(PhotoStudioHandoff.returnScheme, "luma")
    }

    /// Photos checks a rendered file against the asset's own size, so a
    /// picture back from Ari — whatever size it came back at — is fitted to
    /// the original before the grade is applied.
    func testAReturnedPictureIsFittedToTheOriginal() throws {
        let original = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 4032, height: 3024))
        let returned = CIImage(color: .red).cropped(to: CGRect(x: 10, y: 20, width: 1600, height: 1200))
        let fitted = try XCTUnwrap(LumaPhotoEditor.fitted(returned, to: original.extent))
        XCTAssertEqual(fitted.extent, original.extent)
    }

    /// The whole way back: a handoff goes out, Ari writes its result, the
    /// return URL arrives, and the card that sent it can take the picture.
    @MainActor
    func testAReturnLandsWithTheCardThatSentIt() throws {

        let sent = TestImageFactory.createGradientImage(startColor: .red, endColor: .blue,
                                                        size: CGSize(width: 64, height: 48))
        let handoff = try PhotoStudioHandoff.prepare(sent)
        let card = UUID()
        let suite = "PhotoStudioHandoffTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let studioReturn = PhotoStudioReturn(defaults: defaults)
        studioReturn.willHandOff(handoff: handoff.id, from: card)

        // What Ari writes.
        let directory = try XCTUnwrap(container).appendingPathComponent("PhotoStudioHandoff")
        let result = TestImageFactory.createGradientImage(startColor: .green, endColor: .black,
                                                          size: CGSize(width: 64, height: 48))
        try XCTUnwrap(result.heicData() ?? result.jpegData(compressionQuality: 0.9))
            .write(to: directory.appendingPathComponent("\(handoff.id)-result.heic"))

        let url = try XCTUnwrap(URL(string: "luma://photo-studio-return?handoff=\(handoff.id)"))
        XCTAssertTrue(studioReturn.receive(url))
        XCTAssertNil(studioReturn.take(for: UUID()), "another card must not get it")
        let taken = try XCTUnwrap(studioReturn.take(for: card))
        XCTAssertEqual(taken.size.width * taken.scale, result.size.width * result.scale, accuracy: 1,
                       "the picture Ari wrote, at its own pixel size")
        XCTAssertNil(studioReturn.take(for: card), "it is taken once")
        XCTAssertFalse(studioReturn.receive(url), "and the same URL again brings nothing")
    }
}
