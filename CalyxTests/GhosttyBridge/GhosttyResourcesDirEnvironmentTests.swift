import XCTest
@testable import Calyx

final class GhosttyResourcesDirEnvironmentTests: XCTestCase {

    private let variableName = "GHOSTTY_RESOURCES_DIR"
    private var recordedSets: [(name: String, value: String)] = []

    override func setUp() {
        super.setUp()
        recordedSets = []
        LaunchEnvironment._setterForTesting = { [unowned self] name, value in
            self.recordedSets.append((name, value))
            LaunchEnvironment._setOverrideForTesting(name, value)
        }
    }

    override func tearDown() {
        LaunchEnvironment._setterForTesting = nil
        LaunchEnvironment._resetOverridesForTesting()
        super.tearDown()
    }

    private func currentValue() -> String? {
        LaunchEnvironment.value(variableName)
    }

    func test_apply_withResolvedPath_overwritesPreExistingBogusValue() {
        LaunchEnvironment._setOverrideForTesting(variableName, "/bogus/inherited/path")

        GhosttyResourcesDirEnvironment.apply("/opt/calyx-fixture/Resources/ghostty")

        XCTAssertEqual(
            currentValue(), "/opt/calyx-fixture/Resources/ghostty",
            "a resolved bundled path must overwrite an inherited value, since Calyx's bundled scripts are version-matched to the embedded libghostty and an inherited path may not be"
        )
    }

    func test_apply_withResolvedPath_setsVariableWhenNoneWasSetBefore() {
        LaunchEnvironment._setOverrideForTesting(variableName, nil)

        GhosttyResourcesDirEnvironment.apply("/opt/calyx-fixture/Resources/ghostty")

        XCTAssertEqual(currentValue(), "/opt/calyx-fixture/Resources/ghostty")
        XCTAssertEqual(recordedSets.map(\.name), [variableName])
        XCTAssertEqual(recordedSets.map(\.value), ["/opt/calyx-fixture/Resources/ghostty"])
    }

    func test_apply_withNilResolution_leavesPreExistingValueUntouched() {
        LaunchEnvironment._setOverrideForTesting(variableName, "/bogus/inherited/path")

        GhosttyResourcesDirEnvironment.apply(nil)

        XCTAssertEqual(
            currentValue(), "/bogus/inherited/path",
            "when the bundle check failed (nil resolution), an already-present value must be left untouched rather than cleared"
        )
    }

    func test_apply_withNilResolution_leavesVariableUnset() {
        LaunchEnvironment._setOverrideForTesting(variableName, nil)

        GhosttyResourcesDirEnvironment.apply(nil)

        XCTAssertNil(
            currentValue(),
            "when the bundle check failed and nothing was set before, apply(nil) must not set the variable"
        )
        XCTAssertTrue(recordedSets.isEmpty)
    }
}
