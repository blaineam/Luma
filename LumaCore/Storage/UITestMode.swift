//
//  UITestMode.swift
//  Luma
//
//  The deterministic launch mode the XCUITests drive (`-LumaUITestMode`).
//
//  It builds on the screenshot rig (`-LumaScreenshotMode`, which it implies)
//  and adds what a test needs and a screenshot does not: a scratch store and
//  a scratch defaults suite, so a run on the Mac can never read or write the
//  owner's real library (an unsigned Catalyst build is not sandboxed, and the
//  real App Group folder is right there), seeded styles, a ready-made board,
//  and stand-ins for everything that would otherwise reach the Photos
//  library — the picker, saving, and culling's album filing.
//
//  DEBUG ONLY. In a Release build every switch below is a constant `false`
//  and none of the launch-argument strings exist, so shipping behaviour is
//  unchanged and the optimiser removes the test branches.
//

import Foundation

enum UITestMode {
#if DEBUG
    private static let arguments = ProcessInfo.processInfo.arguments

    /// True when the UI tests launched the app.
    static let isActive = arguments.contains("-LumaUITestMode")

    private static func flag(_ name: String) -> Bool {
        isActive && arguments.contains(name)
    }

    private static func value(after name: String) -> String? {
        guard isActive, let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// Wipe the scratch store and defaults before anything reads them.
    /// Passed on a test's first launch, left off a relaunch that checks
    /// something persisted.
    static var resetsState: Bool { flag("-LumaUITestReset") }
    /// Seed the style library with the bundled reference photos.
    static var seedsStyles: Bool { flag("-LumaUITestStyles") }
    /// Open on a board of finished cards rather than the welcome screen.
    static var opensBoard: Bool { flag("-LumaUITestBoard") }
    /// The welcome wall with nothing on it — a first launch with no library.
    static var showsEmptyWall: Bool { flag("-LumaUITestEmptyWall") }
    /// Answer the Photos permission request with "denied".
    static var deniesPhotos: Bool { flag("-LumaUITestPhotosDenied") }
    /// Make every save to Photos fail.
    static var failsSaves: Bool { flag("-LumaUITestSaveFails") }
    /// Ask for the edits picker on launch, as the Siri fallback does,
    /// carrying this style id.
    static var requestedEditPickerStyle: String? { value(after: "-LumaUITestRequestEditPicker") }

    /// The scratch root everything Luma stores goes under.
    static let storageRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("LumaUITestStorage", isDirectory: true)
    /// The scratch defaults suite.
    static let defaultsSuiteName = "com.blainemiller.Luma.uitest"
#else
    static let isActive = false
    static var resetsState: Bool { false }
    static var seedsStyles: Bool { false }
    static var opensBoard: Bool { false }
    static var showsEmptyWall: Bool { false }
    static var deniesPhotos: Bool { false }
    static var failsSaves: Bool { false }
    static var requestedEditPickerStyle: String? { nil }
#endif
}
