import XCTest
@testable import Calyx

final class AgentHooksCoordinatorAntigravityTests: XCTestCase {

    private struct UnsafeEnvironment: Error, CustomStringConvertible {
        let description: String
    }

    private var antigravityDirectory: String!
    private var geminiDirectory: String!
    private var hooksPath: String!
    private var agentScriptPath: String!
    private var ownedPaths: [String] = []
    private var ownsCreatedPaths = false
    private var movedAside: [String: String] = [:]
    private var asideDirectory: String?

    override func setUpWithError() throws {
        try super.setUpWithError()
        let root = try XCTUnwrap(CalyxPathRoot.testRoot, "CalyxPathRoot.testRoot must be set in the unit-test host")
        antigravityDirectory = AgentToolPaths.antigravityConfigDirectory
        hooksPath = AgentToolPaths.antigravityHooksPath
        geminiDirectory = (antigravityDirectory as NSString).deletingLastPathComponent
        let installDirectory = AgentHookScript.defaultInstallDirectory
        agentScriptPath = (installDirectory as NSString).appendingPathComponent("calyx-agent-hook")

        // `.gemini` holds both the detection directory and the hook file,
        // so moving it aside clears everything this class touches in one go.
        ownedPaths = [
            geminiDirectory!, AgentToolPaths.claudeConfigDirectory, AgentToolPaths.claudeSettingsPath,
            AgentToolPaths.codexConfigDirectory, AgentToolPaths.grokConfigDirectory,
            AgentToolPaths.openCodeConfigDirectory, AgentToolPaths.piConfigDirectory,
            AgentToolPaths.momongaConfigDirectory,
            agentScriptPath!,
            (installDirectory as NSString).appendingPathComponent("calyx-approval-hook"),
            (installDirectory as NSString).appendingPathComponent("calyx-ipc-wake-hook"),
        ]
        for path in ownedPaths + [antigravityDirectory!, hooksPath!] where !path.hasPrefix(root + "/") {
            throw UnsafeEnvironment(description: "\(path) does not lie beneath the test root \(root)")
        }

        let fm = FileManager.default
        movedAside = [:]
        asideDirectory = nil
        for (index, path) in ownedPaths.enumerated() where fm.fileExists(atPath: path) {
            if asideDirectory == nil {
                let aside = root + "/AgentHooksCoordinatorAntigravityTests-aside-" + UUID().uuidString
                try fm.createDirectory(atPath: aside, withIntermediateDirectories: true)
                asideDirectory = aside
            }
            let destination = asideDirectory! + "/\(index)"
            try fm.moveItem(atPath: path, toPath: destination)
            movedAside[path] = destination
        }
        ownsCreatedPaths = true
    }

    override func tearDown() {
        if ownsCreatedPaths {
            let fm = FileManager.default
            for path in ownedPaths { try? fm.removeItem(atPath: path) }
            for (original, aside) in movedAside {
                try? fm.removeItem(atPath: original)
                try? fm.moveItem(atPath: aside, toPath: original)
            }
            if let asideDirectory { try? fm.removeItem(atPath: asideDirectory) }
        }
        movedAside = [:]
        asideDirectory = nil
        ownsCreatedPaths = false
        super.tearDown()
    }

    private func isSuccess(_ status: ConfigStatus) -> Bool {
        if case .success = status { return true }
        return false
    }

    private func isSkipped(_ status: ConfigStatus) -> Bool {
        if case .skipped = status { return true }
        return false
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    private func createAntigravityDirectory() throws {
        try FileManager.default.createDirectory(atPath: antigravityDirectory, withIntermediateDirectories: true)
    }

    func test_install_withAntigravityDirectory_writesTheHookFileAndTheAgentScript() throws {
        try createAntigravityDirectory()

        let result = AgentHooksCoordinator.install()

        XCTAssertTrue(isSuccess(result.antigravity), "the antigravity axis must succeed")
        XCTAssertTrue(result.anySucceeded, "an Antigravity-only machine counts as wired")
        XCTAssertTrue(exists(hooksPath))
        XCTAssertTrue(exists(agentScriptPath), "calyx-agent-hook must be installed for an Antigravity-only machine")
        XCTAssertTrue(AntigravityHooksConfigManager.areHooksInstalled())
        // Parsed rather than searched as text: JSONSerialization escapes "/" as "\/".
        let root = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: hooksPath))) as? [String: Any]
        )
        let entry = try XCTUnwrap(root[AntigravityHooksConfigManager.hookName] as? [String: Any])
        let stop = try XCTUnwrap(entry["Stop"] as? [[String: Any]])
        let command = try XCTUnwrap(stop.first?["command"] as? String)
        XCTAssertTrue(command.contains(agentScriptPath), "the entry must point at the installed script")
        XCTAssertTrue(command.contains(" antigravity;"), "the entry must pass the antigravity kind")
    }

    func test_install_withOnlyAPlainGeminiDirectory_skipsTheAxis() throws {
        try FileManager.default.createDirectory(atPath: geminiDirectory, withIntermediateDirectories: true)

        let result = AgentHooksCoordinator.install()

        XCTAssertTrue(isSkipped(result.antigravity), "~/.gemini alone is Gemini CLI, not Antigravity")
        XCTAssertFalse(exists(hooksPath))
    }

    func test_install_withoutAnyDirectory_skipsTheAxisAndCreatesNothing() {
        let result = AgentHooksCoordinator.install()

        XCTAssertTrue(isSkipped(result.antigravity))
        XCTAssertFalse(exists(geminiDirectory))
        XCTAssertFalse(exists(hooksPath))
    }

    func test_remove_deletesOnlyCalyxsEntry() throws {
        try createAntigravityDirectory()
        _ = AgentHooksCoordinator.install()
        XCTAssertTrue(AntigravityHooksConfigManager.areHooksInstalled(), "precondition: installed")

        let result = AgentHooksCoordinator.remove()

        XCTAssertTrue(isSuccess(result.antigravity))
        XCTAssertFalse(AntigravityHooksConfigManager.areHooksInstalled())
    }

    func test_remove_withoutAntigravityHooks_skipsTheAxis() {
        let result = AgentHooksCoordinator.remove()

        XCTAssertTrue(isSkipped(result.antigravity))
    }

    func test_resync_directoryPresentButNotInstalled_skipsAndWritesNothing() throws {
        try createAntigravityDirectory()

        let result = AgentHooksCoordinator.resyncInstalled()

        XCTAssertTrue(isSkipped(result.antigravity))
        XCTAssertFalse(exists(hooksPath))
    }

    func test_resync_alreadyInstalled_rewritesTheEntry() throws {
        try createAntigravityDirectory()
        _ = AgentHooksCoordinator.install()
        let fresh = try Data(contentsOf: URL(fileURLWithPath: hooksPath))
        let stale = #"{"calyx-agent-monitor":{"Stop":[{"type":"command","command":"\"\#(agentScriptPath!)\" antigravity"}]}}"#
        try Data(stale.utf8).write(to: URL(fileURLWithPath: hooksPath))
        XCTAssertTrue(AntigravityHooksConfigManager.areHooksInstalled(), "precondition: the stale entry counts as installed")

        let result = AgentHooksCoordinator.resyncInstalled()

        XCTAssertTrue(isSuccess(result.antigravity))
        let rewritten = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: hooksPath))) as? [String: Any]
        let freshObject = try JSONSerialization.jsonObject(with: fresh) as? [String: Any]
        XCTAssertEqual(
            (rewritten as NSDictionary?), (freshObject as NSDictionary?),
            "resync must bring a stale entry back to the current one"
        )
    }

    func test_resync_userRemovedTheEntry_doesNotReinstateIt() throws {
        try createAntigravityDirectory()
        _ = AgentHooksCoordinator.install()
        try FileManager.default.removeItem(atPath: hooksPath)

        let result = AgentHooksCoordinator.resyncInstalled()

        XCTAssertTrue(isSkipped(result.antigravity))
        XCTAssertFalse(exists(hooksPath))
    }
}
