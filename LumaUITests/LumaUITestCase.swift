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
        elements(identifier).firstMatch
    }

    /// Some macOS releases (seen on 27.2) publish a pop-up menu's items under an identifier made from the title
    /// (`cull_a_shoot`, or the title itself: `Copy Photo`) instead of the one the app set (`menuCull`), so the menu items
    /// answer to the identifier, their title, and the title in snake case.
    private static let menuItemTitles: [String: [String]] = [
        "menuStyles": ["My Styles", "Add Styles"], "menuCull": ["Cull a Shoot"], "menuAddPhotos": ["Add Photos"],
        "menuSettings": ["Settings"], "editCardCopy": ["Copy Photo"], "editCardSave": ["Save to Photos"],
        "editCardExport": ["Export Adjustments"], "editCardRemove": ["Remove"], "cullEditPicks": ["Edit the Picks"],
        "stylesReplace": ["Add or Replace Styles"], "styleDelete": ["Delete Style"], "styleRegenerate": ["Regenerate Name"],
    ]

    func elements(_ identifier: String) -> XCUIElementQuery {
        let titles = Self.menuItemTitles[identifier] ?? []
        let ids = [identifier] + titles + titles.map { $0.lowercased().replacingOccurrences(of: " ", with: "_") }
        return app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@", ids))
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
        waitUntil(element, "label == %@ OR value == %@ OR title == %@", [label, label, label], timeout: timeout, message: message, file: file, line: line)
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
        if let number = Double(value) {
            // A switch or slider reports its value as a number on macOS 27.2, as a string elsewhere.
            waitUntil(element, "value == %@ OR value == %@", [value, NSNumber(value: number)], timeout: timeout, message: message, file: file, line: line)
        } else {
            waitUntil(element, "value == %@", [value], timeout: timeout, message: message, file: file, line: line)
        }
    }

    func waitForCount(_ query: XCUIElementQuery, _ count: Int, timeout: TimeInterval = 20, _ message: String = "",
                      file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(query, "count == %d", [count], timeout: timeout, message: message, file: file, line: line)
    }

    // MARK: - Acting

    /// Taps a toolbar/menu item by identifier, whatever its element type.
    func tap(_ identifier: String, _ message: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        require(element(identifier), message ?? identifier, file: file, line: line).hit()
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
        let ok = alertButton(button)
        require(ok, "the alert's \(button) button", file: file, line: line).hit()
        waitForAbsence(ok, "the alert goes away", file: file, line: line)
    }

    /// Opens the context menu on an element (long press on iOS, secondary
    /// click on the Mac) and returns its item with this label. A long press
    /// that lands while the sheet is still settling opens nothing, so it is
    /// tried a second time, held longer.
    @discardableResult
    func openContextMenu(on element: XCUIElement, item: String,
                         file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        reveal(element)
        // An identifier from `menuItemTitles` also answers to its title. Only
        // those are matched by title: the menu bar has its own "Delete".
        let titles = Self.menuItemTitles[item] ?? []
        let names = [item] + titles
        let target = app.descendants(matching: .any).matching(NSPredicate(format: "(elementType == %d OR elementType == %d) AND (label IN %@ OR identifier IN %@ OR title IN %@)", XCUIElement.ElementType.button.rawValue, XCUIElement.ElementType.menuItem.rawValue, names, names, titles)).firstMatch
        for hold in [1.2, 2.5] {
            #if targetEnvironment(macCatalyst)
            element.rightClick()
            #else
            element.press(forDuration: hold)
            #endif
            if target.waitForExistence(timeout: 3) { return target }
        }
        return require(target, "\(item) in the context menu", file: file, line: line)
    }

    /// A button in the alert that is up, falling back to any button with
    /// that label (a Mac alert is a sheet).
    func alertButton(_ label: String) -> XCUIElement {
        #if targetEnvironment(macCatalyst)
        // In the alert itself (a sheet there): a window-wide search also
        // finds the screen behind, whose Save button is not the alert's, and
        // the Touch Bar's copy, which cannot be clicked. The editor is a
        // sheet too, so the alert is the innermost one: the last match.
        let named = NSPredicate(format: "label == %@ OR title == %@", label, label)
        let inSheets = app.sheets.sheets.buttons.matching(named)
        if inSheets.firstMatch.exists { return inSheets.firstMatch }
        let inSheet = app.sheets.buttons.matching(named)
        if inSheet.firstMatch.exists { return inSheet.firstMatch }
        return app.windows.buttons.matching(named).firstMatch
        #else
        let inAlert = app.alerts.buttons[label].firstMatch
        return inAlert.exists ? inAlert : app.buttons.matching(NSPredicate(format: "label == %@", label)).element(boundBy: 0)
        #endif
    }

    /// Commits an alert that has a text field: taps its button at the
    /// button's centre (an element tap first tries to scroll the alert's
    /// button area, and with the keyboard up that tap was lost), then waits
    /// for the alert to go.
    func commitAlert(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = alertButton(label)
        require(button, "the alert's \(label) button", file: file, line: line)
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).hit()
        waitForAbsence(app.textFields.firstMatch, "the alert closes", file: file, line: line)
        // The keyboard outlives the alert for a moment, and on an iPad it
        // covers the bottom of the editor's panel.
        waitForAbsence(app.keyboards.firstMatch, "the keyboard goes", file: file, line: line)
    }

    /// Closes an action sheet: its Cancel where there is one, the tap
    /// outside where it is a popover (iOS 26 and iPad).
    func dismissActionSheet() {
        let outside = app.otherElements["PopoverDismissRegion"].firstMatch
        if outside.exists {
            outside.hit()
        } else {
            alertButton("Cancel").hit()
        }
    }

    /// Scrolls until the element exists and can be hit.
    @discardableResult
    func scrollTo(_ element: XCUIElement, up: Bool = true, maxSwipes: Int = 8) -> XCUIElement {
        var swipes = 0
        while !(element.exists && element.isHittable) && swipes < maxSwipes {
            #if targetEnvironment(macCatalyst)
            // A swipe is a drag on the Mac, which scrolls nothing.
            // On the list itself where a sheet has one: a scroll on the window
            // does not reach it.
            let list = app.sheets.collectionViews.firstMatch
            (list.exists ? list : app.windows.firstMatch).scroll(byDeltaX: 0, deltaY: up ? -300 : 300)
            #else
            up ? app.windows.firstMatch.swipeUp() : app.windows.firstMatch.swipeDown()
            #endif
            swipes += 1
        }
        return element
    }

    /// A point in screen coordinates, as a coordinate of the first window. The Application element of a Catalyst app on some
    /// macOS releases (27.2) has an infinite frame, so a coordinate built from it ("point.x != INFINITY") cannot be pressed.
    func screenPoint(x: CGFloat, y: CGFloat) -> XCUICoordinate {
        let window = app.windows.firstMatch
        let origin = window.frame.origin
        return window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x - origin.x, dy: y - origin.y))
    }

    /// Scrolls the editor's control panel (or any vertical scroller under
    /// the right-hand edge) until the element sits clear of the bottom
    /// section bar. On an iPad the panel is tall and its last controls start
    /// out underneath the bar, where a tap lands on the bar instead.
    @discardableResult
    func reveal(_ element: XCUIElement, maxSwipes: Int = 6) -> XCUIElement {
        let window = app.windows.firstMatch.frame
        for _ in 0..<maxSwipes {
            let frame = element.frame
            guard !frame.isEmpty else { break }
            // The editor's section bar is the bottom of the panel — in a
            // sheet on an iPad, well above the bottom of the window.
            let bar = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH 'editorSection-'")).firstMatch
            let bottom = bar.exists ? min(bar.frame.minY - 12, window.maxY - 150) : window.maxY - 150
            let tooLow = frame.maxY > bottom
            let tooHigh = frame.minY < window.minY + 90
            if !tooLow && !tooHigh { break }
            // In the panel's trailing padding, clear of any slider.
            let x = min(frame.maxX + 6, window.maxX - 4)
            let startY = tooLow ? bottom - 40 : frame.maxY + 40
            let start = screenPoint(x: x, y: startY)
            let end = start.withOffset(CGVector(dx: 0, dy: tooLow ? -180 : 180))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        return element
    }

    /// Drags a slider's thumb like a finger would. `adjust(toNormalizedSliderPosition:)`
    /// sets the value without a matching end of the gesture, so a control
    /// that records one undo step per drag never sees the drag finish.
    func drag(_ slider: XCUIElement, from start: CGFloat = 0.5, to end: CGFloat) {
        let from = slider.coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.5))
        let to = slider.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.5))
        #if targetEnvironment(macCatalyst)
        // A touch-style press does not move a slider on the Mac.
        from.click(forDuration: 0.1, thenDragTo: to)
        #else
        from.press(forDuration: 0.1, thenDragTo: to)
        #endif
    }

    /// Replaces the text in the first text field of an alert.
    func typeIntoAlertField(_ text: String) {
        let field = app.textFields.firstMatch
        require(field, "the alert's text field")
        field.hit()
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
        if let value = valueText, !value.isEmpty { return value }
        return title
    }
}

// A tap is a click on the Mac. XCUIElement.tap() exists on Mac Catalyst but
// its synthesized touch never reached the app's SwiftUI controls (probe,
// 2026-10-09: tap() did nothing, click() opened the alert), so every test
// taps through these.
extension XCUIElement {
    func hit() {
        #if targetEnvironment(macCatalyst)
        click()
        #else
        tap()
        #endif
    }

    func doubleHit() {
        #if targetEnvironment(macCatalyst)
        doubleClick()
        #else
        doubleTap()
        #endif
    }
}

extension XCUICoordinate {
    func hit() {
        #if targetEnvironment(macCatalyst)
        click()
        #else
        tap()
        #endif
    }

    func doubleHit() {
        #if targetEnvironment(macCatalyst)
        doubleClick()
        #else
        doubleTap()
        #endif
    }
}

extension XCUIElement {
    /// The value as text. A slider or switch reports a number rather than a string on the QA guest's macOS 27.2.
    var valueText: String? {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }
}

extension XCUIElement {
    /// A slider's value the way iOS words it ("20", or "70%" for a percentage). macOS 27.2 reports the position as a 0…1 number.
    func sliderText(percent: Bool = false) -> String? {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return "\(Int((number.doubleValue * 100).rounded()))" + (percent ? "%" : "") }
        return nil
    }
}
