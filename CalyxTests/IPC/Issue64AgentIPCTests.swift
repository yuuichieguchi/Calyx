//
//  Issue64AgentIPCTests.swift
//  CalyxTests
//
//  Unit and integration coverage for Oh My Pi (`omp`), CodeBuddy Code
//  (`codebuddy`), and DeepSeek Harness (`dsh`) AI Agent IPC support.
//

import XCTest
@testable import Calyx

@MainActor
final class Issue64AgentIPCTests: XCTestCase {

    private var tempDir: String!
    private var server: CalyxMCPServer!
    private var registry: AgentRegistry!
    private let testToken = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    private let settingsSuiteName = "com.calyx.tests.Issue64AgentIPCTests"

    override func setUp() {
        super.setUp()
        CockpitSettings._testUseSuite(named: settingsSuiteName)
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).path
        try! FileManager.default.createDirectory(atPath: tempDir, withIntermediateDirectories: true)

        server = CalyxMCPServer(agentEndpointDirectory: tempDir + "/endpoint")
        registry = AgentRegistry()
        server.agentRegistry = registry
        server.approvalInbox = ApprovalInboxStore()
        server.agentHookApprovalMemory = AgentHookApprovalMemory()
        server._testSetToken(testToken)
    }

    override func tearDown() {
        server.stop()
        server = nil
        registry = nil
        if let tempDir {
            try? FileManager.default.removeItem(atPath: tempDir)
        }
        tempDir = nil
        CockpitSettings._testTeardownSuite(named: settingsSuiteName)
        super.tearDown()
    }

    // MARK: - AgentEntry kinds and display names

    func test_agentEntryKinds_andDisplayNames() {
        XCTAssertEqual(AgentEntry.ompKind, "omp")
        XCTAssertEqual(AgentEntry.codeBuddyKind, "codebuddy")
        XCTAssertEqual(AgentEntry.dshKind, "dsh")

        XCTAssertEqual(AgentEntry.displayName(forKind: AgentEntry.ompKind), "Oh My Pi")
        XCTAssertEqual(AgentEntry.displayName(forKind: AgentEntry.codeBuddyKind), "CodeBuddy Code")
        XCTAssertEqual(AgentEntry.displayName(forKind: AgentEntry.dshKind), "DeepSeek Harness")
    }

    // MARK: - AgentToolPaths & CodeBuddy candidate resolution

    func test_agentToolPaths_resolveUnderTestRoot() {
        XCTAssertEqual(AgentToolPaths.ompConfigDirectory(testRoot: tempDir), tempDir + "/.omp/agent")
        XCTAssertEqual(AgentToolPaths.ompMCPConfigPath(testRoot: tempDir), tempDir + "/.omp/agent/mcp.json")
        XCTAssertEqual(AgentToolPaths.codeBuddyConfigDirectory(testRoot: tempDir), tempDir + "/.codebuddy")
        XCTAssertEqual(AgentToolPaths.codeBuddySettingsPath(testRoot: tempDir), tempDir + "/.codebuddy/settings.json")
        XCTAssertEqual(AgentToolPaths.dshConfigDirectory(testRoot: tempDir), tempDir + "/.dsh")
        XCTAssertEqual(AgentToolPaths.dshPatchPath(testRoot: tempDir), tempDir + "/.dsh/cordis.patch.yml")
    }

    func test_codeBuddyMCPConfigPath_respectsExistingCandidatesWithoutShadowing() throws {
        let cbDir = tempDir + "/.codebuddy"
        try FileManager.default.createDirectory(atPath: cbDir, withIntermediateDirectories: true)

        // None exist: defaults to ~/.codebuddy/.mcp.json
        XCTAssertEqual(AgentToolPaths.codeBuddyMCPConfigPath(testRoot: tempDir), cbDir + "/.mcp.json")

        // Only ~/.codebuddy.json exists: resolves to ~/.codebuddy.json
        let homeJSON = tempDir + "/.codebuddy.json"
        try Data("{\"mcpServers\":{\"user-srv\":{}}}\n".utf8).write(to: URL(fileURLWithPath: homeJSON))
        XCTAssertEqual(AgentToolPaths.codeBuddyMCPConfigPath(testRoot: tempDir), homeJSON)

        // ~/.codebuddy/mcp.json also exists: outranks ~/.codebuddy.json
        let mcpJSON = cbDir + "/mcp.json"
        try Data("{\"mcpServers\":{\"higher-srv\":{}}}\n".utf8).write(to: URL(fileURLWithPath: mcpJSON))
        XCTAssertEqual(AgentToolPaths.codeBuddyMCPConfigPath(testRoot: tempDir), mcpJSON)

        // ~/.codebuddy/.mcp.json also exists: outranks both
        let dotMcpJSON = cbDir + "/.mcp.json"
        try Data("{\"mcpServers\":{\"highest-srv\":{}}}\n".utf8).write(to: URL(fileURLWithPath: dotMcpJSON))
        XCTAssertEqual(AgentToolPaths.codeBuddyMCPConfigPath(testRoot: tempDir), dotMcpJSON)
    }

    // MARK: - OmpConfigManager & live !command execution

    func test_ompConfigManager_withHeadersHelper_storesNoTokenOnDisk_andResolvesBearerViaShell() throws {
        let ompDir = tempDir + "/.omp/agent"
        try FileManager.default.createDirectory(atPath: ompDir, withIntermediateDirectories: true)
        let mcpPath = ompDir + "/mcp.json"

        let binDir = tempDir + "/bin with space"
        let helperPath = try MCPHeadersHelperScript.install(toDirectory: binDir)
        let endpointDir = tempDir + "/ep"
        try AgentEndpointFile.write(
            port: 41830,
            token: testToken,
            wakeProofKey: IPCWakeProofKey.random(),
            liveness: try XCTUnwrap(EndpointLiveness.current()),
            directory: endpointDir
        )

        try OmpConfigManager.enableIPC(
            port: 41830,
            token: testToken,
            headersHelperPath: helperPath,
            configPath: mcpPath
        )
        XCTAssertTrue(OmpConfigManager.isIPCEnabled(configPath: mcpPath))

        let writtenText = try String(contentsOfFile: mcpPath, encoding: .utf8)
        XCTAssertFalse(writtenText.contains(testToken), "mcp.json must not contain bearer token bytes when headersHelperPath is used")

        let root = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(writtenText.utf8)) as? [String: Any]
        )
        let servers = try XCTUnwrap(root["mcpServers"] as? [String: Any])
        let ipc = try XCTUnwrap(servers["calyx-ipc"] as? [String: Any])
        let mcp = try XCTUnwrap(servers["calyx-mcp"] as? [String: Any])
        XCTAssertEqual(ipc["type"] as? String, "http")
        XCTAssertEqual(mcp["type"] as? String, "http")

        let headers = try XCTUnwrap(ipc["headers"] as? [String: String])
        XCTAssertEqual(headers["X-Calyx-Agent-Kind"], "omp")
        XCTAssertEqual(headers["X-Calyx-Surface-ID"], "${CALYX_SURFACE_ID:-}")
        XCTAssertEqual(headers["X-Calyx-Session-ID"], "${CALYX_SESSION_ID:-}")

        let authCommand = try XCTUnwrap(headers["Authorization"])
        XCTAssertTrue(authCommand.hasPrefix("!"))

        // Execute the exact `/bin/sh -c` command Oh My Pi's `resolveConfigValue` runs.
        let shCommand = String(authCommand.dropFirst())
        let resolvedLive = try runShell(shCommand, env: [
            "HOME": tempDir,
            "PATH": "/usr/bin:/bin",
            "CALYX_ENDPOINT_FILE": endpointDir + "/agent-endpoint.json",
        ])
        XCTAssertEqual(resolvedLive.trimmingCharacters(in: .whitespacesAndNewlines), "Bearer \(testToken)")

        // Mismatched port in agent-endpoint.json produces empty stdout so omp omits Authorization.
        try AgentEndpointFile.write(
            port: 41999,
            token: testToken,
            wakeProofKey: IPCWakeProofKey.random(),
            liveness: try XCTUnwrap(EndpointLiveness.current()),
            directory: endpointDir
        )
        let resolvedWrongPort = try runShell(shCommand, env: [
            "HOME": tempDir,
            "PATH": "/usr/bin:/bin",
            "CALYX_ENDPOINT_FILE": endpointDir + "/agent-endpoint.json",
        ])
        XCTAssertEqual(resolvedWrongPort.trimmingCharacters(in: .whitespacesAndNewlines), "")
    }

    // MARK: - DshConfigManager + DshPluginManager shared cordis.patch.yml

    func test_dshManagers_coexistInSharedPatchFile_andPreserveForeignItemsAndEmptyArrayPlaceholder() throws {
        let dshDir = tempDir + "/.dsh"
        try FileManager.default.createDirectory(atPath: dshDir, withIntermediateDirectories: true)
        let patchPath = dshDir + "/cordis.patch.yml"

        let initialTemplate = "# User template comment\n[]\n"
        try Data(initialTemplate.utf8).write(to: URL(fileURLWithPath: patchPath))

        try DshConfigManager.enableIPC(port: 41830, token: "tok-1", configPath: patchPath)
        try DshPluginManager.install(configDirectory: dshDir)

        XCTAssertTrue(DshConfigManager.isIPCEnabled(configPath: patchPath))
        XCTAssertTrue(DshPluginManager.isInstalled(configDirectory: dshDir))

        let bothEnabled = try String(contentsOfFile: patchPath, encoding: .utf8)
        XCTAssertFalse(bothEnabled.contains("\n[]\n"), "Standalone [] placeholder must be stripped while blocks are active")
        XCTAssertTrue(bothEnabled.contains("- id: calyx-ipc"))
        XCTAssertTrue(bothEnabled.contains("- id: calyx-mcp"))
        XCTAssertTrue(bothEnabled.contains("- id: calyx-agent-monitor"))

        // Removing one manager leaves the other's block intact and valid (no premature []).
        try DshConfigManager.disableIPC(configPath: patchPath)
        XCTAssertFalse(DshConfigManager.isIPCEnabled(configPath: patchPath))
        XCTAssertTrue(DshPluginManager.isInstalled(configDirectory: dshDir))
        let pluginOnly = try String(contentsOfFile: patchPath, encoding: .utf8)
        XCTAssertTrue(pluginOnly.contains("- id: calyx-agent-monitor"))
        XCTAssertFalse(pluginOnly.contains("\n[]\n"))

        // Removing the second manager restores the original commented `[]` template byte-for-byte.
        try DshPluginManager.remove(configDirectory: dshDir)
        XCTAssertFalse(DshPluginManager.isInstalled(configDirectory: dshDir))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dshDir + "/calyx-agent-monitor.mjs"))
        let restored = try String(contentsOfFile: patchPath, encoding: .utf8)
        XCTAssertEqual(restored, initialTemplate)
    }

    func test_dshConfigManager_preservesForeignInsertChildInsideManagedSpan() throws {
        let dshDir = tempDir + "/.dsh"
        try FileManager.default.createDirectory(atPath: dshDir, withIntermediateDirectories: true)
        let patchPath = dshDir + "/cordis.patch.yml"

        let handMixed = """
        # BEGIN CALYX IPC (managed by Calyx, do not edit)
        - insert:
            - id: calyx-ipc
              name: '@deepseek-ai/dsh-mcp-client'
              config:
                serverName: calyx-ipc
            - id: user-custom-mcp
              name: '@deepseek-ai/dsh-mcp-client'
              config:
                serverName: custom
        # END CALYX IPC
        """ + "\n"
        try Data(handMixed.utf8).write(to: URL(fileURLWithPath: patchPath))

        try DshConfigManager.disableIPC(configPath: patchPath)
        let after = try String(contentsOfFile: patchPath, encoding: .utf8)
        let expected = """
        - insert:
            - id: user-custom-mcp
              name: '@deepseek-ai/dsh-mcp-client'
              config:
                serverName: custom
        """ + "\n"
        XCTAssertEqual(after, expected)
    }

    // MARK: - Server routing: /agent-event & /approval-request for omp, codebuddy, dsh

    func test_serverAgentEventAndApprovalRouting_forOmpCodeBuddyAndDsh() async throws {
        CockpitSettings.agentHookApprovalEnabled = true
        CockpitSettings.autoApproveEnabled = true

        for (kind, expectsNestedEnvelope, expectsKeepsOwnPrompt) in [
            (AgentEntry.ompKind, false, false),
            (AgentEntry.codeBuddyKind, true, true),
            (AgentEntry.dshKind, false, false),
        ] {
            XCTAssertEqual(AgentHookPermissionResponse.cliKeepsOwnPrompt(kind: kind), expectsKeepsOwnPrompt, kind)

            let surfaceID = UUID()
            let startResp = await server.route(request: HTTPRequest(
                method: "POST",
                path: "/agent-event",
                headers: [
                    "Authorization": "Bearer \(testToken)",
                    "X-Calyx-Surface-ID": surfaceID.uuidString,
                    "X-Calyx-Agent-Kind": kind,
                ],
                body: Data(#"{"hook_event_name":"SessionStart","session_id":"sess-\#(kind)","cwd":"/repo"}"#.utf8)
            ))
            XCTAssertEqual(startResp.statusCode, 204, kind)
            XCTAssertEqual(registry.entries[surfaceID]?.kind, kind)
            XCTAssertEqual(registry.entries[surfaceID]?.state, .idle)

            // Subagent event must not overwrite parent sessionID.
            let subResp = await server.route(request: HTTPRequest(
                method: "POST",
                path: "/agent-event",
                headers: [
                    "Authorization": "Bearer \(testToken)",
                    "X-Calyx-Surface-ID": surfaceID.uuidString,
                    "X-Calyx-Agent-Kind": kind,
                ],
                body: Data(#"{"hook_event_name":"SubagentStart","agent_id":"child-1","agent_type":"worker","cwd":"/repo"}"#.utf8)
            ))
            XCTAssertEqual(subResp.statusCode, 204, kind)
            XCTAssertEqual(registry.entries[surfaceID]?.sessionID, "sess-\(kind)")

            // Approval request auto-allow check
            let approvalResp = await server.route(request: HTTPRequest(
                method: "POST",
                path: "/approval-request",
                headers: [
                    "Authorization": "Bearer \(testToken)",
                    "X-Calyx-Surface-ID": surfaceID.uuidString,
                    "X-Calyx-Agent-Kind": kind,
                ],
                body: Data(#"{"hook_event_name":"PermissionRequest","session_id":"sess-\#(kind)","cwd":"/repo","tool_name":"bash","tool_input":{"command":"ls"}}"#.utf8)
            ))
            XCTAssertEqual(approvalResp.statusCode, 200, kind)
            let bodyData = try XCTUnwrap(approvalResp.body, kind)
            let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: bodyData) as? [String: Any], kind)

            if expectsNestedEnvelope {
                let hookOut = try XCTUnwrap(obj["hookSpecificOutput"] as? [String: Any], kind)
                let decision = try XCTUnwrap(hookOut["decision"] as? [String: Any], kind)
                XCTAssertEqual(decision["behavior"] as? String, "allow", kind)
                XCTAssertNil(AgentHookPermissionResponse.body(kind: kind, decision: .expired), kind)
                XCTAssertNil(AgentHookPermissionResponse.body(kind: kind, decision: .dismissed), kind)
            } else {
                XCTAssertEqual(obj["decision"] as? String, "allow", kind)
                let expiredData = try XCTUnwrap(AgentHookPermissionResponse.body(kind: kind, decision: .expired), kind)
                let expiredObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: expiredData) as? [String: Any], kind)
                XCTAssertEqual(expiredObj["decision"] as? String, "deny", kind)
            }
        }
    }

    // MARK: - Tool summaries, edited files, and pane titles

    func test_toolSummary_andEditedFileExtractor_supportOmpCodeBuddyAndDshTools() {
        XCTAssertEqual(
            AgentToolSummary.derive(toolName: "bash", toolInput: ["command": "pytest -q"], fallback: "fb"),
            "pytest -q"
        )
        XCTAssertEqual(
            AgentToolSummary.derive(toolName: "pwsh", toolInput: ["command": "Get-ChildItem"], fallback: "fb"),
            "Get-ChildItem"
        )
        XCTAssertEqual(
            AgentToolSummary.derive(toolName: "write", toolInput: ["path": "src/app.ts", "content": "x"], fallback: "fb"),
            "src/app.ts"
        )
        XCTAssertEqual(
            AgentToolSummary.derive(toolName: "write", toolInput: ["file_path": "src/dsh.ts", "content": "x"], fallback: "fb"),
            "src/dsh.ts"
        )
        XCTAssertEqual(
            AgentToolSummary.derive(toolName: "MultiEdit", toolInput: ["file_path": "src/cb.ts"], fallback: "fb"),
            "src/cb.ts"
        )
        XCTAssertEqual(
            AgentToolSummary.derive(toolName: "ast_edit", toolInput: ["paths": ["a.ts", "b.ts"]], fallback: "fb"),
            "a.ts, b.ts"
        )
        XCTAssertEqual(
            AgentToolSummary.derive(toolName: "web_fetch", toolInput: ["url": "https://example.com"], fallback: "fb"),
            "https://example.com"
        )

        XCTAssertEqual(AgentEditedFileExtractor.paths(toolName: "write", toolInput: ["path": "a.ts"]), ["a.ts"])
        XCTAssertEqual(AgentEditedFileExtractor.paths(toolName: "edit", toolInput: ["file_path": "b.ts"]), ["b.ts"])
        XCTAssertEqual(AgentEditedFileExtractor.paths(toolName: "read", toolInput: ["path": "a.ts"]), [])
        XCTAssertEqual(
            AgentEditedFileExtractor.paths(toolName: "str_replace_editor", toolInput: ["command": "view", "path": "c.ts"]),
            []
        )
        XCTAssertEqual(
            AgentEditedFileExtractor.paths(toolName: "str_replace_editor", toolInput: ["command": "str_replace", "path": "c.ts"]),
            ["c.ts"]
        )
        XCTAssertEqual(
            AgentEditedFileExtractor.paths(toolName: "ast_edit", toolInput: ["paths": ["x.ts", "y.ts"], "dry_run": true]),
            []
        )
        XCTAssertEqual(
            AgentEditedFileExtractor.paths(toolName: "ast_edit", toolInput: ["paths": ["x.ts", "y.ts"]]),
            ["x.ts", "y.ts"]
        )
    }

    func test_agentPaneTitle_matchesOmpAndCodeBuddy_withoutFalsePositives() {
        for positive in [
            "π",
            "π > Fix login bug",
            "π ⠋ Running tests",
            "π ! Needs approval",
            "π: Session",
            "🔵 π > Tagged session",
            "omp",
            "OMP",
            "omp · #64",
            "codebuddy",
            "CodeBuddy Code",
            "zsh - codebuddy",
        ] {
            XCTAssertTrue(AgentPaneTitle.isAgentTitle(positive), positive)
        }

        for negative in [
            "compile",
            "docker compose up",
            "prompt-engineer",
            "ui-component",
            "pi",
            "npm run api",
        ] {
            XCTAssertFalse(AgentPaneTitle.isAgentTitle(negative), negative)
        }
    }

    // MARK: - Shell helper

    private func runShell(_ command: String, env: [String: String]) throws -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", command]
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        try proc.run()
        proc.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(decoding: data, as: UTF8.self)
    }
}
