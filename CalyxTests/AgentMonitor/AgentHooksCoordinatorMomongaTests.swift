import XCTest
@testable import Calyx

final class AgentHooksCoordinatorMomongaTests: XCTestCase {

    private struct UnsafeEnvironment: Error, CustomStringConvertible {
        let description: String
    }

    private var momongaDirectory: String!
    private var hooksPath: String!
    private var agentScriptPath: String!
    private var approvalScriptPath: String!
    private var wakeScriptPath: String!
    private var ownedPaths: [String] = []
    private var ownsCreatedPaths = false
    private var movedAside: [String: String] = [:]
    private var asideDirectory: String?

    override func setUpWithError() throws {
        try super.setUpWithError()
        let root = try XCTUnwrap(CalyxPathRoot.testRoot, "CalyxPathRoot.testRoot must be set in the unit-test host")
        momongaDirectory = AgentToolPaths.momongaConfigDirectory
        hooksPath = momongaDirectory + "/hooks/calyx.json"
        let installDirectory = AgentHookScript.defaultInstallDirectory
        agentScriptPath = (installDirectory as NSString).appendingPathComponent("calyx-agent-hook")
        approvalScriptPath = (installDirectory as NSString).appendingPathComponent("calyx-approval-hook")
        wakeScriptPath = (installDirectory as NSString).appendingPathComponent("calyx-ipc-wake-hook")

        ownedPaths = [
            momongaDirectory!, AgentToolPaths.claudeConfigDirectory, AgentToolPaths.claudeSettingsPath,
            AgentToolPaths.codexConfigDirectory, AgentToolPaths.grokConfigDirectory,
            AgentToolPaths.openCodeConfigDirectory, AgentToolPaths.piConfigDirectory,
            agentScriptPath!, approvalScriptPath!, wakeScriptPath!,
            AgentToolPaths.antigravityConfigDirectory, AgentToolPaths.antigravityHooksPath,
        ]
        for path in ownedPaths where !path.hasPrefix(root + "/") {
            throw UnsafeEnvironment(description: "\(path) does not lie beneath the test root \(root)")
        }

        let fm = FileManager.default
        movedAside = [:]
        asideDirectory = nil
        for (index, path) in ownedPaths.enumerated() where fm.fileExists(atPath: path) {
            if asideDirectory == nil {
                let aside = root + "/AgentHooksCoordinatorMomongaTests-aside-" + UUID().uuidString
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

    private func commands() throws -> Set<String> {
        let data = try XCTUnwrap(FileManager.default.contents(atPath: hooksPath))
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        var result: Set<String> = []
        for case let groups as [[String: Any]] in hooks.values {
            for group in groups {
                for entry in (group["hooks"] as? [[String: Any]]) ?? [] {
                    if let command = entry["command"] as? String { result.insert(command) }
                }
            }
        }
        return result
    }

    private func expectedCommands() -> Set<String> {
        [
            "\"\(agentScriptPath!)\" momonga",
            "\"\(approvalScriptPath!)\" momonga",
            "\"\(wakeScriptPath!)\" momonga",
        ]
    }

    func test_install_withMomongaDirectory_writesTheHookFileWithTheInstalledScripts() throws {
        try FileManager.default.createDirectory(atPath: momongaDirectory, withIntermediateDirectories: true)

        let result = AgentHooksCoordinator.install()

        XCTAssertTrue(isSuccess(result.momonga), "the momonga axis must succeed")
        XCTAssertTrue(exists(hooksPath))
        XCTAssertTrue(MomongaHooksConfigManager.areHooksInstalled())
        XCTAssertEqual(try commands(), expectedCommands())
        for script in [agentScriptPath!, approvalScriptPath!, wakeScriptPath!] {
            XCTAssertTrue(exists(script), "\(script) must be installed for a momonga-only machine")
        }
    }

    func test_install_withoutMomongaDirectory_skipsTheAxisAndCreatesNothing() {
        let result = AgentHooksCoordinator.install()

        XCTAssertTrue(isSkipped(result.momonga))
        XCTAssertFalse(exists(momongaDirectory))
        XCTAssertFalse(exists(hooksPath))
    }

    func test_remove_deletesTheHookFile() throws {
        try FileManager.default.createDirectory(atPath: momongaDirectory, withIntermediateDirectories: true)
        _ = AgentHooksCoordinator.install()
        XCTAssertTrue(exists(hooksPath), "precondition: installed")

        let result = AgentHooksCoordinator.remove()

        XCTAssertTrue(isSuccess(result.momonga))
        XCTAssertFalse(exists(hooksPath))
        XCTAssertFalse(MomongaHooksConfigManager.areHooksInstalled())
    }

    func test_remove_withoutMomongaHooks_skipsTheAxis() {
        let result = AgentHooksCoordinator.remove()
        XCTAssertTrue(isSkipped(result.momonga))
    }

    func test_resync_directoryPresentButNotInstalled_skipsAndWritesNothing() throws {
        try FileManager.default.createDirectory(atPath: momongaDirectory, withIntermediateDirectories: true)

        let result = AgentHooksCoordinator.resyncInstalled()

        XCTAssertTrue(isSkipped(result.momonga))
        XCTAssertFalse(exists(hooksPath))
    }

    func test_resync_alreadyInstalled_rewritesTheFile() throws {
        try FileManager.default.createDirectory(atPath: momongaDirectory, withIntermediateDirectories: true)
        _ = AgentHooksCoordinator.install()
        let fresh = try Data(contentsOf: URL(fileURLWithPath: hooksPath))
        let stale = #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"\"\#(agentScriptPath!)\" momonga"}]}]}}"#
        try Data(stale.utf8).write(to: URL(fileURLWithPath: hooksPath))
        XCTAssertTrue(MomongaHooksConfigManager.areHooksInstalled(), "precondition: the stale file counts as installed")

        let result = AgentHooksCoordinator.resyncInstalled()

        XCTAssertTrue(isSuccess(result.momonga))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: hooksPath)), fresh)
    }

    func test_resync_userRemovedTheFile_doesNotReinstateIt() throws {
        try FileManager.default.createDirectory(atPath: momongaDirectory, withIntermediateDirectories: true)
        _ = AgentHooksCoordinator.install()
        try FileManager.default.removeItem(atPath: hooksPath)

        let result = AgentHooksCoordinator.resyncInstalled()

        XCTAssertTrue(isSkipped(result.momonga))
        XCTAssertFalse(exists(hooksPath))
    }
}
