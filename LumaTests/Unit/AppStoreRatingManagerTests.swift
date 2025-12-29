//
//  AppStoreRatingManagerTests.swift
//  LumaTests
//
//  Unit tests for AppStoreRatingManager
//

import XCTest
@testable import Luma

final class AppStoreRatingManagerTests: XCTestCase {

    var sut: AppStoreRatingManager!

    override func setUp() {
        super.setUp()
        sut = AppStoreRatingManager.shared
        sut.resetForTesting()
    }

    override func tearDown() {
        sut.resetForTesting()
        super.tearDown()
    }

    // MARK: - incrementLaunchCount() Tests

    func testIncrementLaunchCount_incrementsFromZero() {
        let initialCount = UserDefaults.standard.integer(forKey: "AppStoreRating_LaunchCount")
        XCTAssertEqual(initialCount, 0, "Should start at 0 after reset")

        sut.incrementLaunchCount()

        let newCount = UserDefaults.standard.integer(forKey: "AppStoreRating_LaunchCount")
        XCTAssertEqual(newCount, 1, "Should increment to 1")
    }

    func testIncrementLaunchCount_incrementsMultipleTimes() {
        sut.incrementLaunchCount()
        sut.incrementLaunchCount()
        sut.incrementLaunchCount()

        let count = UserDefaults.standard.integer(forKey: "AppStoreRating_LaunchCount")
        XCTAssertEqual(count, 3, "Should increment correctly")
    }

    // MARK: - incrementSignificantActionCount() Tests

    func testIncrementSignificantActionCount_incrementsFromZero() {
        let initialCount = UserDefaults.standard.integer(forKey: "AppStoreRating_SignificantActionCount")
        XCTAssertEqual(initialCount, 0, "Should start at 0 after reset")

        sut.incrementSignificantActionCount()

        let newCount = UserDefaults.standard.integer(forKey: "AppStoreRating_SignificantActionCount")
        XCTAssertEqual(newCount, 1, "Should increment to 1")
    }

    func testIncrementSignificantActionCount_incrementsMultipleTimes() {
        sut.incrementSignificantActionCount()
        sut.incrementSignificantActionCount()
        sut.incrementSignificantActionCount()
        sut.incrementSignificantActionCount()
        sut.incrementSignificantActionCount()

        let count = UserDefaults.standard.integer(forKey: "AppStoreRating_SignificantActionCount")
        XCTAssertEqual(count, 5, "Should increment correctly")
    }

    // MARK: - resetForTesting() Tests

    func testResetForTesting_clearsLaunchCount() {
        sut.incrementLaunchCount()
        sut.incrementLaunchCount()
        sut.incrementLaunchCount()

        sut.resetForTesting()

        let count = UserDefaults.standard.integer(forKey: "AppStoreRating_LaunchCount")
        XCTAssertEqual(count, 0, "Launch count should be reset to 0")
    }

    func testResetForTesting_clearsSignificantActionCount() {
        sut.incrementSignificantActionCount()
        sut.incrementSignificantActionCount()

        sut.resetForTesting()

        let count = UserDefaults.standard.integer(forKey: "AppStoreRating_SignificantActionCount")
        XCTAssertEqual(count, 0, "Significant action count should be reset to 0")
    }

    func testResetForTesting_clearsHasRequestedReview() {
        UserDefaults.standard.set(true, forKey: "AppStoreRating_HasRequestedReview")

        sut.resetForTesting()

        let hasRequested = UserDefaults.standard.bool(forKey: "AppStoreRating_HasRequestedReview")
        XCTAssertFalse(hasRequested, "HasRequestedReview should be reset to false")
    }

    func testResetForTesting_setsNewFirstLaunchDate() {
        sut.resetForTesting()

        let firstLaunchDate = UserDefaults.standard.object(forKey: "AppStoreRating_FirstLaunchDate") as? Date

        XCTAssertNotNil(firstLaunchDate, "First launch date should be set")

        // Verify it's recent (within last second)
        if let date = firstLaunchDate {
            let timeDiff = abs(date.timeIntervalSinceNow)
            XCTAssertLessThan(timeDiff, 1.0, "First launch date should be set to now")
        }
    }

    // MARK: - requestReviewIfAppropriate() Tests

    func testRequestReviewIfAppropriate_doesNotRequestWhenConditionsNotMet() {
        // Fresh state - no launches, no actions, no time passed
        sut.resetForTesting()

        // This should not trigger a review (conditions not met)
        sut.requestReviewIfAppropriate()

        let hasRequested = UserDefaults.standard.bool(forKey: "AppStoreRating_HasRequestedReview")
        XCTAssertFalse(hasRequested, "Should not request review when conditions not met")
    }

    func testRequestReviewIfAppropriate_doesNotRequestAfterAlreadyRequested() {
        // Mark as already requested
        UserDefaults.standard.set(true, forKey: "AppStoreRating_HasRequestedReview")

        // Try to request again
        sut.requestReviewIfAppropriate()

        // Should still be true (no change), verifying it didn't crash or reset
        let hasRequested = UserDefaults.standard.bool(forKey: "AppStoreRating_HasRequestedReview")
        XCTAssertTrue(hasRequested)
    }

    func testRequestReviewIfAppropriate_doesNotRequestWithInsufficientLaunches() {
        // Set significant actions and old date but insufficient launches
        for _ in 0..<5 {
            sut.incrementSignificantActionCount()
        }

        // Set first launch date to 30 days ago
        let oldDate = Calendar.current.date(byAdding: .day, value: -30, to: Date())
        UserDefaults.standard.set(oldDate, forKey: "AppStoreRating_FirstLaunchDate")

        // Only 5 launches (minimum is 10)
        for _ in 0..<5 {
            sut.incrementLaunchCount()
        }

        sut.requestReviewIfAppropriate()

        let hasRequested = UserDefaults.standard.bool(forKey: "AppStoreRating_HasRequestedReview")
        XCTAssertFalse(hasRequested, "Should not request with insufficient launches")
    }

    func testRequestReviewIfAppropriate_doesNotRequestWithInsufficientDays() {
        // Set launches and actions but recent first launch
        for _ in 0..<15 {
            sut.incrementLaunchCount()
        }
        for _ in 0..<5 {
            sut.incrementSignificantActionCount()
        }

        // First launch was today (not 7 days ago)
        let recentDate = Date()
        UserDefaults.standard.set(recentDate, forKey: "AppStoreRating_FirstLaunchDate")

        sut.requestReviewIfAppropriate()

        let hasRequested = UserDefaults.standard.bool(forKey: "AppStoreRating_HasRequestedReview")
        XCTAssertFalse(hasRequested, "Should not request with insufficient days")
    }

    func testRequestReviewIfAppropriate_doesNotRequestWithInsufficientActions() {
        // Set launches and old date but insufficient actions
        for _ in 0..<15 {
            sut.incrementLaunchCount()
        }

        // Only 1 significant action (minimum is 3)
        sut.incrementSignificantActionCount()

        // Set first launch date to 30 days ago
        let oldDate = Calendar.current.date(byAdding: .day, value: -30, to: Date())
        UserDefaults.standard.set(oldDate, forKey: "AppStoreRating_FirstLaunchDate")

        sut.requestReviewIfAppropriate()

        let hasRequested = UserDefaults.standard.bool(forKey: "AppStoreRating_HasRequestedReview")
        XCTAssertFalse(hasRequested, "Should not request with insufficient significant actions")
    }

    // MARK: - Singleton Tests

    func testShared_returnsSameInstance() {
        let instance1 = AppStoreRatingManager.shared
        let instance2 = AppStoreRatingManager.shared

        XCTAssertTrue(instance1 === instance2, "shared should return the same instance")
    }
}
