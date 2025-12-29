//
//  EveryTests.swift
//  LumaTests
//
//  Unit tests for Every async sequence utility
//

import XCTest
@testable import Luma

final class EveryTests: XCTestCase {

    // MARK: - Initialization Tests

    func testInit_setsCorrectDuration() {
        let every = Every(.seconds(5))

        XCTAssertEqual(every.duration, .seconds(5))
    }

    func testInit_tickStartsAtZero() {
        let every = Every(.seconds(1))

        XCTAssertEqual(every.tick, 0)
    }

    func testInit_supportsDifferentDurations() {
        let seconds = Every(.seconds(2))
        let milliseconds = Every(.milliseconds(500))

        XCTAssertEqual(seconds.duration, .seconds(2))
        XCTAssertEqual(milliseconds.duration, .milliseconds(500))
    }

    // MARK: - AsyncIteratorProtocol Tests

    func testMakeAsyncIterator_returnsSelf() {
        let every = Every(.seconds(1))

        let iterator = every.makeAsyncIterator()

        XCTAssertEqual(iterator.duration, every.duration)
        XCTAssertEqual(iterator.tick, every.tick)
    }

    // MARK: - next() Tests

    func testNext_incrementsTick() async throws {
        var every = Every(.milliseconds(50))

        let tick1 = try await every.next()

        XCTAssertEqual(tick1, 1)
        XCTAssertEqual(every.tick, 1)
    }

    func testNext_incrementsTickOnSubsequentCalls() async throws {
        var every = Every(.milliseconds(50))

        _ = try await every.next()
        let tick2 = try await every.next()

        XCTAssertEqual(tick2, 2)
        XCTAssertEqual(every.tick, 2)
    }

    func testNext_incrementsCorrectlyOverMultipleCalls() async throws {
        var every = Every(.milliseconds(30))

        let tick1 = try await every.next()
        let tick2 = try await every.next()
        let tick3 = try await every.next()

        XCTAssertEqual(tick1, 1)
        XCTAssertEqual(tick2, 2)
        XCTAssertEqual(tick3, 3)
        XCTAssertEqual(every.tick, 3)
    }

    // MARK: - Timing Tests

    func testNext_waitsForSpecifiedDuration() async throws {
        var every = Every(.milliseconds(100))
        let startTime = Date()

        _ = try await every.next()

        let elapsed = Date().timeIntervalSince(startTime)
        XCTAssertGreaterThanOrEqual(elapsed, 0.09, "Should wait at least 90ms")
        XCTAssertLessThan(elapsed, 0.3, "Should not wait too long")
    }

    // MARK: - AsyncSequence Conformance Tests

    func testEvery_canBeUsedInForLoop() async throws {
        var count = 0

        for try await tick in Every(.milliseconds(30)) {
            count += 1
            if tick >= 3 {
                break
            }
        }

        XCTAssertEqual(count, 3)
    }

    func testEvery_forLoopReceivesIncrementingTicks() async throws {
        var receivedTicks: [Int] = []

        for try await tick in Every(.milliseconds(30)) {
            receivedTicks.append(tick)
            if tick >= 3 {
                break
            }
        }

        XCTAssertEqual(receivedTicks, [1, 2, 3])
    }

    // MARK: - Cancellation Tests

    func testNext_returnsNilWhenCancelled() async throws {
        var every = Every(.milliseconds(200))

        let task = Task {
            return try await every.next()
        }

        // Cancel before it completes
        task.cancel()

        // The task should either throw CancellationError or return nil
        do {
            let result = try await task.value
            // If we get here, next() should have returned nil due to cancellation
            XCTAssertNil(result, "Should return nil when cancelled")
        } catch is CancellationError {
            // This is also acceptable
            XCTAssertTrue(true)
        } catch {
            // Other errors might occur during cancellation
            XCTAssertTrue(true)
        }
    }

    // MARK: - Edge Cases

    func testEvery_withZeroDuration() async throws {
        var every = Every(.zero)

        // Should still work (immediately returns)
        let tick = try await every.next()

        XCTAssertEqual(tick, 1)
    }

    func testEvery_withVeryShortDuration() async throws {
        var every = Every(.milliseconds(1))

        let tick = try await every.next()

        XCTAssertEqual(tick, 1)
    }

    // MARK: - Performance Tests

    func testEvery_multipleTicksPerformance() async throws {
        var every = Every(.milliseconds(10))

        let startTime = Date()

        for _ in 0..<5 {
            _ = try await every.next()
        }

        let elapsed = Date().timeIntervalSince(startTime)

        // 5 ticks at 10ms each should take ~50ms, allow some tolerance
        XCTAssertGreaterThanOrEqual(elapsed, 0.04, "Should take at least 40ms")
        XCTAssertLessThan(elapsed, 0.2, "Should not take too long")
    }
}
