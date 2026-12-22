//
//  LumaEarlierBuyerTests.swift
//  LumaTests
//
//  People who bought Luma while it cost money keep every feature. Uses Luma's real cutoffs, so a wrong
//  number here fails before it ships.
//

import XCTest
import MillerSuite
@testable import Luma

final class LumaEarlierBuyerTests: XCTestCase {
    private let cutoff = SuiteGrandfather.Cutoff(firstFreeBuild: LumaFreemiumFirstBuild,
                                                 firstFreeMacVersion: LumaFreemiumFirstMacVersion, freeSince: LumaFreeSince)

    private func paid(_ version: String, bought: Date? = nil, _ env: SuiteGrandfather.Environment = .production) -> Bool {
        SuiteGrandfather.isGrandfathered(originalAppVersion: version, originalPurchaseDate: bought, environment: env, cutoff: cutoff)
    }

    func testEveryPaidReleaseKeepsEverything() {
        // Phone purchases report the build, Mac purchases the version; either can be read on either device.
        for v in ["1", "5", "15", "58", "64", "1.4.1", "1.7.0", "2.0.4", "65", "2.1.0"] {
            XCTAssertTrue(paid(v), v)
        }
    }

    func testFreeDownloadsAreNotEarlierBuyers() {
        for v in ["66", "70", "2.1.1", "2.2.0", "3.0.0"] {
            XCTAssertFalse(paid(v, bought: LumaFreeSince.addingTimeInterval(86_400)), v)
        }
    }

    func testAPurchaseBeforeTheFreePriceCountsWhateverTheVersion() {
        XCTAssertTrue(paid("66", bought: LumaFreeSince.addingTimeInterval(-1)))
    }

    func testNobodyWhoPaysMeetsThePaywallWhileTheDownloadHasAPrice() {
        let now = SuiteGrandfather.Cutoff(firstFreeBuild: LumaFreemiumFirstBuild, firstFreeMacVersion: LumaFreemiumFirstMacVersion,
                                          freeSince: LumaFreeSince, stillPaid: true)
        for v in ["9999", "99.0.0"] {
            XCTAssertTrue(SuiteGrandfather.isGrandfathered(originalAppVersion: v, originalPurchaseDate: LumaFreeSince.addingTimeInterval(864_000), environment: .production, cutoff: now), v)
        }
    }

    func testTestFlightUsesTheAgeOfTheAppsData() {
        XCTAssertFalse(paid("1.0", bought: Date(timeIntervalSince1970: 0), .sandbox))
        XCTAssertTrue(SuiteGrandfather.testerHadAppBefore(appDataCreated: LumaFreeSince.addingTimeInterval(-86_400), environment: .sandbox, cutoff: cutoff))
        XCTAssertFalse(SuiteGrandfather.testerHadAppBefore(appDataCreated: LumaFreeSince.addingTimeInterval(86_400), environment: .sandbox, cutoff: cutoff))
    }
}
