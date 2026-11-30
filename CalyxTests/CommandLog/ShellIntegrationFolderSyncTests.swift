import XCTest
@testable import Calyx

@MainActor
final class ShellIntegrationFolderSyncTests: XCTestCase {

    private var reportedErrors: [String] = []
    private var reportedWarnings: [String] = []
    private var lockedDirectories: [URL] = []
    private var watchers: [ShellIntegrationFolderWatcher] = []

    override func setUp() {
        super.setUp()
        reportedErrors = []
        reportedWarnings = []
        lockedDirectories = []
        ShellIntegrationActivation._resetSessionStateForTesting()
        ShellIntegrationActivation._errorReporterForTesting = { [unowned self] in self.reportedErrors.append($0) }
        ShellIntegrationActivation._warningReporterForTesting = { [unowned self] in self.reportedWarnings.append($0) }
    }

    override func tearDown() {
        watchers.forEach { $0.stop() }
        watchers = []
        for directory in lockedDirectories {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        }
        lockedDirectories = []
        ShellIntegrationActivation._errorReporterForTesting = nil
        ShellIntegrationActivation._warningReporterForTesting = nil
        ShellIntegrationActivation._resetSessionStateForTesting()
        super.tearDown()
    }

    private func makeRoot() throws -> URL {
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShellIntegrationFolderSyncTests-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: parent) }
        return parent.appendingPathComponent("shell-integration")
    }

    private func lock(_ directory: URL) throws {
        lockedDirectories.append(directory)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
    }

    private func zshDirectory(_ root: URL) -> URL { root.appendingPathComponent("zsh") }

    private func fishVendorDirectory(_ root: URL) -> URL {
        ShellIntegrationInstaller.fishIntegrationPath(in: root).deletingLastPathComponent()
    }

    private func markerPresent(_ root: URL) -> Bool {
        ShellIntegrationInstaller.isTrackingMarkerPresent(inDirectory: root)
    }

    private func installed(_ root: URL) -> Bool {
        ShellIntegrationInstaller.isInstalled(inDirectory: root)
    }

    private func pristine(_ root: URL, marker: Bool) throws {
        _ = try ShellIntegrationInstaller.install(toDirectory: root)
        if marker {
            try ShellIntegrationInstaller.createTrackingMarker(inDirectory: root)
        } else {
            try ShellIntegrationInstaller.removeTrackingMarker(inDirectory: root)
        }
    }


    private enum Outcome: CaseIterable, CustomStringConvertible {
        case allSucceed, installFails, markerCreateFails, markerRemoveFails

        var description: String {
            switch self {
            case .allSucceed: return "all writes succeed"
            case .installFails: return "install fails"
            case .markerCreateFails: return "marker create fails"
            case .markerRemoveFails: return "marker remove fails"
            }
        }
    }

    private enum Phase: CaseIterable, CustomStringConvertible {
        case firstSync, laterSync
        var description: String { self == .firstSync ? "first sync" : "later sync" }
    }

    private struct Case: CustomStringConvertible {
        let setting: Bool
        let scriptsMissing: Bool
        let markerPresent: Bool
        let outcome: Outcome
        let phase: Phase

        var description: String {
            "[setting \(setting ? "On" : "Off"), scripts \(scriptsMissing ? "missing" : "present"), marker \(markerPresent ? "present" : "absent"), \(outcome), \(phase)]"
        }

        var isPossible: Bool {
            switch outcome {
            case .allSucceed: return true
            case .installFails: return scriptsMissing
            case .markerCreateFails: return setting && !markerPresent
            case .markerRemoveFails: return !setting && markerPresent
            }
        }

        var driftObserved: Bool { scriptsMissing || markerPresent != setting }
    }

    private static var allCases: [Case] {
        var cases: [Case] = []
        for setting in [true, false] {
            for scriptsMissing in [false, true] {
                for markerPresent in [true, false] {
                    for outcome in Outcome.allCases {
                        for phase in Phase.allCases {
                            let candidate = Case(setting: setting, scriptsMissing: scriptsMissing, markerPresent: markerPresent, outcome: outcome, phase: phase)
                            if candidate.isPossible { cases.append(candidate) }
                        }
                    }
                }
            }
        }
        return cases
    }

    private func arrange(_ testCase: Case, root: URL) throws {
        try pristine(root, marker: testCase.markerPresent)
        if testCase.scriptsMissing {
            switch testCase.outcome {
            case .allSucceed:
                try FileManager.default.removeItem(at: ShellIntegrationInstaller.calyxZshPath(in: root))
            case .installFails, .markerCreateFails, .markerRemoveFails:
                try FileManager.default.removeItem(at: ShellIntegrationInstaller.fishIntegrationPath(in: root))
            }
        }
        switch testCase.outcome {
        case .allSucceed:
            break
        case .installFails:
            try lock(fishVendorDirectory(root))
        case .markerCreateFails, .markerRemoveFails:
            try lock(zshDirectory(root))
        }
    }

    private func run(_ testCase: Case) throws {
        ShellIntegrationActivation._resetSessionStateForTesting()
        reportedErrors = []
        reportedWarnings = []
        let root = try makeRoot()

        if testCase.phase == .laterSync {
            try pristine(root, marker: testCase.setting)
            ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: testCase.setting)
            XCTAssertEqual(reportedErrors, [], "\(testCase) precondition: the earlier sync succeeded")
            XCTAssertEqual(reportedWarnings, [], "\(testCase) precondition: the earlier sync found no drift")
            XCTAssertFalse(ShellIntegrationActivation.hasIntegrationProblem, "\(testCase) precondition")
        }
        try arrange(testCase, root: root)

        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: testCase.setting)

        let expectInstalled = testCase.outcome != .installFails
        XCTAssertEqual(installed(root), expectInstalled, "\(testCase) scripts")
        if expectInstalled {
            XCTAssertEqual(
                try String(contentsOf: ShellIntegrationInstaller.calyxZshPath(in: root), encoding: .utf8),
                ShellIntegrationInstaller.calyxZshBody, "\(testCase) calyx.zsh body")
        }
        let markerWriteFails = testCase.outcome == .markerCreateFails || testCase.outcome == .markerRemoveFails
        XCTAssertEqual(markerPresent(root), markerWriteFails ? testCase.markerPresent : testCase.setting, "\(testCase) marker")

        switch testCase.outcome {
        case .allSucceed:
            XCTAssertEqual(reportedErrors, [], "\(testCase) errors")
        case .installFails:
            XCTAssertEqual(reportedErrors.count, 1, "\(testCase) errors: \(reportedErrors)")
            XCTAssertTrue(reportedErrors.allSatisfy { $0.localizedCaseInsensitiveContains("install") }, "\(testCase) errors: \(reportedErrors)")
        case .markerCreateFails:
            XCTAssertEqual(reportedErrors.count, 1, "\(testCase) errors: \(reportedErrors)")
            XCTAssertTrue(reportedErrors.allSatisfy { $0.contains("create") && $0.contains("marker") }, "\(testCase) errors: \(reportedErrors)")
        case .markerRemoveFails:
            XCTAssertEqual(reportedErrors.count, 1, "\(testCase) errors: \(reportedErrors)")
            XCTAssertTrue(reportedErrors.allSatisfy { $0.contains("remove") && $0.contains("marker") }, "\(testCase) errors: \(reportedErrors)")
        }

        let expectWarning = testCase.phase == .laterSync && testCase.driftObserved
        XCTAssertEqual(reportedWarnings.count, expectWarning ? 1 : 0, "\(testCase) warnings: \(reportedWarnings)")
        XCTAssertEqual(ShellIntegrationActivation.hasIntegrationProblem, expectWarning, "\(testCase) problem flag")
    }

    func test_syncFolder_everyCombination_folderErrorsWarningAndFlag() throws {
        let cases = Self.allCases
        XCTAssertEqual(cases.count, 32)
        for testCase in cases {
            try run(testCase)
            for directory in lockedDirectories {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
            }
            lockedDirectories = []
        }
    }


    func test_syncFolder_driftAfterAFailedSync_doesNotWarn() throws {
        let root = try makeRoot()
        try pristine(root, marker: false)
        try lock(zshDirectory(root))
        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: true)
        XCTAssertEqual(reportedErrors.count, 1, "precondition: the marker could not be created")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: zshDirectory(root).path)
        try FileManager.default.removeItem(at: ShellIntegrationInstaller.zshenvPath(in: root))

        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: true)

        XCTAssertTrue(installed(root))
        XCTAssertTrue(markerPresent(root))
        XCTAssertEqual(reportedWarnings, [])
        XCTAssertFalse(ShellIntegrationActivation.hasIntegrationProblem)
    }

    func test_syncFolder_settingChangedSinceTheLastSync_isNotExternalDrift() throws {
        let root = try makeRoot()
        try pristine(root, marker: true)
        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: true)

        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: false)
        XCTAssertFalse(markerPresent(root))
        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: true)
        XCTAssertTrue(markerPresent(root))

        XCTAssertEqual(reportedWarnings, [])
        XCTAssertEqual(reportedErrors, [])
        XCTAssertFalse(ShellIntegrationActivation.hasIntegrationProblem)
    }

    func test_syncFolder_markerDeletedOutsideAfterOnSync_thenToggledOff_warns() throws {
        let root = try makeRoot()
        try pristine(root, marker: true)
        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: true)
        XCTAssertEqual(reportedWarnings, [], "precondition: the first sync is clean")
        try ShellIntegrationInstaller.removeTrackingMarker(inDirectory: root)

        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: false)

        XCTAssertFalse(markerPresent(root))
        XCTAssertEqual(reportedWarnings.count, 1, "\(reportedWarnings)")
        XCTAssertEqual(reportedErrors, [])
        XCTAssertTrue(ShellIntegrationActivation.hasIntegrationProblem)
    }

    func test_syncFolder_markerCreatedOutsideAfterOffSync_thenToggledOn_warns() throws {
        let root = try makeRoot()
        try pristine(root, marker: false)
        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: false)
        XCTAssertEqual(reportedWarnings, [], "precondition: the first sync is clean")
        try ShellIntegrationInstaller.createTrackingMarker(inDirectory: root)

        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: true)

        XCTAssertTrue(markerPresent(root))
        XCTAssertEqual(reportedWarnings.count, 1, "\(reportedWarnings)")
        XCTAssertEqual(reportedErrors, [])
        XCTAssertTrue(ShellIntegrationActivation.hasIntegrationProblem)
    }

    func test_syncFolder_toggledOffWithNoOutsideChange_doesNotWarn() throws {
        let root = try makeRoot()
        try pristine(root, marker: true)
        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: true)

        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: false)

        XCTAssertFalse(markerPresent(root))
        XCTAssertEqual(reportedWarnings, [])
        XCTAssertEqual(reportedErrors, [])
        XCTAssertFalse(ShellIntegrationActivation.hasIntegrationProblem)
    }

    func test_problemFlag_isNeverClearedByALaterCleanSync() throws {
        let root = try makeRoot()
        try pristine(root, marker: true)
        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: true)
        try ShellIntegrationInstaller.removeTrackingMarker(inDirectory: root)
        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: true)
        XCTAssertTrue(ShellIntegrationActivation.hasIntegrationProblem, "precondition: external drift was seen")

        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: true)
        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: false)

        XCTAssertTrue(ShellIntegrationActivation.hasIntegrationProblem)
        XCTAssertEqual(reportedWarnings.count, 1)
    }


    private let launchSettingsSuite = "com.calyx.tests.ShellIntegrationFolderSyncTests.launch"

    private func withLaunchSeams(zdotdir: String?, xdgDataDirs: String?, _ body: () throws -> Void) rethrows {
        let originalValues = CalyxShellIntegrationEnvironment.originalLaunchValues
        LaunchEnvironment._setOverrideForTesting("ZDOTDIR", zdotdir)
        LaunchEnvironment._setOverrideForTesting("XDG_DATA_DIRS", xdgDataDirs)
        LaunchEnvironment._setOverrideForTesting("CALYX_ZSH_ZDOTDIR", nil)
        let box = RecordedSets()
        LaunchEnvironment._setterForTesting = { name, value in box.values[name] = value }
        defer {
            LaunchEnvironment._setterForTesting = nil
            LaunchEnvironment._resetOverridesForTesting()
            CalyxShellIntegrationEnvironment.originalLaunchValues = originalValues
        }
        try body()
    }

    private final class RecordedSets: @unchecked Sendable {
        var values: [String: String] = [:]
    }

    func test_launch_firstSyncNeverWarns_andRepairsTheMarker() throws {
        let root = try makeRoot()
        try pristine(root, marker: false)
        withLaunchSeams(zdotdir: nil, xdgDataDirs: nil) {
            ShellIntegrationActivation.prepareAtLaunch(root: root, trackingEnabled: true)
        }

        XCTAssertTrue(markerPresent(root))
        XCTAssertEqual(reportedWarnings, [])
        XCTAssertFalse(ShellIntegrationActivation.hasIntegrationProblem)
    }

    func test_launch_thenExternalMarkerDeletion_warnsAtTheNextSync() throws {
        let root = try makeRoot()
        withLaunchSeams(zdotdir: nil, xdgDataDirs: nil) {
            ShellIntegrationActivation.prepareAtLaunch(root: root, trackingEnabled: true)
        }
        XCTAssertTrue(markerPresent(root), "precondition")
        try ShellIntegrationInstaller.removeTrackingMarker(inDirectory: root)

        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: true)

        XCTAssertTrue(markerPresent(root))
        XCTAssertEqual(reportedWarnings.count, 1)
        XCTAssertTrue(ShellIntegrationActivation.hasIntegrationProblem)
    }

    func test_launchInstallFailure_setsNoRelay_reportsIt_andSetsThePersistentProblemFlag() throws {
        let root = try makeRoot()
        try FileManager.default.createDirectory(at: root.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not a directory".utf8).write(to: root)
        let box = RecordedSets()
        LaunchEnvironment._setterForTesting = { name, value in box.values[name] = value }
        let originalValues = CalyxShellIntegrationEnvironment.originalLaunchValues
        defer {
            LaunchEnvironment._setterForTesting = nil
            CalyxShellIntegrationEnvironment.originalLaunchValues = originalValues
        }

        ShellIntegrationActivation.prepareAtLaunch(root: root, trackingEnabled: true)

        XCTAssertEqual(box.values, [:])
        XCTAssertFalse(reportedErrors.isEmpty)
        XCTAssertTrue(reportedErrors.contains { $0.localizedCaseInsensitiveContains("install") }, "\(reportedErrors)")
        XCTAssertTrue(ShellIntegrationActivation.hasIntegrationProblem)

        try FileManager.default.removeItem(at: root)
        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: true)
        XCTAssertTrue(installed(root))
        XCTAssertTrue(ShellIntegrationActivation.hasIntegrationProblem, "only a relaunch can clear a failed launch install")
    }

    func test_launch_recordsTheOriginalLaunchValuesBeforeTheRelayIsSet() throws {
        let root = try makeRoot()
        let originalValues = CalyxShellIntegrationEnvironment.originalLaunchValues
        defer { CalyxShellIntegrationEnvironment.originalLaunchValues = originalValues }
        LaunchEnvironment._setOverrideForTesting("ZDOTDIR", "/Users/alice/.config/zsh")
        LaunchEnvironment._setOverrideForTesting("XDG_DATA_DIRS", nil)
        let box = RecordedSets()
        LaunchEnvironment._setterForTesting = { name, value in
            box.values[name] = value
            LaunchEnvironment._setOverrideForTesting(name, value)
        }
        defer {
            LaunchEnvironment._setterForTesting = nil
            LaunchEnvironment._resetOverridesForTesting()
        }

        ShellIntegrationActivation.prepareAtLaunch(root: root, trackingEnabled: false)

        XCTAssertEqual(box.values["ZDOTDIR"], root.appendingPathComponent("zsh").path, "precondition: the relay was set")
        XCTAssertEqual(
            CalyxShellIntegrationEnvironment.originalLaunchValues,
            CalyxShellIntegrationEnvironment.OriginalLaunchValues(zdotdir: "/Users/alice/.config/zsh", xdgDataDirs: nil))
    }

    private func prepareAtLaunchRecording(
        root: URL, zdotdir: String?, calyxZshZdotdir: String?, xdgDataDirs: String?
    ) -> (originals: CalyxShellIntegrationEnvironment.OriginalLaunchValues, relay: [String: String]) {
        let savedValues = CalyxShellIntegrationEnvironment.originalLaunchValues
        LaunchEnvironment._setOverrideForTesting("ZDOTDIR", zdotdir)
        LaunchEnvironment._setOverrideForTesting("CALYX_ZSH_ZDOTDIR", calyxZshZdotdir)
        LaunchEnvironment._setOverrideForTesting("XDG_DATA_DIRS", xdgDataDirs)
        let box = RecordedSets()
        LaunchEnvironment._setterForTesting = { name, value in box.values[name] = value }
        defer {
            LaunchEnvironment._setterForTesting = nil
            LaunchEnvironment._resetOverridesForTesting()
            CalyxShellIntegrationEnvironment.originalLaunchValues = savedValues
        }
        ShellIntegrationActivation.prepareAtLaunch(root: root, trackingEnabled: false)
        return (CalyxShellIntegrationEnvironment.originalLaunchValues, box.values)
    }

    func test_launchFromAPaneThatKeptTheRelay_recordsTheUsersOriginalValues() throws {
        let root = try makeRoot()
        let zsh = root.appendingPathComponent("zsh").path

        let result = prepareAtLaunchRecording(
            root: root,
            zdotdir: zsh,
            calyxZshZdotdir: "/Users/alice/.config/zsh",
            xdgDataDirs: "\(root.path):/usr/local/share:/usr/share"
        )

        XCTAssertEqual(
            result.originals,
            CalyxShellIntegrationEnvironment.OriginalLaunchValues(zdotdir: "/Users/alice/.config/zsh", xdgDataDirs: "/usr/local/share:/usr/share"))
        XCTAssertEqual(result.relay, [
            "ZDOTDIR": zsh,
            "CALYX_ZSH_ZDOTDIR": "/Users/alice/.config/zsh",
            "XDG_DATA_DIRS": "/usr/local/share:/usr/share:\(root.path)",
        ])
    }

    func test_launchFromAPaneThatKeptTheRelay_withNoSavedZdotdir_recordsZdotdirAsUnset() throws {
        let root = try makeRoot()
        let zsh = root.appendingPathComponent("zsh").path

        let result = prepareAtLaunchRecording(root: root, zdotdir: zsh, calyxZshZdotdir: nil, xdgDataDirs: root.path)

        XCTAssertEqual(result.originals, CalyxShellIntegrationEnvironment.OriginalLaunchValues(zdotdir: nil, xdgDataDirs: nil))
        XCTAssertEqual(result.relay, [
            "ZDOTDIR": zsh,
            "XDG_DATA_DIRS": "\(root.path):/usr/local/share:/usr/share",
        ])
    }


    private let watcherTimeout: TimeInterval = 5
    private let quietPeriod: TimeInterval = 1.5

    private func waitUntil(_ description: String, _ condition: @escaping @MainActor () -> Bool) {
        let expectation = XCTestExpectation(description: description)
        let poll = Timer(timeInterval: 0.05, repeats: true) { timer in
            let satisfied = MainActor.assumeIsolated { condition() }
            if satisfied {
                expectation.fulfill()
                timer.invalidate()
            }
        }
        RunLoop.main.add(poll, forMode: .common)
        wait(for: [expectation], timeout: watcherTimeout)
        poll.invalidate()
    }

    private func spinRunLoop(for interval: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(interval))
    }

    private func startWatcher(root: URL, setting: Bool) -> ShellIntegrationFolderWatcher {
        let watcher = ShellIntegrationFolderWatcher(root: root, trackingEnabled: { setting })
        watcher.start()
        watchers.append(watcher)
        return watcher
    }

    func test_watcher_repairsAnExternallyDeletedMarker_thenStaysQuiet() throws {
        let root = try makeRoot()
        try pristine(root, marker: true)
        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: true)
        let watcher = startWatcher(root: root, setting: true)
        spinRunLoop(for: 0.3)
        XCTAssertEqual(watcher.syncCount, 0, "a folder without drift must never be synced")

        try ShellIntegrationInstaller.removeTrackingMarker(inDirectory: root)
        waitUntil("the watcher recreates the marker") { self.markerPresent(root) }

        let countAfterRepair = watcher.syncCount
        XCTAssertGreaterThanOrEqual(countAfterRepair, 1)
        spinRunLoop(for: quietPeriod)
        XCTAssertEqual(watcher.syncCount, countAfterRepair, "Calyx's own repair must not trigger another sync")
        XCTAssertLessThanOrEqual(countAfterRepair, 2)
        XCTAssertEqual(reportedWarnings.count, 1, "an external deletion is reported once")
    }

    func test_watcher_removesAnExternallyCreatedMarker_whenTheSettingIsOff() throws {
        let root = try makeRoot()
        try pristine(root, marker: false)
        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: false)
        let watcher = startWatcher(root: root, setting: false)
        spinRunLoop(for: 0.3)

        try ShellIntegrationInstaller.createTrackingMarker(inDirectory: root)
        waitUntil("the watcher removes the marker") { !self.markerPresent(root) }

        let countAfterRepair = watcher.syncCount
        spinRunLoop(for: quietPeriod)
        XCTAssertEqual(watcher.syncCount, countAfterRepair)
    }

    func test_watcher_reinstallsAnExternallyDeletedScript() throws {
        let root = try makeRoot()
        try pristine(root, marker: true)
        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: true)
        let watcher = startWatcher(root: root, setting: true)
        spinRunLoop(for: 0.3)

        try FileManager.default.removeItem(at: ShellIntegrationInstaller.fishIntegrationPath(in: root))
        waitUntil("the watcher reinstalls the fish script") { self.installed(root) }

        let countAfterRepair = watcher.syncCount
        spinRunLoop(for: quietPeriod)
        XCTAssertEqual(watcher.syncCount, countAfterRepair)
    }

    func test_watcher_keepsWorkingAfterTheWatchedRootIsDeletedAndRecreated() throws {
        let root = try makeRoot()
        try pristine(root, marker: true)
        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: true)
        let watcher = startWatcher(root: root, setting: true)
        spinRunLoop(for: 0.3)

        try FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        waitUntil("the watcher rebuilds the recreated root") { self.installed(root) && self.markerPresent(root) }

        spinRunLoop(for: 0.5)
        try ShellIntegrationInstaller.removeTrackingMarker(inDirectory: root)
        waitUntil("the watcher still repairs the recreated root") { self.markerPresent(root) }

        let countAfterRepair = watcher.syncCount
        spinRunLoop(for: quietPeriod)
        XCTAssertEqual(watcher.syncCount, countAfterRepair)
    }

    func test_watcher_stopped_noLongerRepairs() throws {
        let root = try makeRoot()
        try pristine(root, marker: true)
        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: true)
        let watcher = startWatcher(root: root, setting: true)
        spinRunLoop(for: 0.3)
        watcher.stop()

        try ShellIntegrationInstaller.removeTrackingMarker(inDirectory: root)
        spinRunLoop(for: quietPeriod)

        XCTAssertFalse(markerPresent(root))
        XCTAssertEqual(watcher.syncCount, 0)
    }
}
