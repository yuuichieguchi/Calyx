//
//  SessionResumePlannerTests.swift
//  CalyxTests
//
//  Covers `SessionResumePlanner`: the pure-function layer
//  that formats an agent CLI's resume command and the meta-key
//  convention `AgentSessionMetaBridge` stores an agent session ID
//  under. No I/O — matches `SessionCommandSynthesizerTests`'s
//  pure-function test style.
//
//  Coverage:
//  - resumeCommand: correct `claude --resume <id>` shape for Claude
//    Code; `nil` for an unrecognized agent kind
//  - resumeCommand: `nil` when agentSessionID is empty
//  - initialInput: no trailing newline in "propose" mode
//    (autoExecute: false); trailing newline in "auto-execute" mode
//    (autoExecute: true)
//  - initialInput: `nil` when the underlying resumeCommand is `nil`
//  - encodeMetaKey/decodeMetaKey round-trip; decodeMetaKey rejects a
//    key without the "agent." namespace
//

import XCTest
@testable import Calyx

final class SessionResumePlannerTests: XCTestCase {

    // MARK: - resumeCommand

    func test_resumeCommand_claudeCode_buildsExpectedShape() {
        let command = SessionResumePlanner.resumeCommand(
            agentKind: AgentEntry.claudeCodeKind,
            agentSessionID: "abc-123-session-id"
        )

        XCTAssertEqual(command, "claude --resume abc-123-session-id",
                       "resumeCommand for Claude Code must be exactly 'claude --resume <id>'")
    }

    func test_resumeCommand_unrecognizedAgentKind_returnsNil() {
        let command = SessionResumePlanner.resumeCommand(agentKind: "some-unknown-cli", agentSessionID: "abc-123")

        XCTAssertNil(command, "An agent kind with no known resume command must return nil")
    }

    func test_resumeCommand_emptyAgentSessionID_returnsNil() {
        let command = SessionResumePlanner.resumeCommand(agentKind: AgentEntry.claudeCodeKind, agentSessionID: "")

        XCTAssertNil(command, "An empty/invalid agentSessionID must return nil, never a malformed command")
    }

    func test_resumeCommand_grok_buildsExpectedShape() {
        let command = SessionResumePlanner.resumeCommand(
            agentKind: AgentEntry.grokKind, agentSessionID: "abc-123"
        )

        XCTAssertEqual(command, "grok --resume abc-123",
                       "resumeCommand for Grok must be exactly 'grok --resume <id>'")
    }

    func test_resumeCommand_grok_emptyAgentSessionID_returnsNil() {
        let command = SessionResumePlanner.resumeCommand(agentKind: AgentEntry.grokKind, agentSessionID: "")

        XCTAssertNil(command, "Grok inherits the empty-session-ID rejection, never 'grok --resume '")
    }

    func test_resumeCommand_codex_stillHasNoResumeCommand() {
        XCTAssertNil(SessionResumePlanner.resumeCommand(agentKind: AgentEntry.codexKind, agentSessionID: "abc-123"),
                     "Adding Grok must not accidentally hand every remaining kind a resume command")
    }

    func test_resumeCommand_momonga_buildsExpectedShape() {
        XCTAssertEqual(
            SessionResumePlanner.resumeCommand(agentKind: "momonga", agentSessionID: "abc-123"),
            "momonga --resume abc-123"
        )
    }

    func test_resumeCommand_momonga_emptyAgentSessionID_returnsNil() {
        XCTAssertNil(SessionResumePlanner.resumeCommand(agentKind: "momonga", agentSessionID: ""))
    }

    func test_resumeCommand_antigravity_buildsExpectedShape() {
        XCTAssertEqual(
            SessionResumePlanner.resumeCommand(agentKind: AgentEntry.antigravityKind, agentSessionID: "abc-123"),
            "agy --resume abc-123"
        )
    }

    func test_resumeCommand_antigravity_emptyAgentSessionID_returnsNil() {
        XCTAssertNil(SessionResumePlanner.resumeCommand(agentKind: AgentEntry.antigravityKind, agentSessionID: ""))
    }

    func test_resumeCommand_omp_buildsExpectedShape() {
        XCTAssertEqual(
            SessionResumePlanner.resumeCommand(agentKind: AgentEntry.ompKind, agentSessionID: "abc-123"),
            "omp --resume abc-123"
        )
        XCTAssertNil(SessionResumePlanner.resumeCommand(agentKind: AgentEntry.ompKind, agentSessionID: ""))
    }

    func test_resumeCommand_codeBuddy_buildsExpectedShape() {
        XCTAssertEqual(
            SessionResumePlanner.resumeCommand(agentKind: AgentEntry.codeBuddyKind, agentSessionID: "abc-123"),
            "codebuddy --resume abc-123"
        )
        XCTAssertNil(SessionResumePlanner.resumeCommand(agentKind: AgentEntry.codeBuddyKind, agentSessionID: ""))
    }

    func test_resumeCommand_remainingKinds_stillHaveNoResumeCommand() {
        for kind in [AgentEntry.codexKind, AgentEntry.openCodeKind, AgentEntry.hermesKind, AgentEntry.piKind,
                     AgentEntry.dshKind, "Momonga", "momonga-code", "MomongaCode"] {
            XCTAssertNil(SessionResumePlanner.resumeCommand(agentKind: kind, agentSessionID: "abc-123"), kind)
        }
    }

    // MARK: - initialInput

    func test_initialInput_proposeMode_hasNoTrailingNewline() {
        let input = SessionResumePlanner.initialInput(
            agentKind: AgentEntry.claudeCodeKind, agentSessionID: "abc-123", autoExecute: false
        )

        XCTAssertEqual(input, "claude --resume abc-123",
                       "Propose mode (autoExecute: false) must inject the command with no trailing newline, " +
                       "so the user presses Return themselves")
    }

    func test_initialInput_autoExecuteMode_hasTrailingNewline() {
        let input = SessionResumePlanner.initialInput(
            agentKind: AgentEntry.claudeCodeKind, agentSessionID: "abc-123", autoExecute: true
        )

        XCTAssertEqual(input, "claude --resume abc-123\n",
                       "Auto-execute mode (autoExecute: true) must inject the command with a trailing newline")
    }

    func test_initialInput_unresolvableResumeCommand_returnsNil() {
        let input = SessionResumePlanner.initialInput(agentKind: "unknown-cli", agentSessionID: "abc-123", autoExecute: false)

        XCTAssertNil(input, "initialInput must be nil whenever the underlying resumeCommand is nil")
    }

    // MARK: - encodeMetaKey / decodeMetaKey

    func test_encodeMetaKey_claudeCode_producesNamespacedKey() {
        XCTAssertEqual(SessionResumePlanner.encodeMetaKey(kind: AgentEntry.claudeCodeKind), "agent.claude-code")
    }

    func test_decodeMetaKey_roundTripsWithEncodeMetaKey() {
        let key = SessionResumePlanner.encodeMetaKey(kind: AgentEntry.codexKind)

        XCTAssertEqual(SessionResumePlanner.decodeMetaKey(key), AgentEntry.codexKind,
                       "decodeMetaKey must invert encodeMetaKey for every kind")
    }

    func test_decodeMetaKey_keyWithoutAgentNamespace_returnsNil() {
        XCTAssertNil(SessionResumePlanner.decodeMetaKey("some.other.key"),
                    "A meta key outside the 'agent.' namespace must not be misparsed as an agent kind")
    }
}
