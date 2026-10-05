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

    // Measured with ContinuousClock (monotonic, unlike Date). The lower
    // bounds are exact: Task.sleep never returns early. The upper bounds are
    // "it did not hang" checks, generous because the test host shares a
    // machine with other builds — a tight wall-clock ceiling only measured
    // how busy the machine was.
    func testNext_waitsForSpecifiedDuration() async throws {
        var every = Every(.milliseconds(100))
        let clock = ContinuousClock()
        let start = clock.now

        _ = try await every.next()

        let elapsed = clock.now - start
        XCTAssertGreaterThanOrEqual(elapsed, .milliseconds(100), "Should wait at least the full interval")
        XCTAssertLessThan(elapsed, .seconds(5), "Should not hang")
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
        let task = Task {
            var every = Every(.seconds(30))
            return try await every.next()
        }

        // Cancel well before the 30 s interval could elapse.
        task.cancel()

        // Cancellation ends the sequence: either next() returns nil or the
        // sleep throws CancellationError. Never a tick.
        do {
            let result = try await task.value
            XCTAssertNil(result, "Should return nil when cancelled")
        } catch is CancellationError {
            // The sleep was interrupted, which also ends the sequence.
        } catch {
            XCTFail("Cancellation should end the sequence, not raise \(error)")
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
        let clock = ContinuousClock()
        let start = clock.now

        for _ in 0..<5 {
            _ = try await every.next()
        }

        let elapsed = clock.now - start

        // Five full intervals at minimum; the ceiling only catches a hang.
        XCTAssertGreaterThanOrEqual(elapsed, .milliseconds(50), "Should take at least five intervals")
        XCTAssertLessThan(elapsed, .seconds(5), "Should not hang")
    }
}
