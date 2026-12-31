import XCTest
@testable import Calyx

final class IPCConfigManagerTests: XCTestCase {

    // MARK: - IPCConfigResult.anySucceeded

    func test_anySucceeded_bothSuccess() {
        let result = IPCConfigResult(
            claudeCode: .success,
            codex: .success,
            openCode: .skipped(reason: "not installed"),
            hermes: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed")
        )
        XCTAssertTrue(result.anySucceeded)
    }

    func test_anySucceeded_oneSuccess() {
        let result = IPCConfigResult(
            claudeCode: .success,
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            hermes: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed")
        )
        XCTAssertTrue(result.anySucceeded)
    }

    func test_anySucceeded_otherSuccess() {
        let result = IPCConfigResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .success,
            openCode: .skipped(reason: "not installed"),
            hermes: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed")
        )
        XCTAssertTrue(result.anySucceeded)
    }

    func test_anySucceeded_noneSuccess() {
        let result = IPCConfigResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            hermes: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed")
        )
        XCTAssertFalse(result.anySucceeded)
    }

    func test_anySucceeded_failedAndSkipped() {
        let error = NSError(domain: "test", code: 1)
        let result = IPCConfigResult(
            claudeCode: .failed(error),
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            hermes: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed")
        )
        XCTAssertFalse(result.anySucceeded)
    }

    // MARK: - IPCConfigResult.anySucceeded (openCode axis)

    func test_anySucceeded_onlyOpenCode() {
        // Given: only openCode is .success, others skipped
        let result = IPCConfigResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .skipped(reason: "not installed"),
            openCode: .success,
            hermes: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed")
        )
        // Then
        XCTAssertTrue(result.anySucceeded,
                      "anySucceeded should return true when only openCode succeeded")
    }

    func test_anySucceeded_allThreeSkipped() {
        // Given: all four skipped
        let result = IPCConfigResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            hermes: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed")
        )
        // Then
        XCTAssertFalse(result.anySucceeded,
                       "anySucceeded should return false when all four are skipped")
    }

    func test_anySucceeded_openCodeFailedOthersSkipped() {
        // Given: openCode failed, others skipped
        let error = NSError(domain: "test", code: 2)
        let result = IPCConfigResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .skipped(reason: "not installed"),
            openCode: .failed(error),
            hermes: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed")
        )
        // Then
        XCTAssertFalse(result.anySucceeded,
                       "anySucceeded should return false when openCode failed and others skipped")
    }

    func test_anySucceeded_openCodeSuccessOthersFailed() {
        // Given: openCode success, others failed
        let error = NSError(domain: "test", code: 3)
        let result = IPCConfigResult(
            claudeCode: .failed(error),
            codex: .failed(error),
            openCode: .success,
            hermes: .failed(error),
            grok: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed")
        )
        // Then
        XCTAssertTrue(result.anySucceeded,
                      "anySucceeded should return true when openCode succeeded despite other failures")
    }

    // MARK: - IPCConfigResult.anySucceeded (hermes axis)

    func test_anySucceeded_onlyHermes() {
        // Given: only hermes is .success, others skipped
        let result = IPCConfigResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            hermes: .success,
            grok: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed")
        )
        // Then
        XCTAssertTrue(result.anySucceeded,
                      "anySucceeded should return true when only hermes succeeded")
    }

    func test_anySucceeded_hermesFailedOthersSkipped() {
        // Given: hermes failed, others skipped
        let error = NSError(domain: "test", code: 4)
        let result = IPCConfigResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            hermes: .failed(error),
            grok: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed")
        )
        // Then
        XCTAssertFalse(result.anySucceeded,
                       "anySucceeded should return false when hermes failed and others skipped")
    }

    func test_anySucceeded_hermesSuccessOthersFailed() {
        // Given: hermes success, others failed
        let error = NSError(domain: "test", code: 5)
        let result = IPCConfigResult(
            claudeCode: .failed(error),
            codex: .failed(error),
            openCode: .failed(error),
            hermes: .success,
            grok: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed")
        )
        // Then
        XCTAssertTrue(result.anySucceeded,
                      "anySucceeded should return true when hermes succeeded despite other failures")
    }

    // MARK: - IPCConfigResult.anySucceeded (grok axis)

    func test_anySucceeded_onlyGrok() {
        let result = IPCConfigResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            hermes: .skipped(reason: "not installed"),
            grok: .success,
            momonga: .skipped(reason: "not installed")
        )

        XCTAssertTrue(result.anySucceeded,
                      "A machine with Grok as its only agent CLI must still count as configured: " +
                      "anySucceeded gates whether the agent hooks get installed at all, so leaving grok " +
                      "out of it silently strands that machine with an MCP entry and no hooks")
    }

    func test_anySucceeded_grokFailedOthersSkipped() {
        let result = IPCConfigResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            hermes: .skipped(reason: "not installed"),
            grok: .failed(NSError(domain: "test", code: 6)),
            momonga: .skipped(reason: "not installed")
        )

        XCTAssertFalse(result.anySucceeded, "A failure is not a success on the grok axis either")
    }

    func test_anySucceeded_grokSuccessOthersFailed() {
        let error = NSError(domain: "test", code: 7)
        let result = IPCConfigResult(
            claudeCode: .failed(error),
            codex: .failed(error),
            openCode: .failed(error),
            hermes: .failed(error),
            grok: .success,
            momonga: .skipped(reason: "not installed")
        )

        XCTAssertTrue(result.anySucceeded)
    }

    // MARK: - IPCConfigResult.issueMessages

    func test_configIssueMessages_claudeCodeFailure_isReportedWithItsAxisName() {
        let result = IPCConfigResult(
            claudeCode: .failed(NSError(domain: "test", code: 20, userInfo: [NSLocalizedDescriptionKey: "boom"])),
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            hermes: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed")
        )

        XCTAssertEqual(result.issueMessages, ["Claude Code config: boom"],
                       "A failed Claude Code config write must reach the sidebar banner labeled by its own axis " +
                       "name, and the skipped axes around it must contribute no extra lines")
    }

    func test_configIssueMessages_codexFailure_isReportedWithItsAxisName() {
        let result = IPCConfigResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .failed(NSError(domain: "test", code: 21, userInfo: [NSLocalizedDescriptionKey: "boom"])),
            openCode: .skipped(reason: "not installed"),
            hermes: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed")
        )

        XCTAssertEqual(result.issueMessages, ["Codex config: boom"],
                       "A failed Codex config write must reach the sidebar banner labeled by its own axis name")
    }

    func test_configIssueMessages_openCodeFailure_isReportedWithItsAxisName() {
        let result = IPCConfigResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .skipped(reason: "not installed"),
            openCode: .failed(NSError(domain: "test", code: 22, userInfo: [NSLocalizedDescriptionKey: "boom"])),
            hermes: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed")
        )

        XCTAssertEqual(result.issueMessages, ["OpenCode config: boom"],
                       "A failed OpenCode config write must reach the sidebar banner labeled by its own axis name")
    }

    func test_configIssueMessages_hermesFailure_isReportedWithItsAxisName() {
        let result = IPCConfigResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            hermes: .failed(NSError(domain: "test", code: 23, userInfo: [NSLocalizedDescriptionKey: "boom"])),
            grok: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed")
        )

        XCTAssertEqual(result.issueMessages, ["Hermes config: boom"],
                       "A failed Hermes config write must reach the sidebar banner labeled by its own axis name")
    }

    func test_configIssueMessages_grokFailure_isReportedWithItsAxisName() {
        let result = IPCConfigResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            hermes: .skipped(reason: "not installed"),
            grok: .failed(NSError(domain: "test", code: 24, userInfo: [NSLocalizedDescriptionKey: "boom"])),
            momonga: .skipped(reason: "not installed")
        )

        XCTAssertEqual(result.issueMessages, ["Grok config: boom"],
                       "A failed Grok config write must reach the sidebar banner labeled by its own axis name")
    }

    func test_configIssueMessages_nothingFailed_isEmpty() {
        let result = IPCConfigResult(
            claudeCode: .success,
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            hermes: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed")
        )

        XCTAssertEqual(result.issueMessages, [], "A mix of success and skipped axes with no failures must raise no banner at all")
    }

    func test_configIssueMessages_multipleFailures_includesALineForEachFailedAxis() {
        let claudeError = NSError(domain: "test", code: 25, userInfo: [NSLocalizedDescriptionKey: "claude boom"])
        let grokError = NSError(domain: "test", code: 26, userInfo: [NSLocalizedDescriptionKey: "grok boom"])
        let result = IPCConfigResult(
            claudeCode: .failed(claudeError),
            codex: .skipped(reason: "not installed"),
            openCode: .success,
            hermes: .skipped(reason: "not installed"),
            grok: .failed(grokError),
            momonga: .skipped(reason: "not installed")
        )

        XCTAssertEqual(result.issueMessages.count, 2,
                       "Two failed axes must produce exactly two lines, one per axis, not a single merged line")
        XCTAssertTrue(result.issueMessages.contains("Claude Code config: claude boom"),
                      "Every failed axis must contribute its own line even when other axes also failed")
        XCTAssertTrue(result.issueMessages.contains("Grok config: grok boom"),
                      "Every failed axis must contribute its own line even when other axes also failed")
    }

    // MARK: - IPCConfigResult.axes

    func test_configResultAxes_coversEveryStoredProperty() {
        let result = configResult()

        XCTAssertEqual(result.axes.count, Mirror(reflecting: result).children.count,
                       "Every stored axis must appear in `axes`: anySucceeded, issueMessages and every alert line " +
                       "derive from it, so a stored property missing from `axes` silently stops counting toward " +
                       "whether the machine is wired and stops its own failures from ever reaching the sidebar banner")
    }

    // MARK: - AgentHooksResult.issueMessages (grok axis)

    func test_issueMessages_grokFailure_isReported() {
        let result = AgentHooksResult(
            claudeCode: .success,
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            grok: .failed(NSError(domain: "test", code: 8, userInfo: [NSLocalizedDescriptionKey: "boom"])),
            pi: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed"),
            antigravity: .skipped(reason: "not installed")
        )

        XCTAssertEqual(result.issueMessages, ["Grok hooks: boom"],
                       "A failed Grok hook install must reach the sidebar banner. Silence there is the " +
                       "worst outcome: the user sees a Grok pane with no row and no reason why")
    }

    func test_issueMessages_grokSuccess_addsNothing() {
        let result = AgentHooksResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            grok: .success,
            pi: .success,
            momonga: .skipped(reason: "not installed"),
            antigravity: .skipped(reason: "not installed")
        )

        XCTAssertEqual(result.issueMessages, [], "A clean install raises no banner")
    }

    // MARK: - AgentHooksResult.issueMessages (pi axis)

    /// pi reaches Calyx through exactly one axis: the extension file.
    /// There is no MCP client config to fall back on, so a failed
    /// extension install means a pi pane is invisible to Calyx entirely,
    /// with nothing else on screen to reveal it. The label follows the
    /// same "<tool> <artifact>" scheme as "OpenCode plugin" and
    /// "Grok hooks", and matches the status line the IPC alert shows.
    func test_issueMessages_piFailure_isReported_andACleanPiInstallAddsNothing() {
        let failed = AgentHooksResult(
            claudeCode: .success,
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            pi: .failed(NSError(domain: "test", code: 9, userInfo: [NSLocalizedDescriptionKey: "boom"])),
            momonga: .skipped(reason: "not installed"),
            antigravity: .skipped(reason: "not installed")
        )

        XCTAssertEqual(failed.issueMessages, ["pi extension: boom"],
                       "A failed pi extension install must reach the sidebar banner")

        let clean = AgentHooksResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            pi: .success,
            momonga: .skipped(reason: "not installed"),
            antigravity: .skipped(reason: "not installed")
        )

        XCTAssertEqual(clean.issueMessages, [],
                       "A successful pi install must not raise a banner of its own")
    }

    // MARK: - AgentHooksResult.anySucceeded

    func test_hooksAnySucceeded_onlyPiSuccess_isTrue() {
        // Given: pi is the only axis without an IPCConfigResult counterpart;
        // this is the exact case that makes a pi-only machine count as wired.
        let result = AgentHooksResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            pi: .success,
            momonga: .skipped(reason: "not installed"),
            antigravity: .skipped(reason: "not installed")
        )

        XCTAssertTrue(result.anySucceeded,
                      "A pi-only machine has no IPCConfigResult axis at all, so AgentHooksResult.anySucceeded is the " +
                      "only signal deciding whether it counts as wired. Missing pi here strands every pi-only machine")
    }

    func test_hooksAnySucceeded_onlyClaudeCodeSuccess_isTrue() {
        let result = AgentHooksResult(
            claudeCode: .success,
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            pi: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed"),
            antigravity: .skipped(reason: "not installed")
        )

        XCTAssertTrue(result.anySucceeded, "anySucceeded must return true when only Claude Code hooks succeeded")
    }

    func test_hooksAnySucceeded_onlyCodexSuccess_isTrue() {
        let result = AgentHooksResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .success,
            openCode: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            pi: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed"),
            antigravity: .skipped(reason: "not installed")
        )

        XCTAssertTrue(result.anySucceeded, "anySucceeded must return true when only Codex hooks succeeded")
    }

    func test_hooksAnySucceeded_onlyOpenCodeSuccess_isTrue() {
        let result = AgentHooksResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .skipped(reason: "not installed"),
            openCode: .success,
            grok: .skipped(reason: "not installed"),
            pi: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed"),
            antigravity: .skipped(reason: "not installed")
        )

        XCTAssertTrue(result.anySucceeded, "anySucceeded must return true when only the OpenCode plugin succeeded")
    }

    func test_hooksAnySucceeded_onlyGrokSuccess_isTrue() {
        let result = AgentHooksResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            grok: .success,
            pi: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed"),
            antigravity: .skipped(reason: "not installed")
        )

        XCTAssertTrue(result.anySucceeded, "anySucceeded must return true when only Grok hooks succeeded")
    }

    func test_hooksAnySucceeded_allSkipped_isFalse() {
        let result = AgentHooksResult(
            claudeCode: .skipped(reason: "not installed"),
            codex: .skipped(reason: "not installed"),
            openCode: .skipped(reason: "not installed"),
            grok: .skipped(reason: "not installed"),
            pi: .skipped(reason: "not installed"),
            momonga: .skipped(reason: "not installed"),
            antigravity: .skipped(reason: "not installed")
        )

        XCTAssertFalse(result.anySucceeded, "anySucceeded must return false when every axis, pi included, is skipped")
    }

    func test_hooksAnySucceeded_mixOfSkippedAndFailed_isFalse() {
        let result = AgentHooksResult(
            claudeCode: .failed(NSError(domain: "test", code: 27)),
            codex: .skipped(reason: "not installed"),
            openCode: .failed(NSError(domain: "test", code: 28)),
            grok: .skipped(reason: "not installed"),
            pi: .failed(NSError(domain: "test", code: 29)),
            momonga: .skipped(reason: "not installed"),
            antigravity: .skipped(reason: "not installed")
        )

        XCTAssertFalse(result.anySucceeded,
                       "A failure is not a success on any axis: a mix of skipped and failed must never read as wired")
    }

    // MARK: - AgentHooksResult.axes

    func test_hooksResultAxes_coversEveryStoredProperty() {
        let result = hooksResult()

        XCTAssertEqual(result.axes.count, Mirror(reflecting: result).children.count,
                       "Every stored axis, pi included, must appear in `axes`: anySucceeded, issueMessages and " +
                       "every alert line derive from it, so a stored property missing from `axes` silently stops " +
                       "counting toward whether the machine is wired and stops its own failures from ever reaching " +
                       "the sidebar banner")
    }

    // MARK: - ConfigStatus pattern matching

    func test_configStatus_success() {
        let status: ConfigStatus = .success
        if case .success = status {
            // pass
        } else {
            XCTFail("Expected .success")
        }
    }

    func test_configStatus_skipped() {
        let status: ConfigStatus = .skipped(reason: "not installed")
        if case .skipped(let reason) = status {
            XCTAssertEqual(reason, "not installed")
        } else {
            XCTFail("Expected .skipped")
        }
    }

    func test_configStatus_failed() {
        let error = NSError(domain: "test", code: 42)
        let status: ConfigStatus = .failed(error)
        if case .failed(let err) = status {
            XCTAssertEqual((err as NSError).code, 42)
        } else {
            XCTFail("Expected .failed")
        }
    }

    func test_configIssueMessages_momongaFailure_isLabelledMomongaCodeConfig() {
        let result = configResult(momonga: .failed(NSError(domain: "test", code: 40, userInfo: [NSLocalizedDescriptionKey: "boom"])))

        XCTAssertEqual(result.issueMessages, ["MomongaCode config: boom"])
    }

    func test_configResultAxes_orderIncludesAllNineAgents() {
        XCTAssertEqual(configResult().axes.map(\.name), [
            "Claude Code config", "Codex config", "OpenCode config", "Hermes config", "Grok config",
            "MomongaCode config", "Oh My Pi config", "CodeBuddy Code config", "DeepSeek Harness config",
        ])
    }

    func test_configAnySucceeded_onlyMomonga_isTrue() {
        XCTAssertTrue(configResult(momonga: .success).anySucceeded)
    }

    func test_configAnySucceeded_onlyOmpCodeBuddyOrDsh_isTrue() {
        XCTAssertTrue(configResult(omp: .success).anySucceeded)
        XCTAssertTrue(configResult(codeBuddy: .success).anySucceeded)
        XCTAssertTrue(configResult(dsh: .success).anySucceeded)
    }

    func test_hooksIssueMessages_momongaFailure_isLabelledMomongaCodeHooks() {
        let result = hooksResult(momonga: .failed(NSError(domain: "test", code: 41, userInfo: [NSLocalizedDescriptionKey: "boom"])))

        XCTAssertEqual(result.issueMessages, ["MomongaCode hooks: boom"])
    }

    func test_hooksResultAxes_orderIncludesAllTenAgents() {
        XCTAssertEqual(hooksResult().axes.map(\.name), [
            "Claude Code hooks", "Codex hooks", "OpenCode plugin", "Grok hooks", "pi extension", "MomongaCode hooks",
            "Antigravity hooks", "Oh My Pi extension", "CodeBuddy Code hooks", "DeepSeek Harness plugin",
        ])
    }

    func test_hooksIssueMessages_antigravityFailure_isLabelledAntigravityHooks() {
        let result = hooksResult(antigravity: .failed(NSError(domain: "test", code: 42, userInfo: [NSLocalizedDescriptionKey: "boom"])))

        XCTAssertEqual(result.issueMessages, ["Antigravity hooks: boom"])
    }

    func test_hooksAnySucceeded_onlyAntigravity_isTrue() {
        XCTAssertTrue(hooksResult(antigravity: .success).anySucceeded)
    }

    func test_hooksAnySucceeded_onlyOmpCodeBuddyOrDsh_isTrue() {
        XCTAssertTrue(hooksResult(omp: .success).anySucceeded)
        XCTAssertTrue(hooksResult(codeBuddy: .success).anySucceeded)
        XCTAssertTrue(hooksResult(dsh: .success).anySucceeded)
    }

    func test_hooksIssueMessages_ompCodeBuddyAndDshFailures_useExpectedLabels() {
        let err = NSError(domain: "test", code: 43, userInfo: [NSLocalizedDescriptionKey: "boom"])
        XCTAssertEqual(hooksResult(omp: .failed(err)).issueMessages, ["Oh My Pi extension: boom"])
        XCTAssertEqual(hooksResult(codeBuddy: .failed(err)).issueMessages, ["CodeBuddy Code hooks: boom"])
        XCTAssertEqual(hooksResult(dsh: .failed(err)).issueMessages, ["DeepSeek Harness plugin: boom"])
    }

    func test_hooksResultAxes_lastAxisIsDeepSeekHarnessPlugin() {
        XCTAssertEqual(hooksResult().axes.last?.name, "DeepSeek Harness plugin")
    }

    func test_hooksAnySucceeded_onlyMomonga_isTrue() {
        XCTAssertTrue(hooksResult(momonga: .success).anySucceeded)
    }
}
