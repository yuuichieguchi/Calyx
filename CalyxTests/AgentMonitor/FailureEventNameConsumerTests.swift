import XCTest
@testable import Calyx

private enum Dialect: CaseIterable, CustomStringConvertible {
    case momonga, grok

    var kind: String { self == .momonga ? "momonga" : "grok" }
    var description: String { kind }

    func payload(_ event: String, session: String = "s1", tool: String? = nil, child: String? = nil) -> String {
        switch self {
        case .momonga:
            var fields = ["\"hook_event_name\":\"\(event)\"", "\"session_id\":\"\(session)\"", "\"client_id\":\"c-\(session)\"",
                          "\"event_id\":\"\(MomongaEventIDs.next())\""]
            if event != "SessionStart", event != "SessionEnd" { fields.append("\"run_id\":\"r1\"") }
            if let tool { fields.append("\"tool_name\":\"\(tool)\"") }
            if let child { fields.append("\"agent_id\":\"\(child)\"") }
            return "{" + fields.joined(separator: ",") + "}"
        case .grok:
            var fields = ["\"hookEventName\":\"\(Self.grokName(event))\"", "\"sessionId\":\"\(session)\""]
            if let tool { fields.append("\"toolName\":\"\(tool)\"") }
            if let child { fields += ["\"subagentType\":\"general\"", "\"subagentId\":\"\(child)\""] }
            return "{" + fields.joined(separator: ",") + "}"
        }
    }

    private static func grokName(_ event: String) -> String {
        [
            "SessionStart": "session_start", "UserPromptSubmit": "user_prompt_submit",
            "PreToolUse": "pre_tool_use", "PostToolUse": "post_tool_use",
            "PostToolUseFailure": "post_tool_use_failure", "Stop": "stop",
            "StopFailure": "stop_failure", "StopCancelled": "stop_cancelled",
        ][event]!
    }
}

final class FailureEventNameSetsTests: XCTestCase {

    private func decode(_ json: String) throws -> AgentEvent {
        try XCTUnwrap(AgentEvent.decode(from: Data(json.utf8)), json)
    }

    func test_sharedSets_areExactlyTheSpecifiedNames() {
        XCTAssertEqual(AgentStateResolver.turnEndEventNames, ["Stop", "StopFailure", "StopCancelled"])
        XCTAssertEqual(AgentStateResolver.toolProgressEventNames, ["PreToolUse", "PostToolUse", "PostToolUseFailure"])
    }

    func test_decodedNames_areTheRealNames_forBothDialects() throws {
        for dialect in Dialect.allCases {
            for name in ["PostToolUseFailure", "StopFailure", "StopCancelled"] {
                XCTAssertEqual(try decode(dialect.payload(name)).hookEventName, name, "[\(dialect)] \(name)")
            }
        }
    }

    func test_resultingState_failureNamesMatchTheirSuccessCounterparts() throws {
        for dialect in Dialect.allCases {
            let postFailure = try decode(dialect.payload("PostToolUseFailure", tool: "Bash"))
            XCTAssertEqual(AgentStateResolver.resultingState(for: postFailure), .working, "[\(dialect)]")
            XCTAssertEqual(AgentStateResolver.resultingState(for: postFailure),
                           AgentStateResolver.resultingState(for: try decode(dialect.payload("PostToolUse", tool: "Bash"))))
            for name in ["StopFailure", "StopCancelled"] {
                let event = try decode(dialect.payload(name))
                XCTAssertEqual(AgentStateResolver.resultingState(for: event), .idle, "[\(dialect)] \(name)")
            }
        }
    }

    func test_peerIDLearning_onlyFromARealPostToolUse() throws {
        let failure = try decode(
            #"{"hook_event_name":"PostToolUseFailure","tool_name":"mcp__calyx-ipc__register_peer","tool_response":{"peerId":"P1"}}"#
        )
        XCTAssertNil(failure.ipcSelfPeerID)
        let success = try decode(
            #"{"hook_event_name":"PostToolUse","tool_name":"mcp__calyx-ipc__register_peer","tool_response":{"peerId":"P1"}}"#
        )
        XCTAssertEqual(success.ipcSelfPeerID, "P1")
    }

    func test_editedFilePaths_stayPreToolUseOnly() throws {
        let failure = try decode(
            #"{"hook_event_name":"PostToolUseFailure","tool_name":"Edit","tool_input":{"file_path":"/tmp/a.swift"}}"#
        )
        XCTAssertEqual(failure.editedFilePaths, [])
    }
}

@MainActor
final class FailureEventNameRoutingTests: XCTestCase {

    private var server: CalyxMCPServer!
    private var registry: AgentRegistry!
    private var approvalInbox: ApprovalInboxStore!
    private var agentEndpointDir: String!
    private let testToken = "failure-event-routing-token"

    override func setUp() {
        super.setUp()
        agentEndpointDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        server = CalyxMCPServer(agentEndpointDirectory: agentEndpointDir)
        registry = AgentRegistry()
        server.agentRegistry = registry
        approvalInbox = ApprovalInboxStore()
        server.approvalInbox = approvalInbox
        server._testSetToken(testToken)
    }

    override func tearDown() {
        server.stop()
        server = nil
        registry = nil
        approvalInbox = nil
        if let agentEndpointDir { try? FileManager.default.removeItem(atPath: agentEndpointDir) }
        agentEndpointDir = nil
        super.tearDown()
    }

    @discardableResult
    private func send(_ json: String, kind: String, surface: UUID) async -> HTTPResponse {
        await server.route(request: HTTPRequest(
            method: "POST", path: "/agent-event",
            headers: [
                "Authorization": "Bearer \(testToken)",
                "X-Calyx-Surface-ID": surface.uuidString,
                "X-Calyx-Agent-Kind": kind,
            ],
            body: Data(json.utf8)
        ))
    }

    private func submitPending(kind: String, surface: UUID) {
        approvalInbox.submit(ApprovalRequest(
            id: UUID(),
            source: .agentHook(toolName: "Bash", kind: kind, summary: "ls", offers: .none),
            targetSurfaceID: surface, payload: "", createdAt: Date()
        ))
    }

    func test_turnEndVariants_clearTheCurrentTool_likeStop() async {
        for dialect in Dialect.allCases {
            for name in ["Stop", "StopFailure", "StopCancelled"] {
                let surface = UUID()
                await send(dialect.payload("SessionStart"), kind: dialect.kind, surface: surface)
                await send(dialect.payload("PreToolUse", tool: "Bash"), kind: dialect.kind, surface: surface)
                XCTAssertEqual(registry.entries[surface]?.currentToolName, "Bash", "[\(dialect), \(name)] precondition")
                await send(dialect.payload(name), kind: dialect.kind, surface: surface)
                XCTAssertNil(registry.entries[surface]?.currentToolName, "[\(dialect), \(name)]")
                XCTAssertEqual(registry.entries[surface]?.state, .idle, "[\(dialect), \(name)]")
            }
        }
    }

    func test_postToolUseFailure_keepsTheRowWorking_likePostToolUse() async {
        for dialect in Dialect.allCases {
            for name in ["PostToolUse", "PostToolUseFailure"] {
                let surface = UUID()
                await send(dialect.payload("SessionStart"), kind: dialect.kind, surface: surface)
                await send(dialect.payload("PreToolUse", tool: "Bash"), kind: dialect.kind, surface: surface)
                await send(dialect.payload(name, tool: "Bash"), kind: dialect.kind, surface: surface)
                XCTAssertEqual(registry.entries[surface]?.state, .working, "[\(dialect), \(name)]")
            }
        }
    }

    func test_postToolUseFailure_isForwardMovingOnASessionMismatch_likePostToolUse() async {
        for dialect in Dialect.allCases {
            for name in ["PostToolUse", "PostToolUseFailure"] {
                let surface = UUID()
                await send(dialect.payload("SessionStart", session: "s1-old"), kind: dialect.kind, surface: surface)
                await send(dialect.payload("Stop", session: "s1-old"), kind: dialect.kind, surface: surface)
                await send(dialect.payload(name, session: "s2-new", tool: "Bash"), kind: dialect.kind, surface: surface)
                XCTAssertEqual(registry.entries[surface]?.sessionID, "s2-new", "[\(dialect), \(name)]")
                XCTAssertEqual(registry.entries[surface]?.state, .working, "[\(dialect), \(name)]")
            }
        }
    }

    func test_childPostToolUseFailure_updatesTheChildsLastTool_likePostToolUse() async {
        for dialect in Dialect.allCases {
            for name in ["PostToolUse", "PostToolUseFailure"] {
                let surface = UUID()
                await send(dialect.payload("SessionStart"), kind: dialect.kind, surface: surface)
                await send(dialect.payload("UserPromptSubmit"), kind: dialect.kind, surface: surface)
                await send(dialect.payload("PreToolUse", tool: "Read", child: "c1"), kind: dialect.kind, surface: surface)
                await send(dialect.payload(name, tool: "Edit", child: "c1"), kind: dialect.kind, surface: surface)
                let child = registry.subagentRegistry.children(of: surface).first { $0.agentID == "c1" }
                XCTAssertEqual(child?.lastToolName, "Edit", "[\(dialect), \(name)]")
                XCTAssertEqual(child?.state, .working, "[\(dialect), \(name)]")
            }
        }
    }

    func test_turnEndVariants_expirePendingApprovals_forGrokAndClaudeCode() async {
        let cases: [(kind: String, payload: (String) -> String)] = [
            ("grok", { Dialect.grok.payload($0) }),
            ("claude-code", { Dialect.momonga.payload($0) }),
        ]
        for (kind, payload) in cases {
            for name in ["Stop", "StopFailure", "StopCancelled"] {
                let surface = UUID()
                await send(payload("SessionStart"), kind: kind, surface: surface)
                submitPending(kind: kind, surface: surface)
                XCTAssertEqual(approvalInbox.pending.filter { $0.targetSurfaceID == surface }.count, 1, "precondition")
                await send(payload(name), kind: kind, surface: surface)
                XCTAssertEqual(registry.entries[surface]?.state, .idle, "[\(kind), \(name)] precondition: idle")
                XCTAssertTrue(approvalInbox.pending.filter { $0.targetSurfaceID == surface }.isEmpty, "[\(kind), \(name)]")
            }
        }
    }

    func test_turnEndVariants_neverExpirePendingApprovals_forMomonga() async {
        for name in ["Stop", "StopFailure", "StopCancelled"] {
            let surface = UUID()
            await send(Dialect.momonga.payload("SessionStart"), kind: "momonga", surface: surface)
            submitPending(kind: "momonga", surface: surface)
            await send(Dialect.momonga.payload(name), kind: "momonga", surface: surface)
            XCTAssertEqual(registry.entries[surface]?.state, .idle, "[\(name)] precondition: idle")
            XCTAssertEqual(approvalInbox.pending.filter { $0.targetSurfaceID == surface }.count, 1, name)
        }
    }

    func test_grokRawPayloads_endToEnd_keepTodaysBehaviour() async {
        for raw in ["stop_failure", "stop_cancelled"] {
            let surface = UUID()
            await send(#"{"hookEventName":"session_start","sessionId":"g1"}"#, kind: "grok", surface: surface)
            await send(#"{"hookEventName":"user_prompt_submit","sessionId":"g1"}"#, kind: "grok", surface: surface)
            submitPending(kind: "grok", surface: surface)
            let response = await send("{\"hookEventName\":\"\(raw)\",\"sessionId\":\"g1\"}", kind: "grok", surface: surface)
            XCTAssertEqual(response.statusCode, 204, raw)
            XCTAssertEqual(registry.entries[surface]?.state, .idle, raw)
            XCTAssertTrue(approvalInbox.pending.filter { $0.targetSurfaceID == surface }.isEmpty, raw)
        }
        let surface = UUID()
        await send(#"{"hookEventName":"session_start","sessionId":"g1"}"#, kind: "grok", surface: surface)
        await send(#"{"hookEventName":"user_prompt_submit","sessionId":"g1"}"#, kind: "grok", surface: surface)
        await send(#"{"hookEventName":"post_tool_use_failure","sessionId":"g1","toolName":"read_file"}"#,
                   kind: "grok", surface: surface)
        XCTAssertEqual(registry.entries[surface]?.state, .working)
    }
}

@MainActor
final class GrokPascalCaseFailureNameTests: XCTestCase {

    private var server: CalyxMCPServer!
    private var registry: AgentRegistry!
    private var approvalInbox: ApprovalInboxStore!
    private var agentEndpointDir: String!
    private let testToken = "grok-pascal-failure-token"

    override func setUp() {
        super.setUp()
        agentEndpointDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        server = CalyxMCPServer(agentEndpointDirectory: agentEndpointDir)
        registry = AgentRegistry()
        server.agentRegistry = registry
        approvalInbox = ApprovalInboxStore()
        server.approvalInbox = approvalInbox
        server._testSetToken(testToken)
    }

    override func tearDown() {
        server.stop()
        server = nil
        registry = nil
        approvalInbox = nil
        if let agentEndpointDir { try? FileManager.default.removeItem(atPath: agentEndpointDir) }
        agentEndpointDir = nil
        super.tearDown()
    }

    @discardableResult
    private func send(_ json: String, surface: UUID) async -> HTTPResponse {
        await server.route(request: HTTPRequest(
            method: "POST", path: "/agent-event",
            headers: [
                "Authorization": "Bearer \(testToken)",
                "X-Calyx-Surface-ID": surface.uuidString,
                "X-Calyx-Agent-Kind": "grok",
            ],
            body: Data(json.utf8)
        ))
    }

    func test_decode_pascalCaseFailureNames_passThroughUnchanged() throws {
        for name in ["StopFailure", "StopCancelled", "PostToolUseFailure"] {
            let event = try XCTUnwrap(AgentEvent.decode(from: Data(
                "{\"hookEventName\":\"\(name)\",\"sessionId\":\"g1\",\"toolName\":\"read_file\"}".utf8
            )))
            XCTAssertEqual(event.hookEventName, name)
            XCTAssertEqual(event.sessionID, "g1", name)
        }
    }

    func test_route_pascalCaseTurnEnds_settleIdle_clearTool_andExpireApprovals() async {
        for name in ["StopFailure", "StopCancelled"] {
            let surface = UUID()
            await send(#"{"hookEventName":"session_start","sessionId":"g1"}"#, surface: surface)
            await send(#"{"hookEventName":"pre_tool_use","sessionId":"g1","toolName":"read_file"}"#, surface: surface)
            XCTAssertEqual(registry.entries[surface]?.currentToolName, "read_file", "[\(name)] precondition")
            approvalInbox.submit(ApprovalRequest(
                id: UUID(),
                source: .agentHook(toolName: "Bash", kind: "grok", summary: "ls", offers: .none),
                targetSurfaceID: surface, payload: "", createdAt: Date()
            ))

            let response = await send("{\"hookEventName\":\"\(name)\",\"sessionId\":\"g1\"}", surface: surface)

            XCTAssertEqual(response.statusCode, 204, name)
            XCTAssertEqual(registry.entries[surface]?.state, .idle, name)
            XCTAssertNil(registry.entries[surface]?.currentToolName, name)
            XCTAssertTrue(approvalInbox.pending.filter { $0.targetSurfaceID == surface }.isEmpty, name)
        }
    }

    func test_route_pascalCasePostToolUseFailure_keepsWorking() async {
        let surface = UUID()
        await send(#"{"hookEventName":"session_start","sessionId":"g1"}"#, surface: surface)
        await send(#"{"hookEventName":"pre_tool_use","sessionId":"g1","toolName":"read_file"}"#, surface: surface)
        await send(#"{"hookEventName":"PostToolUseFailure","sessionId":"g1","toolName":"read_file"}"#, surface: surface)
        XCTAssertEqual(registry.entries[surface]?.state, .working)
    }

    func test_route_pascalCasePostToolUseFailure_isForwardMovingOnASessionMismatch() async {
        let surface = UUID()
        await send(#"{"hookEventName":"session_start","sessionId":"old"}"#, surface: surface)
        await send(#"{"hookEventName":"stop","sessionId":"old"}"#, surface: surface)
        await send(#"{"hookEventName":"PostToolUseFailure","sessionId":"new","toolName":"read_file"}"#, surface: surface)
        XCTAssertEqual(registry.entries[surface]?.sessionID, "new")
        XCTAssertEqual(registry.entries[surface]?.state, .working)
    }

    func test_route_pascalCasePostToolUseFailure_isChildToolProgress() async {
        let surface = UUID()
        await send(#"{"hookEventName":"session_start","sessionId":"g1"}"#, surface: surface)
        await send(#"{"hookEventName":"user_prompt_submit","sessionId":"g1"}"#, surface: surface)
        await send(#"{"hookEventName":"pre_tool_use","sessionId":"g1","toolName":"read_file","subagentType":"general","subagentId":"c1"}"#,
                   surface: surface)
        await send(#"{"hookEventName":"PostToolUseFailure","sessionId":"g1","toolName":"edit_file","subagentType":"general","subagentId":"c1"}"#,
                   surface: surface)
        let child = registry.subagentRegistry.children(of: surface).first { $0.agentID == "c1" }
        XCTAssertEqual(child?.lastToolName, "edit_file")
        XCTAssertEqual(child?.state, .working)
    }
}
