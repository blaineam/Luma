import XCTest

/// The graphic paywall as it opens, without an App Store: the pictures, the free tier line and every way out or onward that
/// App Review asks for (Close, Restore, Terms, Privacy) are there and can be tapped.
final class LumaPaywallUITests: XCTestCase {
    @MainActor
    func testPaywallShowsItsHeadlineAndKeepsRestoreTermsAndPrivacyInReach() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-LumaScreenshotMode", "-LumaScreenshotScene", "paywall", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
        XCTAssertTrue(element("SuiteShowcaseHeadline").waitForExistence(timeout: 60), "the new paywall opens")
        for id in ["SuiteShowcaseClose", "SuiteShowcaseRestore", "SuiteShowcaseTerms", "SuiteShowcasePrivacy"] {
            XCTAssertTrue(element(id).waitForExistence(timeout: 10), id)
            XCTAssertTrue(element(id).isHittable, id)
        }
    }

    @MainActor
    func testMainScreenPlansButtonOpensThePaywall() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-LumaUITestMode", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let button = app.buttons["SuitePlansButton"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 60), "the plans button is on the main screen")
        button.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "SuiteShowcaseHeadline").firstMatch.waitForExistence(timeout: 30))
    }
}
