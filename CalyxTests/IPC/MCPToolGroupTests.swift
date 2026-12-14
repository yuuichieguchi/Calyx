import os
import XCTest
@testable import Calyx

private let expectedGroups: [(MCPToolGroup, Bool, [String])] = [
    (.ipc, true, ["register_peer", "list_peers", "send_message", "broadcast", "receive_messages", "get_peer_status"]),
    (.terminal, true, ["terminal_list_commands", "terminal_read_output", "terminal_await_command"]),
    (.cockpit, true, ["pane_list", "pane_split", "tab_create", "tab_move", "agent_status", "pane_run", "pane_send_keys", "palette_execute"]),
    (.usage, true, ["usage_report"]),
    (.lspBasic, true, ["lsp_hover", "lsp_definition", "lsp_references", "lsp_diagnostics", "lsp_document_symbol",
                       "lsp_workspace_symbol", "lsp_prepare_rename", "lsp_rename"]),
    (.lspSetup, true, ["lsp_check_installation", "lsp_install", "lsp_install_status", "lsp_session_status",
                       "lsp_session_warmup", "lsp_session_shutdown", "lsp_capabilities"]),
    (.lspNavigation, false, ["lsp_declaration", "lsp_type_definition", "lsp_implementation", "lsp_document_highlight",
                             "lsp_call_hierarchy_prepare", "lsp_call_hierarchy_incoming", "lsp_call_hierarchy_outgoing",
                             "lsp_type_hierarchy_prepare", "lsp_type_hierarchy_supertypes", "lsp_type_hierarchy_subtypes",
                             "lsp_moniker"]),
    (.lspInfo, false, ["lsp_signature_help", "lsp_inlay_hint", "lsp_inlay_hint_resolve", "lsp_inline_value",
                       "lsp_code_lens", "lsp_code_lens_resolve"]),
    (.lspEditing, false, ["lsp_completion", "lsp_completion_resolve", "lsp_code_action", "lsp_code_action_resolve",
                          "lsp_formatting", "lsp_range_formatting", "lsp_on_type_formatting", "lsp_linked_editing_range"]),
    (.lspPresentation, false, ["lsp_folding_range", "lsp_selection_range", "lsp_semantic_tokens_full",
                               "lsp_semantic_tokens_range", "lsp_semantic_tokens_delta", "lsp_document_link",
                               "lsp_document_link_resolve", "lsp_document_color", "lsp_color_presentation"]),
    (.lspWorkspace, false, ["lsp_workspace_symbol_resolve", "lsp_workspace_diagnostic_pull", "lsp_workspace_execute_command",
                            "lsp_workspace_apply_edit", "lsp_workspace_configuration_get", "lsp_workspace_configuration_set",
                            "lsp_will_create_files", "lsp_did_create_files", "lsp_will_rename_files", "lsp_did_rename_files",
                            "lsp_will_delete_files", "lsp_did_delete_files"]),
    (.lspNotebook, false, ["lsp_notebook_did_open", "lsp_notebook_did_change", "lsp_notebook_did_close"]),
    (.lspComposite, false, ["lsp_batch", "lsp_hover_bundle", "lsp_symbol_walk", "lsp_global_workspace_symbol",
                            "lsp_cross_workspace_definition", "lsp_diagnostics_diff"]),
]

private func listedNames(_ response: JSONRPCResponse) throws -> [String] {
    let data = try JSONEncoder().encode(XCTUnwrap(response.result))
    return try JSONDecoder().decode(MCPToolsListResult.self, from: data).tools.map(\.name)
}

private func instructionsText(_ response: JSONRPCResponse) throws -> String {
    let data = try JSONEncoder().encode(XCTUnwrap(response.result))
    return try XCTUnwrap(JSONDecoder().decode(CalyxIPCInitializeResult.self, from: data).instructions)
}

final class MCPToolGroupCatalogueTests: XCTestCase {

    func test_groups_areExactlyTheApprovedThirteen_inOrder() {
        XCTAssertEqual(MCPToolGroup.allCases, expectedGroups.map(\.0))
        XCTAssertEqual(MCPToolGroup.allCases.map(\.rawValue),
                       ["ipc", "terminal", "cockpit", "usage", "lspBasic", "lspSetup", "lspNavigation", "lspInfo",
                        "lspEditing", "lspPresentation", "lspWorkspace", "lspNotebook", "lspComposite"])
    }

    func test_eachGroup_hasTheApprovedDefaultAndTools() {
        for (group, defaultOn, names) in expectedGroups {
            XCTAssertEqual(group.defaultEnabled, defaultOn, "\(group)")
            XCTAssertEqual(Set(group.toolNames), Set(names), "\(group)")
            XCTAssertEqual(group.toolNames.count, names.count, "\(group)")
        }
    }

    func test_groupForTool_mapsEveryApprovedTool_andNothingElse() {
        for (group, _, names) in expectedGroups {
            for name in names {
                XCTAssertEqual(MCPToolGroup.group(forTool: name), group, name)
            }
        }
        XCTAssertNil(MCPToolGroup.group(forTool: "lsp_nonexistent"))
        XCTAssertNil(MCPToolGroup.group(forTool: "ack_messages"))
        XCTAssertNil(MCPToolGroup.group(forTool: ""))
    }

    func test_groups_partitionAllTools_exactly() {
        let catalogue = MCPRouter.allTools.map(\.name)
        XCTAssertEqual(catalogue.count, 88)
        for name in catalogue {
            XCTAssertNotNil(MCPToolGroup.group(forTool: name), "tool \(name) has no group")
        }
        let grouped = MCPToolGroup.allCases.flatMap(\.toolNames)
        XCTAssertEqual(grouped.count, Set(grouped).count, "a tool is in two groups")
        XCTAssertEqual(Set(grouped), Set(catalogue), "groups and allTools differ")
    }

    func test_defaultOnGroups_total33Tools() {
        let onCount = MCPToolGroup.allCases.filter(\.defaultEnabled).map(\.toolNames.count).reduce(0, +)
        XCTAssertEqual(onCount, 33)
    }
}

final class MCPToolGroupSettingsTests: XCTestCase {

    private let suiteName = "com.calyx.tests.MCPToolGroupSettingsTests"
    private var tripwires: [StandardDefaultsTripwire] = []

    override func setUp() {
        super.setUp()
        tripwires = MCPToolGroup.allCases.map { StandardDefaultsTripwire(key: MCPToolGroupSettings.key(for: $0)) }
        MCPToolGroupSettings._testUseSuite(named: suiteName)
    }

    override func tearDown() {
        MCPToolGroupSettings._testTeardownSuite(named: suiteName)
        tripwires.forEach { $0.assertUnchanged() }
        tripwires = []
        super.tearDown()
    }

    func test_keys_areDistinctAndNamespaced() {
        let keys = MCPToolGroup.allCases.map(MCPToolGroupSettings.key(for:))
        XCTAssertEqual(Set(keys).count, keys.count)
        XCTAssertEqual(MCPToolGroupSettings.key(for: .lspBasic), "calyx.mcp.toolGroup.lspBasic.enabled")
    }

    func test_neverSet_eachGroupIsItsDefault() {
        for group in MCPToolGroup.allCases {
            XCTAssertEqual(MCPToolGroupSettings.isEnabled(group), group.defaultEnabled, "\(group)")
        }
        XCTAssertEqual(MCPToolGroupSettings.enabledGroups,
                       [.ipc, .terminal, .cockpit, .usage, .lspBasic, .lspSetup])
    }

    func test_setEnabled_roundTrips_bothDirections() {
        MCPToolGroupSettings.setEnabled(true, for: .lspComposite)
        MCPToolGroupSettings.setEnabled(false, for: .ipc)
        XCTAssertTrue(MCPToolGroupSettings.isEnabled(.lspComposite))
        XCTAssertFalse(MCPToolGroupSettings.isEnabled(.ipc))
        XCTAssertTrue(MCPToolGroupSettings.enabledGroups.contains(.lspComposite))
        XCTAssertFalse(MCPToolGroupSettings.enabledGroups.contains(.ipc))

        MCPToolGroupSettings.setEnabled(false, for: .lspComposite)
        MCPToolGroupSettings.setEnabled(true, for: .ipc)
        XCTAssertFalse(MCPToolGroupSettings.isEnabled(.lspComposite))
        XCTAssertTrue(MCPToolGroupSettings.isEnabled(.ipc))
    }

    func test_freshSuite_doesNotLeakPreviousSuiteState() {
        MCPToolGroupSettings.setEnabled(true, for: .lspNotebook)
        MCPToolGroupSettings._testTeardownSuite(named: suiteName)
        MCPToolGroupSettings._testUseSuite(named: suiteName)
        XCTAssertFalse(MCPToolGroupSettings.isEnabled(.lspNotebook))
    }
}

final class MCPToolGroupRouterTests: XCTestCase {

    private let defaultOn: Set<MCPToolGroup> = [.ipc, .terminal, .cockpit, .usage, .lspBasic, .lspSetup]

    func test_toolsList_defaultGroups_isExactlyThe33DefaultTools_inCatalogueOrder() throws {
        let names = try listedNames(MCPRouter.buildToolsListResponse(id: .int(1), enabledGroups: defaultOn))
        let defaultNames = Set(expectedGroups.filter(\.1).flatMap(\.2))
        XCTAssertEqual(names.count, 33)
        XCTAssertEqual(names, MCPRouter.allTools.map(\.name).filter(defaultNames.contains))
    }

    func test_toolsList_allGroups_isTheWholeCatalogue() throws {
        let names = try listedNames(
            MCPRouter.buildToolsListResponse(id: .int(1), enabledGroups: Set(MCPToolGroup.allCases)))
        XCTAssertEqual(names, MCPRouter.allTools.map(\.name))
    }

    func test_toolsList_onlyComposite_isTheSixCompositeTools() throws {
        let names = try listedNames(MCPRouter.buildToolsListResponse(id: .int(1), enabledGroups: [.lspComposite]))
        XCTAssertEqual(names, ["lsp_batch", "lsp_hover_bundle", "lsp_symbol_walk", "lsp_global_workspace_symbol",
                               "lsp_cross_workspace_definition", "lsp_diagnostics_diff"]
            .sorted { a, b in
                let order = MCPRouter.allTools.map(\.name)
                return order.firstIndex(of: a)! < order.firstIndex(of: b)!
            })
    }

    func test_toolsList_noGroups_isEmpty() throws {
        XCTAssertEqual(try listedNames(MCPRouter.buildToolsListResponse(id: .int(1), enabledGroups: [])), [])
    }

    private func paragraphs(_ groups: Set<MCPToolGroup>, peerID: UUID? = nil) throws -> [String] {
        try instructionsText(MCPRouter.buildInitializeResponse(id: .int(1), peerID: peerID, enabledGroups: groups))
            .components(separatedBy: "\n\n")
    }

    private func has(_ paras: [String], _ marker: String) -> Bool {
        paras.contains { $0.contains(marker) }
    }

    func test_instructions_allGroups_carryEveryFamilyParagraph() throws {
        for peer in [nil, UUID()] as [UUID?] {
            let p = try paragraphs(Set(MCPToolGroup.allCases), peerID: peer)
            XCTAssertTrue(has(p, "LSP tools (lsp_*)"))
            XCTAssertTrue(has(p, "terminal_*"))
            XCTAssertTrue(has(p, "shell integration"))
            XCTAssertTrue(has(p, "pane_list"))
            XCTAssertTrue(has(p, "pane_run"))
            XCTAssertTrue(has(p, "usage_report"))
            XCTAssertTrue(has(p, "list_peers"))
        }
    }

    func test_instructions_noGroups_keepOnlyOpeningConnectionLine() throws {
        for peer in [nil, UUID()] as [UUID?] {
            let p = try paragraphs([], peerID: peer)
            XCTAssertTrue(has(p, "You are connected to Calyx IPC"))
            XCTAssertFalse(has(p, "register_peer"))
            XCTAssertFalse(has(p, "receive_messages"))
            XCTAssertFalse(has(p, "list_peers"))
            XCTAssertFalse(has(p, "broadcast"))
            XCTAssertFalse(has(p, "lsp_"))
            XCTAssertFalse(has(p, "terminal_"))
            XCTAssertFalse(has(p, "pane_list"))
            XCTAssertFalse(has(p, "pane_run"))
            XCTAssertFalse(has(p, "usage_"))
        }
    }

    func test_instructions_anyLSPGroupAlone_carriesLSPParagraph_only() throws {
        let lspGroups: [MCPToolGroup] = [.lspBasic, .lspSetup, .lspNavigation, .lspInfo, .lspEditing,
                                         .lspPresentation, .lspWorkspace, .lspNotebook, .lspComposite]
        for group in lspGroups {
            let p = try paragraphs([group])
            XCTAssertTrue(has(p, "lsp_*"), "\(group)")
            XCTAssertFalse(has(p, "terminal_*"), "\(group)")
            XCTAssertFalse(has(p, "pane_list"), "\(group)")
            XCTAssertFalse(has(p, "usage_report"), "\(group)")
        }
    }

    func test_instructions_eachNonLSPFamily_followsItsGroup() throws {
        let terminal = try paragraphs([.terminal])
        XCTAssertTrue(has(terminal, "terminal_*"))
        XCTAssertTrue(has(terminal, "shell integration"))
        XCTAssertFalse(has(terminal, "LSP tools (lsp_*)"))
        XCTAssertFalse(has(terminal, "pane_list"))
        XCTAssertFalse(has(terminal, "usage_report"))

        let cockpit = try paragraphs([.cockpit])
        XCTAssertTrue(has(cockpit, "pane_list"))
        XCTAssertTrue(has(cockpit, "pane_run"))
        XCTAssertFalse(has(cockpit, "LSP tools (lsp_*)"))
        XCTAssertFalse(has(cockpit, "terminal_*"))
        XCTAssertFalse(has(cockpit, "usage_report"))

        let usage = try paragraphs([.usage])
        XCTAssertTrue(has(usage, "usage_report"))
        XCTAssertFalse(has(usage, "LSP tools (lsp_*)"))
        XCTAssertFalse(has(usage, "terminal_*"))
        XCTAssertFalse(has(usage, "pane_list"))
    }

    func test_instructions_ipcDisabled_dropPeerGuidance_keepOtherFamilies() throws {
        let allButIPC = Set(MCPToolGroup.allCases).subtracting([.ipc])
        for peer in [nil, UUID()] as [UUID?] {
            let p = try paragraphs(allButIPC, peerID: peer)
            XCTAssertFalse(has(p, "register_peer"))
            XCTAssertFalse(has(p, "receive_messages"))
            XCTAssertFalse(has(p, "list_peers"))
            XCTAssertFalse(has(p, "broadcast"))
            XCTAssertTrue(has(p, "LSP tools (lsp_*)"))
            XCTAssertTrue(has(p, "terminal_*"))
            XCTAssertTrue(has(p, "shell integration"))
            XCTAssertTrue(has(p, "pane_list"))
            XCTAssertTrue(has(p, "pane_run"))
            XCTAssertTrue(has(p, "usage_report"))
        }
    }

    func test_instructions_allGroups_mentionRegisterPeer() throws {
        let p = try paragraphs(Set(MCPToolGroup.allCases))
        XCTAssertTrue(has(p, "register_peer"))
    }

    private func toolNamesMentioned(in text: String) throws -> [String] {
        try MCPRouter.allTools.map(\.name).filter { name in
            let regex = try NSRegularExpression(pattern: "\\b" + NSRegularExpression.escapedPattern(for: name) + "\\b")
            return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
    }

    func test_toolNamesMentioned_matchesWholeNamesOnly() throws {
        XCTAssertEqual(try toolNamesMentioned(in: "use lsp_hover_bundle here"), ["lsp_hover_bundle"])
        XCTAssertEqual(try toolNamesMentioned(in: "use lsp_hover / lsp_definition."), ["lsp_hover", "lsp_definition"])
    }

    func test_instructions_neverNameADisabledTool() throws {
        var cases: [(String, Set<MCPToolGroup>)] = [
            ("default", defaultOn), ("none", []), ("all", Set(MCPToolGroup.allCases)),
        ]
        cases += MCPToolGroup.allCases.map { ("only \($0.rawValue)", [$0]) }
        XCTAssertEqual(cases.count, 16)
        for (label, groups) in cases {
            for peer in [nil, UUID()] as [UUID?] {
                let text = try instructionsText(
                    MCPRouter.buildInitializeResponse(id: .int(1), peerID: peer, enabledGroups: groups))
                for name in try toolNamesMentioned(in: text) {
                    let group = MCPToolGroup.group(forTool: name)
                    XCTAssertTrue(group.map(groups.contains) ?? false,
                                  "\(label) peer=\(String(describing: peer)): instructions name \(name) of disabled group \(String(describing: group))")
                }
            }
        }
    }

    func test_instructions_allGroups_matchesTodaysText() throws {
        let all = try instructionsText(
            MCPRouter.buildInitializeResponse(id: .int(1), peerID: nil, enabledGroups: Set(MCPToolGroup.allCases)))
        XCTAssertEqual(all, MCPRouter.instructions)
    }
}

@MainActor
final class CalyxMCPServerToolGroupTests: XCTestCase {

    private let suiteName = "com.calyx.tests.CalyxMCPServerToolGroupTests"
    private var server: CalyxMCPServer!
    private var agentEndpointDir: String!
    private let testToken = "test-token-tool-groups"

    override func setUp() async throws {
        try await super.setUp()
        MCPToolGroupSettings._testUseSuite(named: suiteName)
        agentEndpointDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CalyxMCPServerToolGroupTests-\(UUID().uuidString)").path
        server = CalyxMCPServer(agentEndpointDirectory: agentEndpointDir)
        server.agentRegistry = AgentRegistry()
        server._testSetToken(testToken)
    }

    override func tearDown() async throws {
        server?.usageBridge = nil
        server?.stop()
        server = nil
        if let agentEndpointDir { try? FileManager.default.removeItem(atPath: agentEndpointDir) }
        agentEndpointDir = nil
        MCPToolGroupSettings._testTeardownSuite(named: suiteName)
        try await super.tearDown()
    }

    private func request(method: String, params: [String: Any]? = nil) throws -> HTTPRequest {
        var object: [String: Any] = ["jsonrpc": "2.0", "id": 7, "method": method]
        if let params { object["params"] = params }
        return HTTPRequest(
            method: "POST", path: "/mcp",
            headers: ["Authorization": "Bearer \(testToken)", "Content-Type": "application/json"],
            body: try JSONSerialization.data(withJSONObject: object))
    }

    private func routedNames() async throws -> [String] {
        let response = await server.route(request: try request(method: "tools/list"))
        XCTAssertEqual(response.statusCode, 200)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(response.body)) as? [String: Any])
        let tools = try XCTUnwrap((json["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        return tools.compactMap { $0["name"] as? String }
    }

    private func call(_ name: String) async throws -> (text: String, isError: Bool) {
        let response = await server.route(
            request: try request(method: "tools/call", params: ["name": name, "arguments": [String: Any]()]))
        XCTAssertEqual(response.statusCode, 200)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(response.body)) as? [String: Any])
        let result = try XCTUnwrap(json["result"] as? [String: Any], "\(json)")
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        let text = try XCTUnwrap(content.first?["text"] as? String)
        return (text, try XCTUnwrap(result["isError"] as? Bool))
    }

    func test_routedToolsList_neverSetSettings_isThe33DefaultTools() async throws {
        let names = try await routedNames()
        let defaultNames = Set(expectedGroups.filter(\.1).flatMap(\.2))
        XCTAssertEqual(names, MCPRouter.allTools.map(\.name).filter(defaultNames.contains))
    }

    func test_routedToolsList_followsSettingChanges() async throws {
        MCPToolGroupSettings.setEnabled(true, for: .lspComposite)
        MCPToolGroupSettings.setEnabled(false, for: .usage)
        let names = try await routedNames()
        XCTAssertEqual(names.count, 33 + 6 - 1)
        XCTAssertTrue(names.contains("lsp_batch"))
        XCTAssertFalse(names.contains("usage_report"))
    }

    func test_routedInitialize_followsSettings() async throws {
        MCPToolGroupSettings.setEnabled(false, for: .usage)
        let response = await server.route(request: try request(method: "initialize", params: [
            "protocolVersion": "2024-11-05", "capabilities": [String: Any](),
            "clientInfo": ["name": "t", "version": "1"],
        ]))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(response.body)) as? [String: Any])
        let text = try XCTUnwrap((json["result"] as? [String: Any])?["instructions"] as? String)
        XCTAssertFalse(text.contains("usage_"))
        XCTAssertTrue(text.contains("lsp_*"))
    }

    func test_toolsCall_disabledGroup_isRefusedNamingTheGroupAndSettings_withoutDispatch() async throws {
        let (text, isError) = try await call("lsp_batch")
        XCTAssertTrue(isError)
        XCTAssertTrue(text.contains("lspComposite"), text)
        XCTAssertTrue(text.contains("Calyx Settings"), text)
        XCTAssertTrue(text.lowercased().contains("off"), text)
    }

    func test_toolsCall_disabledUsageGroup_doesNotReachTheBridge() async throws {
        let reached = OSAllocatedUnfairLock(initialState: false)
        server.usageBridge = MCPUsageBridge(
            isEnabled: { true },
            reports: { queries, _ in reached.withLock { $0 = true }; return queries.map { _ in [] } },
            currentSessionID: { _ in nil },
            now: { Date(timeIntervalSince1970: 1_790_936_849) },
            calendar: { Calendar(identifier: .gregorian) })
        MCPToolGroupSettings.setEnabled(false, for: .usage)
        let (text, isError) = try await call("usage_report")
        XCTAssertTrue(isError)
        XCTAssertTrue(text.contains("usage"), text)
        XCTAssertTrue(text.contains("Calyx Settings"), text)
        XCTAssertFalse(reached.withLock { $0 })
    }

    private func callBatch(_ entries: [(tool: String, params: [String: Any])]) async throws -> [[String: Any]] {
        let requests = entries.map { ["tool": $0.tool, "params": $0.params] as [String: Any] }
        let response = await server.route(request: try request(
            method: "tools/call", params: ["name": "lsp_batch", "arguments": ["requests": requests]]))
        XCTAssertEqual(response.statusCode, 200)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(response.body)) as? [String: Any])
        let result = try XCTUnwrap(json["result"] as? [String: Any], "\(json)")
        let text = try XCTUnwrap((result["content"] as? [[String: Any]])?.first?["text"] as? String)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]], text)
    }

    private func injectBridgeWithoutLanguageServer() {
        server._testInjectLSPBridge(MCPLSPBridge(
            service: LSPService(sessionFactory: StdioBackedLSPSessionFactory()),
            workspaceResolver: WorkspaceResolver(),
            diagnosticsStore: DiagnosticsStore()))
    }

    func test_lspBatch_disabledGroupEntry_isRejectedNamingGroup_enabledEntryStillProcessed() async throws {
        injectBridgeWithoutLanguageServer()
        MCPToolGroupSettings.setEnabled(true, for: .lspComposite)
        MCPToolGroupSettings.setEnabled(false, for: .lspWorkspace)
        for gatedTool in ["lsp_workspace_apply_edit", "lsp_did_delete_files"] {
            let entries = try await callBatch([(gatedTool, [:]), ("lsp_hover", [:])])
            XCTAssertEqual(entries.count, 2, "\(entries)")
            XCTAssertEqual(entries[0]["tool"] as? String, gatedTool)
            XCTAssertNil(entries[0]["result"], "\(entries[0])")
            let gatedError = (entries[0]["error"] as? String) ?? ""
            XCTAssertTrue(gatedError.contains("lspWorkspace"), gatedError)
            XCTAssertTrue(gatedError.contains("Calyx Settings"), gatedError)
            XCTAssertEqual(entries[1]["tool"] as? String, "lsp_hover")
            let otherError = (entries[1]["error"] as? String) ?? ""
            XCTAssertFalse(otherError.contains("Calyx Settings"), otherError)
            XCTAssertFalse(otherError.contains("tool group"), otherError)
            XCTAssertFalse(otherError.isEmpty && entries[1]["result"] == nil, "\(entries[1])")
        }
    }

    func test_lspBatch_enabledWorkspaceGroup_entryIsNotGated() async throws {
        injectBridgeWithoutLanguageServer()
        MCPToolGroupSettings.setEnabled(true, for: .lspComposite)
        MCPToolGroupSettings.setEnabled(true, for: .lspWorkspace)
        let entries = try await callBatch([("lsp_workspace_apply_edit", [:])])
        XCTAssertEqual(entries.count, 1, "\(entries)")
        let error = (entries[0]["error"] as? String) ?? ""
        XCTAssertFalse(error.contains("Calyx Settings"), error)
    }

    func test_toolsCall_enabledGroup_isNotRefused() async throws {
        MCPToolGroupSettings.setEnabled(true, for: .lspComposite)
        let (text, _) = try await call("lsp_batch")
        XCTAssertFalse(text.contains("Calyx Settings"), text)
    }
}
