//
//  MockUserDefaults.swift
//  LumaTests
//
//  Mock UserDefaults for testing AppStoreRatingManager
//

import Foundation

class MockUserDefaults {

    private var storage: [String: Any] = [:]

    // MARK: - Call Tracking
    var setCallCount = 0
    var objectCallCount = 0
    var integerCallCount = 0
    var boolCallCount = 0
    var removeObjectCallCount = 0

    // MARK: - Protocol-like Implementation

    func object(forKey defaultName: String) -> Any? {
        objectCallCount += 1
        return storage[defaultName]
    }

    func set(_ value: Any?, forKey defaultName: String) {
        setCallCount += 1
        storage[defaultName] = value
    }

    func integer(forKey defaultName: String) -> Int {
        integerCallCount += 1
        return storage[defaultName] as? Int ?? 0
    }

    func bool(forKey defaultName: String) -> Bool {
        boolCallCount += 1
        return storage[defaultName] as? Bool ?? false
    }

    func removeObject(forKey defaultName: String) {
        removeObjectCallCount += 1
        storage.removeValue(forKey: defaultName)
    }

    // MARK: - Test Helpers

    func reset() {
        storage = [:]
        setCallCount = 0
        objectCallCount = 0
        integerCallCount = 0
        boolCallCount = 0
        removeObjectCallCount = 0
    }

    func setStorage(_ key: String, _ value: Any) {
        storage[key] = value
    }
}
