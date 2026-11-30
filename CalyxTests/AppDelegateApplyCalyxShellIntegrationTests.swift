import XCTest
@testable import Calyx

@MainActor
final class AppDelegatePrepareCalyxShellIntegrationTests: XCTestCase {

    private let settingsSuiteName = "com.calyx.tests.AppDelegatePrepareCalyxShellIntegrationTests"
    private let trackedNames = ["ZDOTDIR", "CALYX_ZSH_ZDOTDIR", "XDG_DATA_DIRS"]
    private var recordedSets: [String: String] = [:]
    private var reportedErrors: [String] = []

    override func setUp() {
        super.setUp()
        CommandTrackingSettings._testUseSuite(named: settingsSuiteName)
        recordedSets = [:]
        reportedErrors = []
        LaunchEnvironment._setOverrideForTesting("ZDOTDIR", "/Users/alice/.config/zsh")
        LaunchEnvironment._setOverrideForTesting("XDG_DATA_DIRS", "/opt/homebrew/share")
        LaunchEnvironment._setterForTesting = { [unowned self] name, value in
            self.recordedSets[name] = value
        }
        ShellIntegrationActivation._errorReporterForTesting = { [unowned self] message in
            self.reportedErrors.append(message)
        }
    }

    override func tearDown() {
        ShellIntegrationActivation._errorReporterForTesting = nil
        LaunchEnvironment._setterForTesting = nil
        LaunchEnvironment._resetOverridesForTesting()
        CommandTrackingSettings._testTeardownSuite(named: settingsSuiteName)
        super.tearDown()
    }

    private func realTrackedEnv() -> [String: String] {
        var snapshot: [String: String] = [:]
        for name in trackedNames {
            if let value = getenv(name).map({ String(cString: $0) }) { snapshot[name] = value }
        }
        return snapshot
    }

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppDelegatePrepareCalyxShellIntegrationTests-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    private func expectedRelay(for root: URL) -> [String: String] {
        [
            "ZDOTDIR": root.appendingPathComponent("zsh").path,
            "CALYX_ZSH_ZDOTDIR": "/Users/alice/.config/zsh",
            "XDG_DATA_DIRS": "/opt/homebrew/share:" + root.path,
        ]
    }

    private func prepare(root: URL) {
        let appDelegate = AppDelegate()
        appDelegate._shellIntegrationRootForTesting = root
        appDelegate.prepareCalyxShellIntegration()
    }

    func test_trackingEnabled_installsSetsRelayAndCreatesMarker() throws {
        CommandTrackingSettings.trackingEnabled = true
        let root = try makeTempDir()
        let realBefore = realTrackedEnv()

        prepare(root: root)

        XCTAssertTrue(ShellIntegrationInstaller.isInstalled(inDirectory: root))
        XCTAssertEqual(recordedSets, expectedRelay(for: root))
        XCTAssertTrue(ShellIntegrationInstaller.isTrackingMarkerPresent(inDirectory: root))
        XCTAssertEqual(realTrackedEnv(), realBefore, "launch must write through LaunchEnvironment.set only")
    }

    func test_trackingDisabled_stillInstallsAndSetsRelayButRemovesMarker() throws {
        CommandTrackingSettings.trackingEnabled = false
        let root = try makeTempDir()
        _ = try ShellIntegrationInstaller.install(toDirectory: root)
        try ShellIntegrationInstaller.createTrackingMarker(inDirectory: root)

        prepare(root: root)

        XCTAssertTrue(ShellIntegrationInstaller.isInstalled(inDirectory: root))
        XCTAssertEqual(recordedSets, expectedRelay(for: root))
        XCTAssertFalse(ShellIntegrationInstaller.isTrackingMarkerPresent(inDirectory: root))
    }

    func test_installFailure_setsNoVariablesAndReportsError() throws {
        CommandTrackingSettings.trackingEnabled = true
        let parent = try makeTempDir()
        let root = parent.appendingPathComponent("not-a-directory")
        try Data("x".utf8).write(to: root)

        prepare(root: root)

        XCTAssertEqual(recordedSets, [:])
        XCTAssertTrue(
            reportedErrors.contains { $0.localizedCaseInsensitiveContains("install") },
            "the report must name the install failure, got \(reportedErrors)")
    }

    func test_markerCreationFailure_leavesTrackingOffAndReportsError() throws {
        CommandTrackingSettings.trackingEnabled = true
        let root = try makeTempDir()
        _ = try ShellIntegrationInstaller.install(toDirectory: root)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o555],
            ofItemAtPath: ShellIntegrationInstaller.trackingMarkerPath(in: root).deletingLastPathComponent().path
        )
        addTeardownBlock {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: ShellIntegrationInstaller.trackingMarkerPath(in: root).deletingLastPathComponent().path
            )
        }

        prepare(root: root)

        XCTAssertFalse(ShellIntegrationInstaller.isTrackingMarkerPresent(inDirectory: root))
        XCTAssertTrue(
            reportedErrors.contains { $0.contains("create") && $0.contains("marker") },
            "the report must name the marker creation failure, got \(reportedErrors)")
    }
}
