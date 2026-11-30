import Foundation
import os

enum LaunchEnvironment {
    static var values: [String: String] {
        var merged = ProcessInfo.processInfo.environment
        #if DEBUG
        for (name, override) in testState.withLock({ $0.overrides }) {
            merged[name] = override
        }
        #endif
        return merged
    }

    static func value(_ name: String) -> String? {
        values[name]
    }

    static func set(_ name: String, _ value: String) {
        #if DEBUG
        if let setter = _setterForTesting {
            setter(name, value)
            return
        }
        #endif
        setenv(name, value, 1)
    }

    #if DEBUG
    private struct TestState {
        var overrides: [String: String?] = [:]
        var setter: (@Sendable (String, String) -> Void)?
    }

    private static let testState = OSAllocatedUnfairLock(initialState: TestState())

    static var _setterForTesting: ((String, String) -> Void)? {
        get { testState.withLock { $0.setter } }
        set {
            let wrapped = newValue.map { setter in
                nonisolated(unsafe) let unchecked = setter
                return { @Sendable (name: String, value: String) in unchecked(name, value) }
            }
            testState.withLock { $0.setter = wrapped }
        }
    }

    static func _setOverrideForTesting(_ name: String, _ value: String?) {
        testState.withLock { $0.overrides[name] = .some(value) }
    }

    static func _removeOverrideForTesting(_ name: String) {
        testState.withLock { $0.overrides[name] = nil }
    }

    static func _resetOverridesForTesting() {
        testState.withLock { $0.overrides = [:] }
    }
    #endif
}
