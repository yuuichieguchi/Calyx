import XCTest
@testable import Calyx

final class MomongaKindTests: XCTestCase {

    func test_momongaKind_isTheLowercaseWireValue() {
        XCTAssertEqual(AgentEntry.momongaKind, "momonga")
    }

    func test_displayName_momonga_isMomongaCode() {
        XCTAssertEqual(AgentEntry.displayName(forKind: "momonga"), "MomongaCode")
    }

    func test_displayName_existingKindsUnchanged() {
        XCTAssertEqual(AgentEntry.displayName(forKind: "claude-code"), "Claude Code")
        XCTAssertEqual(AgentEntry.displayName(forKind: "codex"), "Codex")
        XCTAssertEqual(AgentEntry.displayName(forKind: "opencode"), "OpenCode")
        XCTAssertEqual(AgentEntry.displayName(forKind: "hermes"), "Hermes Agent")
        XCTAssertEqual(AgentEntry.displayName(forKind: "grok"), "Grok")
        XCTAssertEqual(AgentEntry.displayName(forKind: "pi"), "pi")
        XCTAssertEqual(AgentEntry.displayName(forKind: "Momonga"), "Momonga")
    }

    func test_momongaConfigDirectory_productionRoot() {
        XCTAssertEqual(AgentToolPaths.momongaConfigDirectory(testRoot: nil), NSHomeDirectory() + "/.momonga")
    }

    func test_momongaConfigDirectory_withTestRoot() {
        XCTAssertEqual(AgentToolPaths.momongaConfigDirectory(testRoot: "/tmp/root"), "/tmp/root/.momonga")
    }

    func test_momongaConfigDirectory_zeroArgument_followsCalyxPathRootAndIsNotTheRealHome() {
        XCTAssertEqual(AgentToolPaths.momongaConfigDirectory,
                       AgentToolPaths.momongaConfigDirectory(testRoot: CalyxPathRoot.testRoot))
        XCTAssertNotEqual(AgentToolPaths.momongaConfigDirectory, NSHomeDirectory() + "/.momonga")
    }

    func test_momongaManagers_defaultPathsLiveUnderThePathRootScopedMomongaDirectory() {
        let root = AgentToolPaths.momongaConfigDirectory
        XCTAssertEqual(MomongaHooksConfigManager.defaultConfigPath, root + "/hooks/calyx.json")
        XCTAssertEqual(MomongaConfigManager.defaultConfigPath, root + "/mcp/calyx.json")
    }
}

final class MomongaEventNameTests: XCTestCase {

    private func decodedName(_ raw: String, extra: String = "") -> String? {
        AgentEvent.decode(from: Data("{\"hook_event_name\":\"\(raw)\",\"session_id\":\"s1\"\(extra)}".utf8))?.hookEventName
    }

    func test_failureAndStopVariants_keepTheirRealNames() {
        XCTAssertEqual(decodedName("StopFailure"), "StopFailure")
        XCTAssertEqual(decodedName("StopCancelled"), "StopCancelled")
        XCTAssertEqual(decodedName("PostToolUseFailure", extra: ",\"tool_name\":\"Bash\""), "PostToolUseFailure")
    }

    func test_otherNames_passThroughUnchanged() {
        for name in ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop", "SessionEnd",
                     "SubagentStart", "SubagentStop", "Notification", "PermissionRequest",
                     "stopfailure", "StopFailed", "Stop Failure", "PostToolUseFailures", "StopCancel", ""] {
            XCTAssertEqual(decodedName(name), name, name)
        }
    }

    func test_failureEvent_keepsItsOtherFields() throws {
        let event = try XCTUnwrap(AgentEvent.decode(from: Data(
            #"{"hook_event_name":"StopFailure","session_id":"abc","cwd":"/tmp/w","agent_id":"child-1"}"#.utf8
        )))
        XCTAssertEqual(event.hookEventName, "StopFailure")
        XCTAssertEqual(event.sessionID, "abc")
        XCTAssertEqual(event.cwd, "/tmp/w")
        XCTAssertEqual(event.agentID, "child-1")
    }
}

final class AgentPaneTitleTests: XCTestCase {

    func test_momongaTitles_areAgentTitles() {
        for title in [
            "repo - momonga",
            "⠋ repo - momonga",
            "✳ my project - momonga",
            "[ ! ] Action Required - repo - momonga",
            "[ . ] Action Required - repo - momonga",
            " - momonga",
            "\u{0600} - momonga",
            "repo\u{0600} - momonga",
            "\u{0600}repo - momonga",
            "repo\u{0301} - momonga",
        ] {
            XCTAssertTrue(AgentPaneTitle.isAgentTitle(title), title)
        }
    }

    func test_momongaElsewhereInTheTitle_isNotAnAgentTitle() {
        for title in [
            "momonga",
            "MomongaCode",
            "~/src/MomongaCode",
            "zsh - MomongaCode",
            "repo - momonga ",
            "repo - momongacode",
            "repo -momonga",
            "repo - momonga - zsh",
            "vim momonga.swift",
            "repo-momonga",
            "repo - Momonga",
            "repo - MOMONGA",
            "",
            "zsh",
            "npm run api",
        ] {
            XCTAssertFalse(AgentPaneTitle.isAgentTitle(title), title)
        }
    }

    func test_existingSubstringRules_stillMatchCaseInsensitively() {
        for title in [
            "claude", "✳ Claude Code", "my-CLAUDE-session",
            "codex", "Codex CLI", "repo (CODEX)",
            "opencode", "OpenCode - repo",
            "hermes", "Hermes Agent",
            "grok", "GROK repo",
            "momonga in claude",
            "MomongaCode codex",
        ] {
            XCTAssertTrue(AgentPaneTitle.isAgentTitle(title), title)
        }
    }

    func test_piIsStillNotMatchedFromTitles() {
        XCTAssertFalse(AgentPaneTitle.isAgentTitle("pi"))
        XCTAssertFalse(AgentPaneTitle.isAgentTitle("npm run api"))
    }
}

final class MomongaApprovalPolicyTests: XCTestCase {

    private func decodedObject(_ data: Data?) throws -> NSDictionary {
        let data = try XCTUnwrap(data)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    func test_body_momonga_allowed_isTheCodexAllowEnvelope() throws {
        let expected: NSDictionary = [
            "hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": ["behavior": "allow"]],
        ]
        XCTAssertEqual(try decodedObject(AgentHookPermissionResponse.body(kind: "momonga", decision: .allowed)), expected)
    }

    func test_body_momonga_denied_isTheCodexDenyEnvelope() throws {
        let expected: NSDictionary = [
            "hookSpecificOutput": [
                "hookEventName": "PermissionRequest",
                "decision": ["behavior": "deny", "message": "Denied from the Calyx approval inbox."],
            ],
        ]
        XCTAssertEqual(
            try decodedObject(AgentHookPermissionResponse.body(kind: "momonga", decision: .denied(.userRejected))),
            expected
        )
    }

    func test_body_momonga_matchesCodexByteForByte_forAllowAndDeny() {
        for decision: ApprovalDecision in [.allowed, .denied(.userRejected)] {
            XCTAssertEqual(AgentHookPermissionResponse.body(kind: "momonga", decision: decision),
                           AgentHookPermissionResponse.body(kind: "codex", decision: decision))
        }
    }

    func test_body_momonga_otherDecisions_areNil() {
        let offer = AgentPermissionOffer(label: "x", entryJSON: Data(#"{"type":"addDirectories"}"#.utf8))
        for decision: ApprovalDecision in [
            .expired, .dismissed, .allowedForView, .allowedWithPermissions(offer), .interrupted(.chatAboutQuestion),
        ] {
            XCTAssertNil(AgentHookPermissionResponse.body(kind: "momonga", decision: decision), "\(decision)")
        }
    }

    func test_cliKeepsOwnPrompt_momonga_isTrue() {
        XCTAssertTrue(AgentHookPermissionResponse.cliKeepsOwnPrompt(kind: "momonga"))
        XCTAssertFalse(AgentHookPermissionResponse.cliKeepsOwnPrompt(kind: "Momonga"))
    }

    func test_expiresPendingOnStop_falseOnlyForMomonga() {
        XCTAssertFalse(ApprovalHookEvent.expiresPendingOnStop(kind: "momonga"))
        for kind in ["claude-code", "codex", "opencode", "hermes", "grok", "pi", "Momonga", "unknown"] {
            XCTAssertTrue(ApprovalHookEvent.expiresPendingOnStop(kind: kind), kind)
        }
    }
}
