import XCTest
@testable import Calyx

@MainActor
final class AppDelegateApplyGhosttyResourcesDirEnvironmentTests: XCTestCase {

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

    private func makeTempDir() throws -> URL {
        let raw = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppDelegateApplyGhosttyResourcesDirEnvironmentTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        let url = raw.resolvingSymlinksInPath()
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    @discardableResult
    private func mkdir(_ name: String, under parent: URL) throws -> URL {
        let url = parent.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func test_validBundledShellIntegration_setsResolvedPathOverwritingBogusValue() throws {
        LaunchEnvironment._setOverrideForTesting(variableName, "/bogus/inherited/path")
        let realBefore = getenv(variableName).map { String(cString: $0) }
        let root = try makeTempDir()
        let ghosttyDir = try mkdir("ghostty", under: root)
        try mkdir("shell-integration", under: ghosttyDir)

        let appDelegate = AppDelegate()
        appDelegate._ghosttyResourcesRootForTesting = root

        appDelegate.applyGhosttyResourcesDirEnvironmentIfNeeded()

        XCTAssertEqual(
            currentValue(), ghosttyDir.path,
            "with a valid bundled ghostty/shell-integration, launch must set GHOSTTY_RESOURCES_DIR to the bundled path, overwriting any inherited value"
        )
        XCTAssertEqual(recordedSets.map(\.name), [variableName])
        XCTAssertEqual(getenv(variableName).map { String(cString: $0) }, realBefore, "the injected setter must replace the real setenv")
    }

    func test_missingShellIntegration_leavesPreExistingValueUntouched() throws {
        LaunchEnvironment._setOverrideForTesting(variableName, "/bogus/inherited/path")
        let realBefore = getenv(variableName).map { String(cString: $0) }
        let root = try makeTempDir()
        try mkdir("ghostty", under: root)

        let appDelegate = AppDelegate()
        appDelegate._ghosttyResourcesRootForTesting = root

        appDelegate.applyGhosttyResourcesDirEnvironmentIfNeeded()

        XCTAssertEqual(
            currentValue(), "/bogus/inherited/path",
            "when the bundle has no shell-integration, launch must never overwrite (or clear) an already-present GHOSTTY_RESOURCES_DIR value"
        )
        XCTAssertTrue(recordedSets.isEmpty)
        XCTAssertEqual(getenv(variableName).map { String(cString: $0) }, realBefore)
    }
}
