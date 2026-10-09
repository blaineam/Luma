//
//  LumaUITestCase.swift
//  LumaUITests
//
//  The shared base for Luma's UI tests.
//
//  Every test launches with `-LumaUITestMode` (DEBUG builds only): the app
//  keeps its store and its defaults in scratch locations, never touches the
//  Photos library (the picker, saving and cull filing are stand-ins), and
//  can be told to start with seeded styles or a board of finished cards. So
//  nothing depends on what is in the simulator's library, nothing a test does
//  survives into the next one, and on the Mac nothing reaches the owner's
//  real styles, presets or settings.
//

import XCTest

class LumaUITestCase: XCTestCase {

    var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        #if !targetEnvironment(macCatalyst)
        // The Simulator's orientation outlives a test run. Another suite's
        // launch tests (runsForEachTargetApplicationUIConfiguration) left the
        // shared device in landscape, where these portrait layouts put the
        // toolbar and the crop presets off-screen (11 failures, 2026-10-05).
        XCUIDevice.shared.orientation = .portrait
        #endif
        app = XCUIApplication()
    }

    override func tearDown() {
        if let app, app.state != .notRunning, app.state != .unknown {
            app.terminate()
        }
        app = nil
        super.tearDown()
    }

    // MARK: - Launching

    /// Launches in UI-test mode.
    /// - Parameters:
    ///   - scene: a screenshot-rig scene (`adjust`, `crop`, `culling`, …);
    ///     nil for the ordinary welcome screen.
    ///   - styles: seed the style library (Golden Hour, Blue Dusk, Forest Shade).
    ///   - board: open on a board of three finished cards (implies styles).
    ///   - reset: wipe the scratch store and defaults first. Off for a
    ///     relaunch that checks something persisted.
    func launch(scene: String? = nil, styles: Bool = false, board: Bool = false,
                reset: Bool = true, extra: [String] = []) {
        var arguments = ["-LumaUITestMode"]
        if reset { arguments.append("-LumaUITestReset") }
        if styles { arguments.append("-LumaUITestStyles") }
        if board { arguments.append("-LumaUITestBoard") }
        if let scene { arguments += ["-LumaScreenshotScene", scene] }
        app.launchArguments = arguments + extra
        app.launch()
    }

    /// Ends this launch and starts another on the same scratch state.
    func relaunch(scene: String? = nil, styles: Bool = false, extra: [String] = []) {
        app.terminate()
        launch(scene: scene, styles: styles, reset: false, extra: extra)
    }

    // MARK: - Finding things

    /// Any element with this accessibility identifier — a button on iOS can
    /// be a menu item on the Mac, so the type is left open.
    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func elements(_ identifier: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: identifier)
    }

    /// Any element whose label is exactly this.
    func labelled(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// Static text containing this. On the Mac a text's words are its
    /// value rather than its label, so both are searched.
    func text(containing fragment: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", fragment, fragment)).firstMatch
    }

    /// Static text reading exactly this (label on iOS, value on the Mac).
    func staticText(_ words: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", words, words)).firstMatch
    }

    // MARK: - Waiting

    /// Fails with the accessibility tree attached, so a missing element can
    /// be diagnosed from the result bundle rather than re-run.
    @discardableResult
    func require(_ element: XCUIElement, timeout: TimeInterval = 15, _ message: String,
                 file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) {
            attachTree()
            XCTFail(message, file: file, line: line)
        }
        return element
    }

    func attachTree() {
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "Accessibility tree"
        tree.lifetime = .keepAlways
        add(tree)
    }

    /// Waits for a predicate on an element (or query) to hold.
    @discardableResult
    func waitUntil(_ object: Any, _ format: String, _ args: [Any] = [], timeout: TimeInterval = 15,
                   message: String = "", file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let predicate = NSPredicate(format: format, argumentArray: args)
        let ok = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: object)],
                                  timeout: timeout) == .completed
        if !ok {
            attachTree()
            XCTFail("\(message) — waited for \(predicate)", file: file, line: line)
        }
        return ok
    }

    func waitForAbsence(_ element: XCUIElement, timeout: TimeInterval = 15, _ message: String,
                        file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(element, "exists == false", timeout: timeout, message: message, file: file, line: line)
    }

    func waitForEnabled(_ element: XCUIElement, _ enabled: Bool, timeout: TimeInterval = 10,
                        _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(element, "isEnabled == %@", [NSNumber(value: enabled)], timeout: timeout, message: message, file: file, line: line)
    }

    func waitForLabel(_ element: XCUIElement, _ label: String, timeout: TimeInterval = 15, _ message: String = "",
                      file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(element, "label == %@ OR value == %@", [label, label], timeout: timeout, message: message, file: file, line: line)
    }

    /// Waits for an element's words (label, or value on the Mac) to contain this.
    func waitForText(_ element: XCUIElement, containing fragment: String, timeout: TimeInterval = 15,
                     _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(element, "label CONTAINS %@ OR value CONTAINS %@", [fragment, fragment],
                  timeout: timeout, message: message, file: file, line: line)
    }

    /// Waits for an element's words to stop reading `old`.
    func waitForText(_ element: XCUIElement, toChangeFrom old: String, timeout: TimeInterval = 15,
                     _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(element, "(label != '' AND label != %@) OR (label == '' AND value != %@)", [old, old],
                  timeout: timeout, message: message, file: file, line: line)
    }

    func waitForValue(_ element: XCUIElement, _ value: String, timeout: TimeInterval = 15, _ message: String = "",
                      file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(element, "value == %@", [value], timeout: timeout, message: message, file: file, line: line)
    }

    func waitForCount(_ query: XCUIElementQuery, _ count: Int, timeout: TimeInterval = 20, _ message: String = "",
                      file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(query, "count == %d", [count], timeout: timeout, message: message, file: file, line: line)
    }

    // MARK: - Acting

    /// Taps a toolbar/menu item by identifier, whatever its element type.
    func tap(_ identifier: String, _ message: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        require(element(identifier), message ?? identifier, file: file, line: line).tap()
    }

    /// Opens the main workflow menu and chooses an item from it.
    func chooseFromWorkflowMenu(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        tap("workflowMenu", "the workflow menu", file: file, line: line)
        tap(identifier, "\(identifier) in the workflow menu", file: file, line: line)
    }

    /// Picks `count` photos from the stand-in picker.
    func pick(_ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        for index in 1...count {
            tap("uitestPickerItem-\(index)", "picker item \(index)", file: file, line: line)
        }
        tap("uitestPickerChoose", "the picker's Choose button", file: file, line: line)
    }

    /// The OK of whatever alert is up.
    func dismissAlert(_ button: String = "OK", file: StaticString = #filePath, line: UInt = #line) {
        let ok = app.buttons[button].firstMatch
        require(ok, "the alert's \(button) button", file: file, line: line).tap()
        waitForAbsence(ok, "the alert goes away", file: file, line: line)
    }

    /// Opens the context menu on an element (long press on iOS, secondary
    /// click on the Mac).
    func openContextMenu(on element: XCUIElement) {
        #if targetEnvironment(macCatalyst)
        element.rightClick()
        #else
        element.press(forDuration: 1.2)
        #endif
    }

    /// A button in the alert that is up, falling back to any button with
    /// that label (a Mac alert is a sheet).
    func alertButton(_ label: String) -> XCUIElement {
        let inAlert = app.alerts.buttons[label].firstMatch
        return inAlert.exists ? inAlert : app.buttons.matching(NSPredicate(format: "label == %@", label)).element(boundBy: 0)
    }

    /// Commits an alert that has a text field: taps its button at the
    /// button's centre (an element tap first tries to scroll the alert's
    /// button area, and with the keyboard up that tap was lost), then waits
    /// for the alert to go.
    func commitAlert(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = alertButton(label)
        require(button, "the alert's \(label) button", file: file, line: line)
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        waitForAbsence(app.textFields.firstMatch, "the alert closes", file: file, line: line)
    }

    /// Closes an action sheet: its Cancel where there is one, the tap
    /// outside where it is a popover (iOS 26 and iPad).
    func dismissActionSheet() {
        let outside = app.otherElements["PopoverDismissRegion"].firstMatch
        if outside.exists {
            outside.tap()
        } else {
            alertButton("Cancel").tap()
        }
    }

    /// Scrolls until the element exists and can be hit.
    @discardableResult
    func scrollTo(_ element: XCUIElement, up: Bool = true, maxSwipes: Int = 8) -> XCUIElement {
        var swipes = 0
        while !(element.exists && element.isHittable) && swipes < maxSwipes {
            up ? app.swipeUp() : app.swipeDown()
            swipes += 1
        }
        return element
    }

    /// Drags a slider's thumb like a finger would. `adjust(toNormalizedSliderPosition:)`
    /// sets the value without a matching end of the gesture, so a control
    /// that records one undo step per drag never sees the drag finish.
    func drag(_ slider: XCUIElement, from start: CGFloat = 0.5, to end: CGFloat) {
        let from = slider.coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.5))
        let to = slider.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.5))
        from.press(forDuration: 0.1, thenDragTo: to)
    }

    /// Replaces the text in the first text field of an alert.
    func typeIntoAlertField(_ text: String) {
        let field = app.textFields.firstMatch
        require(field, "the alert's text field")
        field.tap()
        // Select whatever is there and type over it.
        if let current = field.value as? String, !current.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2))
        }
        field.typeText(text)
    }
}

extension XCUIElement {
    /// What the element says: its label, or on the Mac (where a static
    /// text's words are its value) its value.
    var text: String {
        if !label.isEmpty { return label }
        return (value as? String) ?? ""
    }
}
