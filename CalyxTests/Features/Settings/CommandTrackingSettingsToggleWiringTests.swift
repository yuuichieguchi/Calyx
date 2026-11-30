import XCTest
import AppKit
@testable import Calyx

@MainActor
final class CommandTrackingSettingsToggleWiringTests: XCTestCase {

    private func agentsPaneView() throws -> NSView {
        let tabViewController = try XCTUnwrap(
            SettingsWindowController.shared.window?.contentViewController as? NSTabViewController,
            "SettingsWindowController's window must host an NSTabViewController as its content"
        )
        let agentsIndex = try XCTUnwrap(
            SettingsPane.allCases.firstIndex(of: .agents),
            "SettingsPane must have a .agents case"
        )
        let tabItem = tabViewController.tabViewItems[agentsIndex]
        return try XCTUnwrap(tabItem.viewController?.view, "The Agents tab item must host a real view controller")
    }

    private func findSwitch(identifier: String, in view: NSView) -> NSSwitch? {
        for subview in view.subviews {
            if let toggleSwitch = subview as? NSSwitch, toggleSwitch.accessibilityIdentifier() == identifier {
                return toggleSwitch
            }
            if let found = findSwitch(identifier: identifier, in: subview) {
                return found
            }
        }
        return nil
    }

    func test_commandTrackingSwitch_existsWithTargetAndActionWired() throws {
        let toggleSwitch = try XCTUnwrap(
            findSwitch(identifier: AccessibilityID.Settings.commandTrackingSwitch, in: try agentsPaneView()),
            "the Agents pane must contain exactly one switch with the commandTrackingSwitch accessibility identifier"
        )

        XCTAssertTrue(
            toggleSwitch.target === SettingsWindowController.shared,
            "the command tracking switch must have SettingsWindowController.shared as its .target"
        )
        XCTAssertEqual(
            toggleSwitch.action, Selector(("commandTrackingDidChange:")),
            "the command tracking switch's .action must be #selector(commandTrackingDidChange:)"
        )
    }

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CommandTrackingSettingsToggleWiringTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func currentEnvValue(_ name: String) -> String? {
        getenv(name).map { String(cString: $0) }
    }

    private let trackedNames = ["ZDOTDIR", "CALYX_ZSH_ZDOTDIR", "XDG_DATA_DIRS"]

    private func trackedEnvSnapshot() -> [String: String] {
        var snapshot: [String: String] = [:]
        for name in trackedNames {
            if let value = currentEnvValue(name) { snapshot[name] = value }
        }
        return snapshot
    }

    private func flipCommandTrackingSwitch(to state: NSControl.StateValue) throws {
        let toggleSwitch = try XCTUnwrap(
            findSwitch(identifier: AccessibilityID.Settings.commandTrackingSwitch, in: try agentsPaneView())
        )
        toggleSwitch.state = state
        _ = SettingsWindowController.shared.perform(Selector(("commandTrackingDidChange:")), with: toggleSwitch)
    }

    func test_commandTrackingDidChange_onInstallsAndCreatesMarker_offDeletesMarker_environmentUnchanged() throws {
        let root = try makeTempDir()
        SettingsWindowController.shared._shellIntegrationRootForTesting = root
        addTeardownBlock { SettingsWindowController.shared._shellIntegrationRootForTesting = nil }
        let before = trackedEnvSnapshot()
        let fullBefore = ProcessInfo.processInfo.environment

        try flipCommandTrackingSwitch(to: .on)

        XCTAssertTrue(ShellIntegrationInstaller.isInstalled(inDirectory: root), "ON must install missing scripts")
        XCTAssertTrue(ShellIntegrationInstaller.isTrackingMarkerPresent(inDirectory: root), "ON must create the marker")
        XCTAssertTrue(CommandTrackingSettings.trackingEnabled)
        XCTAssertEqual(trackedEnvSnapshot(), before, "flipping ON must not change the process environment")
        XCTAssertEqual(ProcessInfo.processInfo.environment, fullBefore)

        try flipCommandTrackingSwitch(to: .off)

        XCTAssertFalse(ShellIntegrationInstaller.isTrackingMarkerPresent(inDirectory: root), "OFF must delete the marker")
        XCTAssertTrue(ShellIntegrationInstaller.isInstalled(inDirectory: root), "OFF keeps the scripts")
        XCTAssertFalse(CommandTrackingSettings.trackingEnabled)
        XCTAssertEqual(trackedEnvSnapshot(), before, "flipping OFF must not change the process environment")
        XCTAssertEqual(ProcessInfo.processInfo.environment, fullBefore)
    }

    func test_commandTrackingDidChange_onWithUnwritableMarkerLocation_leavesMarkerAbsentAndReportsError() throws {
        let root = try makeTempDir()
        _ = try ShellIntegrationInstaller.install(toDirectory: root)
        let markerDirectory = ShellIntegrationInstaller.trackingMarkerPath(in: root).deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: markerDirectory.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: markerDirectory.path) }
        SettingsWindowController.shared._shellIntegrationRootForTesting = root
        addTeardownBlock { SettingsWindowController.shared._shellIntegrationRootForTesting = nil }
        var reportedErrors: [String] = []
        ShellIntegrationActivation._errorReporterForTesting = { reportedErrors.append($0) }
        addTeardownBlock { ShellIntegrationActivation._errorReporterForTesting = nil }

        try flipCommandTrackingSwitch(to: .on)

        XCTAssertFalse(ShellIntegrationInstaller.isTrackingMarkerPresent(inDirectory: root))
        XCTAssertEqual(reportedErrors.count, 1, "\(reportedErrors)")
        XCTAssertTrue(
            reportedErrors.allSatisfy { $0.contains("create") && $0.contains("marker") },
            "the report must name the marker creation failure, got \(reportedErrors)")
    }

    func test_commandTrackingDidChange_off_reinstallsMissingScriptsAndRemovesMarker() throws {
        let root = try makeTempDir()
        _ = try ShellIntegrationInstaller.install(toDirectory: root)
        try ShellIntegrationInstaller.createTrackingMarker(inDirectory: root)
        try FileManager.default.removeItem(at: ShellIntegrationInstaller.calyxZshPath(in: root))
        SettingsWindowController.shared._shellIntegrationRootForTesting = root
        addTeardownBlock { SettingsWindowController.shared._shellIntegrationRootForTesting = nil }
        let before = trackedEnvSnapshot()

        try flipCommandTrackingSwitch(to: .off)

        XCTAssertTrue(ShellIntegrationInstaller.isInstalled(inDirectory: root), "OFF must still restore missing scripts")
        XCTAssertFalse(ShellIntegrationInstaller.isTrackingMarkerPresent(inDirectory: root))
        XCTAssertEqual(trackedEnvSnapshot(), before)
    }

    func test_commandTrackingDidChange_togglingAfterACleanSync_neverWarns() throws {
        let root = try makeTempDir()
        ShellIntegrationActivation._resetSessionStateForTesting()
        var warnings: [String] = []
        ShellIntegrationActivation._warningReporterForTesting = { warnings.append($0) }
        addTeardownBlock {
            ShellIntegrationActivation._warningReporterForTesting = nil
            ShellIntegrationActivation._resetSessionStateForTesting()
        }
        SettingsWindowController.shared._shellIntegrationRootForTesting = root
        addTeardownBlock { SettingsWindowController.shared._shellIntegrationRootForTesting = nil }

        try flipCommandTrackingSwitch(to: .on)
        try flipCommandTrackingSwitch(to: .off)
        try flipCommandTrackingSwitch(to: .on)

        XCTAssertTrue(ShellIntegrationInstaller.isTrackingMarkerPresent(inDirectory: root))
        XCTAssertEqual(warnings, [])
        XCTAssertFalse(ShellIntegrationActivation.hasIntegrationProblem)
    }

    func test_toggleOnOffThenReloadConfig_afterGhosttyAppExists_doesNotCrash() throws {
        let controller = GhosttyAppController.shared
        XCTAssertEqual(controller.readiness, .ready, "the regression needs a live ghostty app to reload against")
        let root = try makeTempDir()
        SettingsWindowController.shared._shellIntegrationRootForTesting = root
        addTeardownBlock { SettingsWindowController.shared._shellIntegrationRootForTesting = nil }
        let before = trackedEnvSnapshot()

        for _ in 0..<3 {
            try flipCommandTrackingSwitch(to: .on)
            controller.reloadConfig()
            try flipCommandTrackingSwitch(to: .off)
            controller.reloadConfig()
        }

        XCTAssertEqual(trackedEnvSnapshot(), before)
        XCTAssertEqual(controller.readiness, .ready)
    }

    private let settingsSuiteName = "com.calyx.tests.CommandTrackingSettingsToggleWiringTests"

    override func setUp() {
        super.setUp()
        CommandTrackingSettings._testUseSuite(named: settingsSuiteName)
    }

    override func tearDown() {
        CommandTrackingSettings._testTeardownSuite(named: settingsSuiteName)
        super.tearDown()
    }

    func test_sessionToggleInitialState_commandTracking_readsCommandTrackingSettings() {
        CommandTrackingSettings.trackingEnabled = false
        XCTAssertFalse(
            SettingsWindowController.sessionToggleInitialState(for: .commandTracking),
            "commandTracking's initial state must read CommandTrackingSettings.trackingEnabled, not SessionSettings"
        )

        CommandTrackingSettings.trackingEnabled = true
        XCTAssertTrue(
            SettingsWindowController.sessionToggleInitialState(for: .commandTracking),
            "the mapping must read the setting LIVE, not cache a stale value from an earlier read"
        )
    }
}
