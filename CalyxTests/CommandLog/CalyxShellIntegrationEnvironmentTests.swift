import XCTest
import AppKit
import GhosttyKit
@testable import Calyx

final class CalyxShellIntegrationEnvironmentTests: XCTestCase {

    private let root = URL(fileURLWithPath: "/opt/calyx-fixture/shell-integration")
    private let zshDirectory = "/opt/calyx-fixture/shell-integration/zsh"

    private func relay(launchZdotdir: String?, launchXdgDataDirs: String?) -> [String: String] {
        CalyxShellIntegrationEnvironment.relayVariables(
            rootDirectory: root,
            launchZdotdir: launchZdotdir,
            launchXdgDataDirs: launchXdgDataDirs
        )
    }

    func test_bothUnset_pointsZdotdirAtZshDirAndInitializesXdgWithFishDefaults() {
        XCTAssertEqual(
            relay(launchZdotdir: nil, launchXdgDataDirs: nil),
            [
                "ZDOTDIR": zshDirectory,
                "XDG_DATA_DIRS": "/opt/calyx-fixture/shell-integration:/usr/local/share:/usr/share",
            ]
        )
    }

    func test_zdotdirSet_savesOriginalIntoCalyxZshZdotdir() {
        XCTAssertEqual(
            relay(launchZdotdir: "/Users/alice/.config/zsh", launchXdgDataDirs: nil),
            [
                "ZDOTDIR": zshDirectory,
                "CALYX_ZSH_ZDOTDIR": "/Users/alice/.config/zsh",
                "XDG_DATA_DIRS": "/opt/calyx-fixture/shell-integration:/usr/local/share:/usr/share",
            ]
        )
    }

    func test_zdotdirSetToEmpty_countsAsSetAndIsSavedAsEmpty() {
        let result = relay(launchZdotdir: "", launchXdgDataDirs: nil)
        XCTAssertEqual(result["CALYX_ZSH_ZDOTDIR"], "")
        XCTAssertEqual(result["ZDOTDIR"], zshDirectory)
    }

    func test_zdotdirAlreadyOurZshDir_doesNotSaveItAsTheOriginal() {
        let result = relay(launchZdotdir: zshDirectory, launchXdgDataDirs: nil)
        XCTAssertNil(result["CALYX_ZSH_ZDOTDIR"])
        XCTAssertEqual(result["ZDOTDIR"], zshDirectory)
    }

    func test_xdgDataDirsSet_appendsRoot() {
        XCTAssertEqual(
            relay(launchZdotdir: nil, launchXdgDataDirs: "/opt/homebrew/share")["XDG_DATA_DIRS"],
            "/opt/homebrew/share:/opt/calyx-fixture/shell-integration"
        )
    }

    func test_xdgDataDirsSetToEmpty_appendsRootAfterEmptyEntry() {
        XCTAssertEqual(
            relay(launchZdotdir: nil, launchXdgDataDirs: "")["XDG_DATA_DIRS"],
            ":/opt/calyx-fixture/shell-integration"
        )
    }

    func test_xdgDataDirsAlreadyContainsRootAsExactEntry_effectiveValueUnchanged() {
        let launch = "/opt/homebrew/share:/opt/calyx-fixture/shell-integration:/usr/share"
        let result = relay(launchZdotdir: nil, launchXdgDataDirs: launch)
        XCTAssertEqual(result["XDG_DATA_DIRS"] ?? launch, launch)
        XCTAssertEqual(result["ZDOTDIR"], zshDirectory)
    }

    func test_xdgDataDirsContainsRootOnlyAsSubstring_stillAppendsRoot() {
        XCTAssertEqual(
            relay(launchZdotdir: nil, launchXdgDataDirs: "/opt/calyx-fixture/shell-integration-old")["XDG_DATA_DIRS"],
            "/opt/calyx-fixture/shell-integration-old:/opt/calyx-fixture/shell-integration"
        )
    }

    private func originals(zdotdir: String?, calyxZshZdotdir: String?, xdgDataDirs: String?) -> CalyxShellIntegrationEnvironment.OriginalLaunchValues {
        CalyxShellIntegrationEnvironment.originalLaunchValues(
            rootDirectory: root,
            launchZdotdir: zdotdir,
            launchCalyxZshZdotdir: calyxZshZdotdir,
            launchXdgDataDirs: xdgDataDirs
        )
    }

    private struct ZdotdirCase {
        let name: String
        let zdotdir: String?
        let calyxZshZdotdir: String?
        let expected: String?
    }

    private struct XdgCase {
        let name: String
        let launch: String?
        let expected: String?
    }

    private var zdotdirCases: [ZdotdirCase] {
        [
            ZdotdirCase(name: "ZDOTDIR unset, CALYX_ZSH_ZDOTDIR unset", zdotdir: nil, calyxZshZdotdir: nil, expected: nil),
            ZdotdirCase(name: "ZDOTDIR unset, CALYX_ZSH_ZDOTDIR set", zdotdir: nil, calyxZshZdotdir: "/Users/alice/.config/zsh", expected: nil),
            ZdotdirCase(name: "ZDOTDIR user value, CALYX_ZSH_ZDOTDIR unset", zdotdir: "/Users/alice/zdot", calyxZshZdotdir: nil, expected: "/Users/alice/zdot"),
            ZdotdirCase(name: "ZDOTDIR user value, CALYX_ZSH_ZDOTDIR set", zdotdir: "/Users/alice/zdot", calyxZshZdotdir: "/Users/alice/.config/zsh", expected: "/Users/alice/zdot"),
            ZdotdirCase(name: "ZDOTDIR is root/zsh, CALYX_ZSH_ZDOTDIR unset", zdotdir: zshDirectory, calyxZshZdotdir: nil, expected: nil),
            ZdotdirCase(name: "ZDOTDIR is root/zsh, CALYX_ZSH_ZDOTDIR set", zdotdir: zshDirectory, calyxZshZdotdir: "/Users/alice/.config/zsh", expected: "/Users/alice/.config/zsh"),
        ]
    }

    private var xdgCases: [XdgCase] {
        [
            XdgCase(name: "XDG unset", launch: nil, expected: nil),
            XdgCase(name: "XDG without root", launch: "/opt/homebrew/share:/opt/calyx-fixture/shell-integration-old:/usr/share",
                    expected: "/opt/homebrew/share:/opt/calyx-fixture/shell-integration-old:/usr/share"),
            XdgCase(name: "XDG with root first", launch: "/opt/calyx-fixture/shell-integration:/usr/local/share:/usr/share",
                    expected: "/usr/local/share:/usr/share"),
            XdgCase(name: "XDG with root in the middle", launch: "/opt/homebrew/share:/opt/calyx-fixture/shell-integration:/usr/share",
                    expected: "/opt/homebrew/share:/usr/share"),
            XdgCase(name: "XDG with root last", launch: "/opt/homebrew/share:/usr/share:/opt/calyx-fixture/shell-integration",
                    expected: "/opt/homebrew/share:/usr/share"),
            XdgCase(name: "XDG only root", launch: "/opt/calyx-fixture/shell-integration", expected: nil),
            XdgCase(name: "XDG with root twice", launch: "/opt/calyx-fixture/shell-integration:/usr/share:/opt/calyx-fixture/shell-integration",
                    expected: "/usr/share"),
        ]
    }

    func test_originalLaunchValues_everyZdotdirAndXdgCombination() {
        XCTAssertEqual(zdotdirCases.count * xdgCases.count, 42)
        for zdotdirCase in zdotdirCases {
            for xdgCase in xdgCases {
                XCTAssertEqual(
                    originals(zdotdir: zdotdirCase.zdotdir, calyxZshZdotdir: zdotdirCase.calyxZshZdotdir, xdgDataDirs: xdgCase.launch),
                    CalyxShellIntegrationEnvironment.OriginalLaunchValues(zdotdir: zdotdirCase.expected, xdgDataDirs: xdgCase.expected),
                    "[\(zdotdirCase.name), \(xdgCase.name)]"
                )
            }
        }
    }

    func test_originalLaunchValues_launchedFromABashPaneInsideCalyx_recoversTheUsersValues() {
        XCTAssertEqual(
            originals(
                zdotdir: zshDirectory,
                calyxZshZdotdir: "/Users/alice/.config/zsh",
                xdgDataDirs: "/opt/calyx-fixture/shell-integration:/usr/local/share:/usr/share"
            ),
            CalyxShellIntegrationEnvironment.OriginalLaunchValues(zdotdir: "/Users/alice/.config/zsh", xdgDataDirs: "/usr/local/share:/usr/share")
        )
    }
}

@MainActor
final class NewPaneShellIntegrationReinstallTests: XCTestCase {

    private let dummyApp: ghostty_app_t = UnsafeMutableRawPointer(bitPattern: 1)!
    private var originalSurfaceNew: ((ghostty_app_t, UnsafePointer<ghostty_surface_config_s>) -> ghostty_surface_t?)!

    private let settingsSuiteName = "com.calyx.tests.NewPaneShellIntegrationReinstallTests"

    override func setUp() {
        super.setUp()
        CommandTrackingSettings._testUseSuite(named: settingsSuiteName)
        ShellIntegrationActivation._resetSessionStateForTesting()
        originalSurfaceNew = GhosttySurfaceController.surfaceNewFunction
        GhosttySurfaceController.surfaceNewFunction = { _, _ in nil }
    }

    override func tearDown() {
        GhosttySurfaceController.surfaceNewFunction = originalSurfaceNew
        ShellIntegrationActivation._installRootOverrideForTesting = nil
        ShellIntegrationActivation._warningReporterForTesting = nil
        ShellIntegrationActivation._resetSessionStateForTesting()
        CommandTrackingSettings._testTeardownSuite(named: settingsSuiteName)
        super.tearDown()
    }

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("NewPaneShellIntegrationReinstallTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func createPane() {
        let controller = GhosttySurfaceController(app: dummyApp, baseConfig: ghostty_surface_config_s(), view: SurfaceView(frame: .zero))
        XCTAssertNil(controller, "the stubbed surfaceNew returns nil, so no surface may be created")
    }

    func test_newPane_reinstallsDeletedScripts() throws {
        let root = try makeTempDir()
        ShellIntegrationActivation._installRootOverrideForTesting = root
        _ = try ShellIntegrationInstaller.install(toDirectory: root)
        try FileManager.default.removeItem(at: ShellIntegrationInstaller.calyxZshPath(in: root))
        XCTAssertFalse(ShellIntegrationInstaller.isInstalled(inDirectory: root))

        createPane()

        XCTAssertTrue(ShellIntegrationInstaller.isInstalled(inDirectory: root))
        XCTAssertEqual(
            try String(contentsOf: ShellIntegrationInstaller.calyxZshPath(in: root), encoding: .utf8),
            ShellIntegrationInstaller.calyxZshBody
        )
    }

    func test_newPane_settingOn_createsTheMissingMarker() throws {
        let root = try makeTempDir()
        ShellIntegrationActivation._installRootOverrideForTesting = root
        CommandTrackingSettings.trackingEnabled = true

        createPane()

        XCTAssertTrue(ShellIntegrationInstaller.isInstalled(inDirectory: root))
        XCTAssertTrue(ShellIntegrationInstaller.isTrackingMarkerPresent(inDirectory: root))
    }

    func test_newPane_settingOff_removesAStrayMarker() throws {
        let root = try makeTempDir()
        ShellIntegrationActivation._installRootOverrideForTesting = root
        CommandTrackingSettings.trackingEnabled = false
        _ = try ShellIntegrationInstaller.install(toDirectory: root)
        try ShellIntegrationInstaller.createTrackingMarker(inDirectory: root)

        createPane()

        XCTAssertTrue(ShellIntegrationInstaller.isInstalled(inDirectory: root))
        XCTAssertFalse(ShellIntegrationInstaller.isTrackingMarkerPresent(inDirectory: root))
    }

    func test_newPane_afterACleanSync_warnsAboutExternalDrift() throws {
        let root = try makeTempDir()
        ShellIntegrationActivation._installRootOverrideForTesting = root
        CommandTrackingSettings.trackingEnabled = true
        var warnings: [String] = []
        ShellIntegrationActivation._warningReporterForTesting = { warnings.append($0) }
        createPane()
        XCTAssertEqual(warnings, [], "precondition: the first sync never warns")
        try ShellIntegrationInstaller.removeTrackingMarker(inDirectory: root)

        createPane()

        XCTAssertTrue(ShellIntegrationInstaller.isTrackingMarkerPresent(inDirectory: root))
        XCTAssertEqual(warnings.count, 1)
        XCTAssertTrue(ShellIntegrationActivation.hasIntegrationProblem)
    }
}

final class CalyxTestsNeverMutateProcessEnvironmentTests: XCTestCase {

    func test_noTestSourceCallsSetenvUnsetenvOrPutenv() throws {
        let testsRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let forbidden = ["set", "unset", "put"].map { $0 + "env(" }
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: testsRoot, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        var scannedFiles = 0
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            scannedFiles += 1
            let source = try String(contentsOf: url, encoding: .utf8)
            for (index, line) in source.components(separatedBy: "\n").enumerated() {
                let code = line.trimmingCharacters(in: .whitespaces)
                guard !code.hasPrefix("//") else { continue }
                for call in forbidden where code.range(of: "\\b" + NSRegularExpression.escapedPattern(for: call), options: .regularExpression) != nil {
                    offenders.append("\(url.lastPathComponent):\(index + 1)")
                }
            }
        }
        XCTAssertGreaterThan(scannedFiles, 100)
        XCTAssertEqual(offenders, [], "tests must inject environment values through LaunchEnvironment instead of mutating the process environment")
    }
}
