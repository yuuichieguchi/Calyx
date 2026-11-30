import XCTest
@testable import Calyx

final class MomongaHooksConfigManagerTests: XCTestCase {

    private var tempDir: String!
    private var hooksPath: String!
    private var scriptPath: String!
    private var approvalScriptPath: String!
    private var wakeScriptPath: String!

    private let keepEnv = ["CALYX_SESSION_ID", "CALYX_SURFACE_ID", "CALYX_ENDPOINT_FILE", "HERDR_PANE_ID"]
    private let allowedEntryKeys: Set<String> = ["type", "command", "timeout", "async", "asyncRewake", "hosts", "keepEnv"]
    private let pingEvents: Set<String> = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
        "Stop", "StopFailure", "StopCancelled", "SessionEnd",
        "SubagentStart", "SubagentStop", "Notification", "PermissionRequest",
    ]
    private let wakeEvents: Set<String> = ["SessionStart", "Stop", "StopFailure", "StopCancelled"]

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        try! FileManager.default.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        hooksPath = tempDir + "/.momonga/hooks/calyx.json"
        let binDir = tempDir + "/Application Support/Calyx/bin"
        scriptPath = binDir + "/calyx-agent-hook"
        approvalScriptPath = binDir + "/calyx-approval-hook"
        wakeScriptPath = binDir + "/calyx-ipc-wake-hook"
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: tempDir)
        tempDir = nil
        super.tearDown()
    }

    private func install() throws {
        try MomongaHooksConfigManager.installHooks(
            scriptPath: scriptPath, approvalScriptPath: approvalScriptPath, wakeScriptPath: wakeScriptPath,
            configPath: hooksPath
        )
    }

    private func readRoot() throws -> [String: Any] {
        let data = try XCTUnwrap(FileManager.default.contents(atPath: hooksPath), "the hook file must exist")
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func hooks() throws -> [String: Any] {
        try XCTUnwrap(try readRoot()["hooks"] as? [String: Any])
    }

    private func entries(of event: String) throws -> [[String: Any]] {
        let groups = try XCTUnwrap(try hooks()[event] as? [[String: Any]], event)
        XCTAssertEqual(groups.count, 1, "\(event) has exactly one group")
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(Set(group.keys), ["hooks"], "\(event): a group carries only `hooks`, no matcher")
        return try XCTUnwrap(group["hooks"] as? [[String: Any]], event)
    }

    private func entry(command: String, extra: [String: Any]) -> NSDictionary {
        var dict: [String: Any] = [
            "type": "command", "command": command, "hosts": ["127.0.0.1"], "keepEnv": keepEnv,
        ]
        for (key, value) in extra { dict[key] = value }
        return dict as NSDictionary
    }

    private var pingEntry: NSDictionary {
        entry(command: "\"\(scriptPath!)\" momonga", extra: ["async": true, "timeout": 10])
    }

    private var approvalEntry: NSDictionary {
        entry(command: "\"\(approvalScriptPath!)\" momonga", extra: ["timeout": 600])
    }

    private var wakeEntry: NSDictionary {
        entry(command: "\"\(wakeScriptPath!)\" momonga", extra: ["asyncRewake": true, "timeout": 600])
    }

    // MARK: - Shape

    func test_install_topLevelIsExactlyHooks() throws {
        try install()
        XCTAssertEqual(Set(try readRoot().keys), ["hooks"])
    }

    func test_install_registersExactlyThePingEvents() throws {
        try install()
        XCTAssertEqual(Set(try hooks().keys), pingEvents)
    }

    func test_install_everyEntryUsesOnlyAllowedKeys_typeCommand_hostsAndKeepEnv() throws {
        try install()
        for event in pingEvents {
            for item in try entries(of: event) {
                XCTAssertTrue(Set(item.keys).isSubset(of: allowedEntryKeys), "\(event): \(item.keys)")
                XCTAssertEqual(item["type"] as? String, "command", event)
                XCTAssertEqual(item["hosts"] as? [String], ["127.0.0.1"], event)
                XCTAssertEqual(item["keepEnv"] as? [String], keepEnv, event)
                XCTAssertFalse(item["async"] != nil && item["asyncRewake"] != nil, "\(event): never both async keys")
            }
        }
    }

    func test_install_eachEventHasExactlyTheExpectedEntries() throws {
        try install()
        for event in pingEvents {
            var expected: [NSDictionary] = [pingEntry]
            if event == "PermissionRequest" { expected.append(approvalEntry) }
            if wakeEvents.contains(event) { expected.append(wakeEntry) }
            let actual = try entries(of: event).map { $0 as NSDictionary }
            XCTAssertEqual(actual.count, expected.count, event)
            XCTAssertEqual(NSSet(array: actual), NSSet(array: expected), event)
        }
    }

    func test_install_booleansAreJSONBooleans_andTimeoutsAreIntegers() throws {
        try install()
        let text = try XCTUnwrap(String(contentsOfFile: hooksPath, encoding: .utf8))
        let compact = text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\n", with: "")
        XCTAssertTrue(compact.contains("\"async\":true"))
        XCTAssertTrue(compact.contains("\"asyncRewake\":true"))
        XCTAssertTrue(compact.contains("\"timeout\":10"))
        XCTAssertTrue(compact.contains("\"timeout\":600"))
        XCTAssertFalse(compact.contains("\"async\":1"))
        XCTAssertFalse(compact.contains("\"timeout\":10."))
    }

    func test_timeoutConstants_areSixHundredSeconds() {
        XCTAssertEqual(ApprovalHookTiming.hookEntryTimeoutSeconds, 600)
        XCTAssertEqual(IPCWakeHookTiming.hookEntryTimeoutSeconds, 600)
    }

    // MARK: - Lifecycle

    func test_install_createsTheFileWithMode0600() throws {
        try install()
        let attributes = try FileManager.default.attributesOfItem(atPath: hooksPath)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func test_install_twice_isIdentical() throws {
        try install()
        let first = try Data(contentsOf: URL(fileURLWithPath: hooksPath))
        try install()
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: hooksPath)), first)
    }

    func test_install_overwritesAForeignFileAtItsPath() throws {
        try FileManager.default.createDirectory(atPath: (hooksPath as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try Data(#"{"hooks":{"Bogus":[]},"extra":1}"#.utf8).write(to: URL(fileURLWithPath: hooksPath))
        try install()
        XCTAssertEqual(Set(try readRoot().keys), ["hooks"])
        XCTAssertEqual(Set(try hooks().keys), pingEvents)
    }

    func test_remove_deletesTheFile_andDetectionAgrees() throws {
        XCTAssertFalse(MomongaHooksConfigManager.areHooksInstalled(configPath: hooksPath))
        try install()
        XCTAssertTrue(MomongaHooksConfigManager.areHooksInstalled(configPath: hooksPath))
        try MomongaHooksConfigManager.removeHooks(configPath: hooksPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: hooksPath))
        XCTAssertFalse(MomongaHooksConfigManager.areHooksInstalled(configPath: hooksPath))
    }

    func test_remove_whenAbsent_isANoOp() throws {
        XCTAssertNoThrow(try MomongaHooksConfigManager.removeHooks(configPath: hooksPath))
        XCTAssertFalse(FileManager.default.fileExists(atPath: hooksPath))
    }

    func test_detection_aFileNamingNoCalyxScript_isNotAnInstall() throws {
        try FileManager.default.createDirectory(atPath: (hooksPath as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo hi"}]}]}}"#.utf8)
            .write(to: URL(fileURLWithPath: hooksPath))
        XCTAssertFalse(MomongaHooksConfigManager.areHooksInstalled(configPath: hooksPath))
    }

    func test_defaultConfigPath_isUnderThePathRootScopedMomongaDirectory() {
        XCTAssertEqual(MomongaHooksConfigManager.defaultConfigPath,
                       AgentToolPaths.momongaConfigDirectory + "/hooks/calyx.json")
        XCTAssertNotEqual(MomongaHooksConfigManager.defaultConfigPath, NSHomeDirectory() + "/.momonga/hooks/calyx.json")
    }
}
