//
//  AntigravityHooksConfigManagerTests.swift
//  CalyxTests
//
//  Covers AntigravityHooksConfigManager: Calyx's `calyx-agent-monitor`
//  entry inside Google Antigravity's user-owned `hooks.json`.
//
//  Coverage:
//  - the entry's shape (flat events, the grouped PostToolUse, no
//    PreToolUse, the 5-second timeout)
//  - install creates a missing parent directory and the file
//  - install and remove leave every byte outside Calyx's key alone,
//    across the same fixture matrix ConfigEditingContractTests uses
//  - a second install is a byte-identical no-op
//  - remove is a no-op when the file or the entry is absent and throws
//    on invalid JSON
//  - areHooksInstalled recognizes only an entry naming calyx-agent-hook
//  - the installed commands, run under /bin/sh outside a Calyx pane, exit 0
//    and answer the JSON Antigravity expects on stdout
//

import XCTest
@testable import Calyx

final class AntigravityHooksConfigManagerTests: XCTestCase {

    // MARK: - Lifecycle

    private var tempDir: String!
    private var hooksPath: String!
    private let scriptPath = "/Users/dev/Library/Application Support/Calyx/bin/calyx-agent-hook"

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AntigravityHooks-" + UUID().uuidString).path
        hooksPath = tempDir + "/.gemini/config/hooks.json"
        try! FileManager.default.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: tempDir)
        tempDir = nil
        hooksPath = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func write(_ content: String) throws {
        try FileManager.default.createDirectory(
            atPath: (hooksPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true
        )
        try Data(content.utf8).write(to: URL(fileURLWithPath: hooksPath))
    }

    private func readData() throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: hooksPath))
    }

    private func readEntry() throws -> [String: Any] {
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: readData()) as? [String: Any])
        return try XCTUnwrap(root[AntigravityHooksConfigManager.hookName] as? [String: Any])
    }

    private func install() throws {
        try AntigravityHooksConfigManager.installHooks(scriptPath: scriptPath, configPath: hooksPath)
    }

    // MARK: - Shape

    func test_install_writesFlatEventsAndAGroupedPostToolUse_andNoPreToolUse() throws {
        try install()

        let entry = try readEntry()
        XCTAssertEqual(Set(entry.keys), ["SessionStart", "PreInvocation", "PostInvocation", "Stop", "PostToolUse"])
        XCTAssertNil(entry["PreToolUse"], "PreToolUse has no neutral decision, so it must not be registered")

        for event in ["SessionStart", "PreInvocation", "PostInvocation", "Stop"] {
            let handlers = try XCTUnwrap(entry[event] as? [[String: Any]], event)
            XCTAssertEqual(handlers.count, 1, event)
            XCTAssertEqual(handlers[0]["type"] as? String, "command", event)
            XCTAssertEqual(handlers[0]["timeout"] as? Int, 5, event)
            XCTAssertEqual(
                handlers[0]["command"] as? String,
                AntigravityHooksConfigManager.command(scriptPath: scriptPath, event: event), event
            )
        }

        let groups = try XCTUnwrap(entry["PostToolUse"] as? [[String: Any]])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0]["matcher"] as? String, "*")
        let nested = try XCTUnwrap(groups[0]["hooks"] as? [[String: Any]])
        XCTAssertEqual(nested.count, 1)
        XCTAssertEqual(nested[0]["timeout"] as? Int, 5)
        XCTAssertEqual(
            nested[0]["command"] as? String,
            AntigravityHooksConfigManager.command(scriptPath: scriptPath, event: "PostToolUse")
        )
    }

    func test_command_quotesThePath_namesTheKind_andAnswersPerEvent() {
        let standard = AntigravityHooksConfigManager.command(scriptPath: scriptPath, event: "PreInvocation")
        XCTAssertEqual(standard, "\"\(scriptPath)\" antigravity; printf '{}\\n'")

        let stop = AntigravityHooksConfigManager.command(scriptPath: scriptPath, event: "Stop")
        XCTAssertEqual(stop, "\"\(scriptPath)\" antigravity; printf '{\"decision\":\"allow\"}\\n'")
    }

    func test_defaultConfigPath_isTheGlobalHooksFile() {
        XCTAssertEqual(AntigravityHooksConfigManager.defaultConfigPath, AgentToolPaths.antigravityHooksPath)
        XCTAssertTrue(AgentToolPaths.antigravityHooksPath.hasSuffix("/.gemini/config/hooks.json"))
    }

    // MARK: - Install

    func test_install_createsTheMissingParentDirectoryAndFile() throws {
        XCTAssertFalse(FileManager.default.fileExists(atPath: (hooksPath as NSString).deletingLastPathComponent))

        try install()

        XCTAssertTrue(FileManager.default.fileExists(atPath: hooksPath))
        XCTAssertTrue(AntigravityHooksConfigManager.areHooksInstalled(configPath: hooksPath))
    }

    func test_install_twice_isAByteIdenticalNoOp() throws {
        try write("{\n  \"user-hook\": {\"Stop\": []}\n}\n")
        try install()
        let first = try readData()

        try install()

        XCTAssertEqual(try readData(), first)
    }

    func test_install_replacesAStaleEntryOfTheSameName() throws {
        try write(#"{"calyx-agent-monitor":{"Stop":[{"type":"command","command":"\"/old/calyx-agent-hook\" antigravity"}]}}"#)

        try install()

        let entry = try readEntry()
        let stop = try XCTUnwrap(entry["Stop"] as? [[String: Any]])
        XCTAssertEqual(stop[0]["command"] as? String, AntigravityHooksConfigManager.command(scriptPath: scriptPath, event: "Stop"))
    }

    func test_install_invalidJSON_throwsAndLeavesTheFileAlone() throws {
        try write("{ not json")

        XCTAssertThrowsError(try install())

        XCTAssertEqual(try readData(), Data("{ not json".utf8))
    }

    // MARK: - Byte survival

    private let fixtures: [(label: String, content: String)] = [
        ("non-alphabetical key order", "{\n  \"zebra\": 1,\n  \"apple\": 2,\n  \"other\": {\n    \"nested\": true\n  }\n}\n"),
        ("tab indentation", "{\n\t\"zebra\": 1,\n\t\"apple\": 2\n}\n"),
        ("CRLF line endings", "{\r\n  \"zebra\": 1,\r\n  \"apple\": 2\r\n}\r\n"),
        ("no trailing newline", "{\"zebra\":1,\"apple\":2}"),
        ("mixed line endings", "{\r\n  \"zebra\": 1,\n  \"apple\": 2\r\n}\n"),
    ]

    func test_installThenRemove_restoresEveryFixtureByteForByte() throws {
        for fixture in fixtures {
            try write(fixture.content)

            try install()
            XCTAssertTrue(AntigravityHooksConfigManager.areHooksInstalled(configPath: hooksPath), fixture.label)
            let installed = try XCTUnwrap(String(data: readData(), encoding: .utf8))
            XCTAssertTrue(installed.contains("\"zebra\""), "\(fixture.label): the user's own keys must survive install")

            try AntigravityHooksConfigManager.removeHooks(configPath: hooksPath)

            XCTAssertEqual(try readData(), Data(fixture.content.utf8), fixture.label)
            XCTAssertFalse(AntigravityHooksConfigManager.areHooksInstalled(configPath: hooksPath), fixture.label)
        }
    }

    func test_install_keepsASiblingUserHookByteIdentical() throws {
        let user = "  \"user-hook\": {\n    \"PreToolUse\": [{\"matcher\": \"run_command\", \"hooks\": [{\"command\": \"./check.sh\"}]}]\n  }"
        try write("{\n\(user)\n}\n")

        try install()

        let text = try XCTUnwrap(String(data: readData(), encoding: .utf8))
        XCTAssertTrue(text.contains(user), "the sibling hook's bytes must be untouched")
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: readData()) as? [String: Any])
        XCTAssertNotNil(root["user-hook"])
        XCTAssertNotNil(root[AntigravityHooksConfigManager.hookName])
    }

    // MARK: - Remove

    func test_remove_missingFile_isANoOpAndCreatesNothing() throws {
        try AntigravityHooksConfigManager.removeHooks(configPath: hooksPath)

        XCTAssertFalse(FileManager.default.fileExists(atPath: hooksPath))
    }

    func test_remove_entryAbsent_leavesTheFileUnchanged() throws {
        let content = "{\n  \"user-hook\": {}\n}\n"
        try write(content)

        try AntigravityHooksConfigManager.removeHooks(configPath: hooksPath)

        XCTAssertEqual(try readData(), Data(content.utf8))
    }

    func test_remove_invalidJSON_throws() throws {
        try write("{ not json")

        XCTAssertThrowsError(try AntigravityHooksConfigManager.removeHooks(configPath: hooksPath))
    }

    // MARK: - areHooksInstalled

    func test_areHooksInstalled_missingFile_isFalse() {
        XCTAssertFalse(AntigravityHooksConfigManager.areHooksInstalled(configPath: hooksPath))
    }

    func test_areHooksInstalled_invalidJSON_isFalse() throws {
        try write("{ not json")

        XCTAssertFalse(AntigravityHooksConfigManager.areHooksInstalled(configPath: hooksPath))
    }

    func test_areHooksInstalled_otherNamedHookOnly_isFalse() throws {
        try write(#"{"user-hook":{"Stop":[{"type":"command","command":"\"/x/calyx-agent-hook\" antigravity"}]}}"#)

        XCTAssertFalse(AntigravityHooksConfigManager.areHooksInstalled(configPath: hooksPath),
                       "only Calyx's own key counts, whatever another hook's command says")
    }

    func test_areHooksInstalled_ownKeyNamingNoCalyxScript_isFalse() throws {
        try write(#"{"calyx-agent-monitor":{"Stop":[{"type":"command","command":"./somebody-elses.sh"}]}}"#)

        XCTAssertFalse(AntigravityHooksConfigManager.areHooksInstalled(configPath: hooksPath),
                       "a same-named entry that runs no Calyx script is somebody else's")
    }

    func test_areHooksInstalled_scriptOnlyInTheGroupedEvent_isTrue() throws {
        try write(#"{"calyx-agent-monitor":{"PostToolUse":[{"matcher":"*","hooks":[{"type":"command","command":"\"/x/calyx-agent-hook\" antigravity"}]}]}}"#)

        XCTAssertTrue(AntigravityHooksConfigManager.areHooksInstalled(configPath: hooksPath))
    }

    // MARK: - Commands under /bin/sh

    /// Runs `command` the way Antigravity does (`sh -c`), in an
    /// environment with no CALYX_* variables, feeding `stdin`.
    private func run(_ command: String, stdin: String) throws -> (status: Int32, stdout: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.environment = ["PATH": "/usr/bin:/bin"]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        input.fileHandleForWriting.write(Data(stdin.utf8))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    func test_commands_outsideACalyxPane_exitZeroAndAnswerValidJSON() throws {
        let installDirectory = tempDir + "/bin dir"
        let installedScript = try AgentHookScript.install(toDirectory: installDirectory)

        for event in ["SessionStart", "PreInvocation", "PostToolUse", "PostInvocation", "Stop"] {
            let command = AntigravityHooksConfigManager.command(scriptPath: installedScript, event: event)

            let result = try run(command, stdin: #"{"hookEventName":"\#(event)","conversationId":"c"}"#)

            XCTAssertEqual(result.status, 0, event)
            let expected = event == "Stop" ? "{\"decision\":\"allow\"}\n" : "{}\n"
            XCTAssertEqual(result.stdout, expected, event)
            XCTAssertNotNil(try? JSONSerialization.jsonObject(with: Data(result.stdout.utf8)), event)
        }
    }
}
