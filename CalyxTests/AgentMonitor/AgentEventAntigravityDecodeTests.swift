//
//  AgentEventAntigravityDecodeTests.swift
//  CalyxTests
//
//  Coverage for AgentEvent.decode(from:)'s Google Antigravity payload
//  shape. Antigravity's hook stdin is camelCase protojson with
//  PascalCase event values: `hookEventName`, `conversationId`,
//  `workspacePaths`, `toolCall.{name,args}`, `error` and
//  `terminationReason`. The decoder tells it apart from Grok's
//  camelCase envelope (snake_case event values, `sessionId`,
//  `toolName`, `toolInput`) and normalizes it onto the event vocabulary
//  `AgentStateResolver` reads.
//

import XCTest
@testable import Calyx

final class AgentEventAntigravityDecodeTests: XCTestCase {

    // MARK: - Helpers

    private func decode(_ payload: String, file: StaticString = #filePath, line: UInt = #line) throws -> AgentEvent {
        try XCTUnwrap(AgentEvent.decode(from: Data(payload.utf8)), "payload must decode", file: file, line: line)
    }

    // MARK: - Kind

    func test_kind_isAntigravity_andDisplaysAsAntigravity() {
        XCTAssertEqual(AgentEntry.antigravityKind, "antigravity")
        XCTAssertEqual(AgentEntry.displayName(forKind: AgentEntry.antigravityKind), "Antigravity")
    }

    // MARK: - Event name mapping

    func test_sessionStart_mapsToSessionStart_withConversationIDAsSession() throws {
        let event = try decode("""
        {"hookEventName":"SessionStart","conversationId":"conv-1","cwd":"/repo","workspacePaths":["/other"]}
        """)

        XCTAssertEqual(event.hookEventName, "SessionStart")
        XCTAssertEqual(event.sessionID, "conv-1")
        XCTAssertEqual(event.cwd, "/repo", "cwd wins over workspacePaths")
        XCTAssertFalse(event.isSubagentEvent)
        XCTAssertNil(event.ipcSelfPeerID)
    }

    func test_preInvocation_mapsToUserPromptSubmit() throws {
        let event = try decode(#"{"hookEventName":"PreInvocation","conversationId":"conv-1","invocationNum":1}"#)

        XCTAssertEqual(event.hookEventName, "UserPromptSubmit")
    }

    func test_postInvocation_mapsToPostToolUse() throws {
        let event = try decode(#"{"hookEventName":"PostInvocation","conversationId":"conv-1"}"#)

        XCTAssertEqual(event.hookEventName, "PostToolUse")
    }

    func test_preToolUse_mapsToPreToolUse() throws {
        let event = try decode("""
        {"hookEventName":"PreToolUse","conversationId":"conv-1",
         "toolCall":{"id":"t1","name":"run_command","args":{"CommandLine":"npm test"}}}
        """)

        XCTAssertEqual(event.hookEventName, "PreToolUse")
        XCTAssertEqual(event.toolName, "run_command")
        XCTAssertEqual(event.toolSummary, "npm test")
    }

    func test_postToolUse_withoutError_mapsToPostToolUse() throws {
        let event = try decode(#"{"hookEventName":"PostToolUse","conversationId":"conv-1","toolCall":{"name":"run_command","args":{}}}"#)

        XCTAssertEqual(event.hookEventName, "PostToolUse")
    }

    func test_postToolUse_withError_mapsToPostToolUseFailure() throws {
        let event = try decode(#"{"hookEventName":"PostToolUse","conversationId":"conv-1","error":"exit status 1"}"#)

        XCTAssertEqual(event.hookEventName, "PostToolUseFailure")
    }

    func test_postToolUse_withEmptyError_isNotAFailure() throws {
        let event = try decode(#"{"hookEventName":"PostToolUse","conversationId":"conv-1","error":""}"#)

        XCTAssertEqual(event.hookEventName, "PostToolUse")
    }

    func test_stop_terminationReasons() throws {
        let cases: [(String?, String)] = [
            ("NO_TOOL_CALL", "Stop"),
            ("MAX_INVOCATIONS", "Stop"),
            ("ERROR", "StopFailure"),
            ("USER_CANCELED", "StopCancelled"),
            (nil, "Stop"),
        ]
        for (reason, expected) in cases {
            let reasonField = reason.map { #","terminationReason":"\#($0)""# } ?? ""
            let event = try decode(#"{"hookEventName":"Stop","conversationId":"conv-1"\#(reasonField)}"#)
            XCTAssertEqual(event.hookEventName, expected, "terminationReason \(reason ?? "nil")")
        }
    }

    func test_unknownFutureEvent_withConversationID_passesThroughVerbatim() throws {
        let event = try decode(#"{"hookEventName":"SomethingNew","conversationId":"conv-1"}"#)

        XCTAssertEqual(event.hookEventName, "SomethingNew")
        XCTAssertEqual(event.sessionID, "conv-1")
        XCTAssertNil(AgentStateResolver.resultingState(for: event), "an unknown event must change no state")
    }

    // MARK: - cwd

    func test_cwd_fallsBackToFirstWorkspacePath() throws {
        let event = try decode("""
        {"hookEventName":"SessionStart","conversationId":"c","workspacePaths":["","/first","/second"]}
        """)

        XCTAssertEqual(event.cwd, "/first")
    }

    func test_cwd_absent_isNil() throws {
        let event = try decode(#"{"hookEventName":"SessionStart","conversationId":"c"}"#)

        XCTAssertNil(event.cwd)
    }

    // MARK: - Tool summary

    func test_toolSummary_perTool() throws {
        let cases: [(name: String, args: String, summary: String?)] = [
            ("run_command", #"{"CommandLine":"git status --short"}"#, "git status --short"),
            ("write_file", #"{"Path":"/repo/a.swift","Content":"x"}"#, "/repo/a.swift"),
            ("edit_file", #"{"Path":"/repo/b.swift"}"#, "/repo/b.swift"),
            ("read_file", #"{"Path":"/repo/c.swift"}"#, "/repo/c.swift"),
            ("view_file", #"{"Path":"/repo/d.swift"}"#, "/repo/d.swift"),
            ("some_future_tool", #"{"pattern":"TODO"}"#, "pattern: TODO"),
        ]
        for testCase in cases {
            let event = try decode("""
            {"hookEventName":"PreToolUse","conversationId":"c",
             "toolCall":{"name":"\(testCase.name)","args":\(testCase.args)}}
            """)
            XCTAssertEqual(event.toolName, testCase.name)
            XCTAssertEqual(event.toolSummary, testCase.summary, testCase.name)
        }
    }

    func test_toolSummary_toolCallWithoutArgs_isNil() throws {
        let event = try decode(#"{"hookEventName":"PreToolUse","conversationId":"c","toolCall":{"name":"run_command"}}"#)

        XCTAssertEqual(event.toolName, "run_command")
        XCTAssertNil(event.toolSummary)
    }

    // MARK: - Edited files

    func test_editedFilePaths_preToolUse_writeAndEdit() throws {
        for name in ["write_file", "edit_file"] {
            let event = try decode("""
            {"hookEventName":"PreToolUse","conversationId":"c",
             "toolCall":{"name":"\(name)","args":{"Path":"/repo/a.swift"}}}
            """)
            XCTAssertEqual(event.editedFilePaths, ["/repo/a.swift"], name)
        }
    }

    func test_editedFilePaths_readTools_andPostToolUse_areEmpty() throws {
        let read = try decode("""
        {"hookEventName":"PreToolUse","conversationId":"c","toolCall":{"name":"read_file","args":{"Path":"/repo/a.swift"}}}
        """)
        XCTAssertEqual(read.editedFilePaths, [])

        let post = try decode("""
        {"hookEventName":"PostToolUse","conversationId":"c","toolCall":{"name":"write_file","args":{"Path":"/repo/a.swift"}}}
        """)
        XCTAssertEqual(post.editedFilePaths, [], "a PostToolUse names a call that already ran")
    }

    // MARK: - Non-interference

    func test_grokPayload_stillDecodesAsGrok() throws {
        let event = try decode(#"{"hookEventName":"pre_tool_use","sessionId":"g1","toolName":"run_terminal_command","toolInput":{"command":"ls"}}"#)

        XCTAssertEqual(event.hookEventName, "PreToolUse")
        XCTAssertEqual(event.sessionID, "g1")
        XCTAssertEqual(event.toolSummary, "ls")
    }

    func test_snakeCasePayload_carryingBothKeys_staysOnTheSnakeCasePath() throws {
        let event = try decode("""
        {"hook_event_name":"Stop","hookEventName":"PreInvocation","session_id":"s1","conversationId":"conv"}
        """)

        XCTAssertEqual(event.hookEventName, "Stop")
        XCTAssertEqual(event.sessionID, "s1")
    }

    func test_nonStringHookEventName_isRejected() {
        XCTAssertNil(AgentEvent.decode(from: Data(#"{"hookEventName":42,"conversationId":"c"}"#.utf8)))
    }

    // MARK: - Registry lifecycle

    @MainActor
    func test_lifecycle_drivesTheRowThroughIdleWorkingIdleDone() throws {
        let registry = AgentRegistry()
        let surface = UUID()
        func send(_ payload: String) throws {
            registry.handleHookEvent(try decode(payload), surfaceID: surface, kind: AgentEntry.antigravityKind)
        }

        try send(#"{"hookEventName":"SessionStart","conversationId":"conv-1","cwd":"/repo"}"#)
        XCTAssertEqual(registry.entries[surface]?.state, .idle)
        XCTAssertEqual(registry.entries[surface]?.kind, AgentEntry.antigravityKind)
        XCTAssertEqual(registry.entries[surface]?.sessionID, "conv-1")

        try send(#"{"hookEventName":"PreInvocation","conversationId":"conv-1","cwd":"/repo"}"#)
        XCTAssertEqual(registry.entries[surface]?.state, .working)

        try send(#"{"hookEventName":"PostToolUse","conversationId":"conv-1","cwd":"/repo","toolCall":{"name":"run_command","args":{}}}"#)
        XCTAssertEqual(registry.entries[surface]?.state, .working)

        try send(#"{"hookEventName":"PostInvocation","conversationId":"conv-1","cwd":"/repo"}"#)
        XCTAssertEqual(registry.entries[surface]?.state, .working)

        try send(#"{"hookEventName":"Stop","conversationId":"conv-1","cwd":"/repo","terminationReason":"NO_TOOL_CALL"}"#)
        XCTAssertEqual(registry.entries[surface]?.state, .idle)

        registry.handlePaneCommandFinished(surfaceID: surface)
        XCTAssertEqual(registry.entries[surface]?.state, .done)
    }

    @MainActor
    func test_lifecycle_sessionStartAfterDone_revivesTheRow() throws {
        let registry = AgentRegistry()
        let surface = UUID()
        registry.handleHookEvent(
            try decode(#"{"hookEventName":"SessionStart","conversationId":"conv-1"}"#),
            surfaceID: surface, kind: AgentEntry.antigravityKind
        )
        registry.handlePaneCommandFinished(surfaceID: surface)
        XCTAssertEqual(registry.entries[surface]?.state, .done, "precondition")

        registry.handleHookEvent(
            try decode(#"{"hookEventName":"SessionStart","conversationId":"conv-2"}"#),
            surfaceID: surface, kind: AgentEntry.antigravityKind
        )

        XCTAssertEqual(registry.entries[surface]?.state, .idle)
        XCTAssertEqual(registry.entries[surface]?.sessionID, "conv-2")
    }
}
