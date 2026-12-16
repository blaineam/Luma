//
//  LumaEditMeterTests.swift
//  LumaTests
//
//  The free tier's monthly edit allowance: a capped free person is blocked at the 11th distinct photo, the same
//  photo again is allowed, and an entitled person is never capped. Uses an injected UserDefaults suite and an
//  injected month, so nothing touches the real defaults or the real calendar.
//

import XCTest
@testable import Luma

/// A stand-in with the same rules as the Suite package's monthly quota (distinct photos per month, re-touching
/// a counted photo is free), backed by an injected defaults suite.
private final class SuiteBackedQuota: LumaEditQuota {
    let limit: Int
    private let defaults: UserDefaults
    private var month: String
    private let key = "test.luma.edits"

    init(limit: Int, defaults: UserDefaults, month: String) {
        self.limit = limit; self.defaults = defaults; self.month = month
    }

    private var ids: [String] {
        guard let d = defaults.dictionary(forKey: key), d["month"] as? String == month,
              let ids = d["ids"] as? [String] else { return [] }
        return ids
    }
    var used: Int { ids.count }
    var remaining: Int { max(0, limit - used) }
    func allows(_ itemID: String) -> Bool { ids.contains(itemID) || ids.count < limit }
    func consume(_ itemID: String) -> Bool {
        var current = ids
        if current.contains(itemID) { return true }
        guard current.count < limit else { return false }
        current.append(itemID)
        defaults.set(["month": month, "ids": current], forKey: key)
        return true
    }
    func rollOver(to newMonth: String) { month = newMonth }
}

final class LumaEditMeterTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suiteName = "LumaEditMeterTests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func quota() -> SuiteBackedQuota {
        SuiteBackedQuota(limit: LumaGate.freeEditsPerMonth, defaults: defaults, month: "2026-12")
    }

    func testFreeLimitIsTen() {
        XCTAssertEqual(LumaGate.freeEditsPerMonth, 10)
    }

    func testCappedFreeUserIsBlockedAtTheEleventhDistinctPhoto() {
        let meter = LumaEditMeter(quota: quota(), isEntitled: false)
        for index in 1...10 { XCTAssertTrue(meter.commit("photo-\(index)"), "photo \(index) is within the allowance") }
        XCTAssertFalse(meter.allows("photo-11"))
        XCTAssertFalse(meter.commit("photo-11"))
        XCTAssertEqual(meter.remaining, 0)
    }

    func testSamePhotoAgainIsAllowedAfterTheCap() {
        let meter = LumaEditMeter(quota: quota(), isEntitled: false)
        for index in 1...10 { meter.commit("photo-\(index)") }
        XCTAssertTrue(meter.allows("photo-3"))
        XCTAssertTrue(meter.commit("photo-3"))
        XCTAssertEqual(meter.remaining, 0, "re-editing a counted photo uses nothing more")
    }

    func testAllowsCountsNothing() {
        let meter = LumaEditMeter(quota: quota(), isEntitled: false)
        XCTAssertTrue(meter.allows("photo-1"))
        XCTAssertEqual(meter.remaining, 10, "opening or checking a photo is free")
    }

    func testEntitledUserIsNeverCappedAndSeesNoCounter() {
        let q = quota()
        let meter = LumaEditMeter(quota: q, isEntitled: true)
        for index in 1...25 { XCTAssertTrue(meter.commit("photo-\(index)")) }
        XCTAssertTrue(meter.allows("photo-99"))
        XCTAssertNil(meter.remaining)
        XCTAssertEqual(q.used, 0, "an entitled person is not counted at all")
    }

    func testNoQuotaMeansNoCap() {
        let meter = LumaEditMeter(quota: nil, isEntitled: false)
        XCTAssertTrue(meter.commit("anything"))
        XCTAssertNil(meter.remaining)
    }

    func testAllowanceResetsNextMonth() {
        let q = quota()
        let meter = LumaEditMeter(quota: q, isEntitled: false)
        for index in 1...10 { meter.commit("photo-\(index)") }
        XCTAssertFalse(meter.allows("photo-11"))
        q.rollOver(to: "2027-01")
        XCTAssertTrue(meter.allows("photo-11"))
        XCTAssertEqual(meter.remaining, 10)
    }

    func testLockedMessageForEditsIsTheLimitMessage() {
        XCTAssertEqual(LumaGate.lockedMessage(for: .unlimitedEdits), LumaGate.editLimitMessage)
        XCTAssertFalse(LumaGate.editLimitMessage.isEmpty)
    }
}
