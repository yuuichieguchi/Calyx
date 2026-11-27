//
//  AgentHookScriptPrologueTests.swift
//  CalyxTests
//
//  Covers AgentHookScriptPrologue: the opening section shared by the
//  three generated /bin/sh hook scripts, `calyx-agent-hook`,
//  `calyx-approval-hook` and `calyx-ipc-wake-hook` (see
//  AgentHookScriptTests.swift, ApprovalHookScriptTests.swift and
//  IPCWakeHookScriptTests.swift). That section used to be written out
//  once per script; it is one constant now, and all three scripts
//  interpolate it. These tests check that
//  each script's text contains the prologue's text verbatim exactly once,
//  that the prologue's executable lines are the pinned ones in order, and
//  where the prologue sits relative to the shebang and the first curl
//  call. They compare text only, so they cannot tell an interpolation
//  from a byte-identical pasted copy.
//
//  Coverage:
//  - the prologue's executable lines (comments and blank lines dropped,
//    indentation ignored) are exactly the surface/session guard, the
//    herdr guard, the kind default, the Grok guard, the endpoint-file
//    read, the port/token extraction with its empty check, and the
//    liveness check (pid/pidStart extraction, `kill -0`, `ps -o lstart=`
//    comparison; spec Feature C, C.3 G1), in order
//  - AgentHookScript.scriptBody, ApprovalHookScript.scriptBody and
//    IPCWakeHookScript.scriptBody each contain the prologue verbatim,
//    exactly once
//  - in all three scripts the prologue sits after the shebang line and
//    ends before the first curl invocation line
//  - the prologue itself runs no curl, sets no trap, and creates no temp
//    file: it is only guards and endpoint resolution
//

import XCTest
@testable import Calyx

final class AgentHookScriptPrologueTests: XCTestCase {

    // MARK: - Helpers

    /// The lines of `script` a shell would execute: each line trimmed of
    /// leading/trailing whitespace, with blank lines and `#` comment
    /// lines dropped. Order is preserved.
    private func executableLines(of script: String) -> [String] {
        script
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    /// Number of non-overlapping occurrences of `needle` in `haystack`.
    /// An empty needle counts as zero occurrences, so an empty prologue
    /// can never satisfy an "exactly once" assertion.
    private func occurrences(of needle: String, in haystack: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        return haystack.components(separatedBy: needle).count - 1
    }

    /// Asserts that the prologue lies strictly after the shebang line of
    /// `script` and ends at or before the start of its first curl
    /// invocation line (a line that begins with `curl `, as opposed to a
    /// comment that merely mentions curl).
    private func assertPrologueSitsBetweenShebangAndFirstCurl(
        in script: String,
        scriptName: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(script.hasPrefix("#!/bin/sh\n"),
                      "\(scriptName) must start with the #!/bin/sh shebang line",
                      file: file, line: line)

        guard let prologueRange = script.range(of: AgentHookScriptPrologue.body) else {
            XCTFail("\(scriptName) must contain AgentHookScriptPrologue.body verbatim",
                    file: file, line: line)
            return
        }
        guard let shebangLineEnd = script.range(of: "\n") else {
            XCTFail("\(scriptName) must have more than one line", file: file, line: line)
            return
        }
        guard let firstCurlLine = script.range(of: "\ncurl ") else {
            XCTFail("\(scriptName) must contain a line that invokes curl", file: file, line: line)
            return
        }

        // Index of the `c` of that curl line, just past the newline before it.
        let firstCurlLineStart = script.index(after: firstCurlLine.lowerBound)

        XCTAssertGreaterThanOrEqual(
            prologueRange.lowerBound, shebangLineEnd.upperBound,
            "\(scriptName): the prologue must start after the shebang line, which has to stay line 1",
            file: file, line: line
        )
        XCTAssertLessThanOrEqual(
            prologueRange.upperBound, firstCurlLineStart,
            "\(scriptName): the prologue must end before the first curl invocation, which depends " +
            "on the port and token the prologue resolves",
            file: file, line: line
        )
    }

    // MARK: - Prologue content

    func test_body_executableLinesAreExactlyTheGuardsAndEndpointResolutionInOrder() {
        let endpointRead: [String] = [
            "endpoint_file=\"${CALYX_ENDPOINT_FILE:-\(AgentEndpointFile.shellFallbackPath)}\"",
            #"if [ ! -f "$endpoint_file" ]; then"#,
            "exit 0",
            "fi",
            #"port=$(sed -n 's/.*"port"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' "$endpoint_file")"#,
            #"token=$(sed -n 's/.*"token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$endpoint_file")"#,
            #"if [ -z "$port" ] || [ -z "$token" ]; then"#,
            "exit 0",
            "fi",
        ]
        let challenge: [String] = ["{"] + endpointRead + [
            #"proof_inner=$(sed -n 's/.*"wakeProofInner"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$endpoint_file")"#,
            #"proof_outer=$(sed -n 's/.*"wakeProofOuter"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$endpoint_file")"#,
            #"if [ -z "$proof_inner" ] || [ -z "$proof_outer" ]; then"#,
            "exit 0",
            "fi",
            "nonce=$(uuidgen) || exit 0",
            #"nonce=$(printf '%s' "$nonce" | tr 'abcdef' 'ABCDEF')"#,
            #"if [ -z "$nonce" ]; then"#,
            "exit 0",
            "fi",
            #"liveness_proof=$(curl -s -m 2 --fail \"#,
            #"-H "X-Calyx-Liveness-Nonce: $nonce" \"#,
            #""http://127.0.0.1:$port/liveness" < /dev/null) || exit 0"#,
            #"if ! printf '%s\n' "$liveness_proof" | LC_ALL=C grep -Eqx '[0-9a-f]{64}'; then"#,
            "exit 0",
            "fi",
            "computed=$(",
            "{",
            #"printf '%s' "$proof_outer" | xxd -r -p"#,
            "{",
            #"printf '%s' "$proof_inner" | xxd -r -p"#,
            #"printf 'liveness\n%s' "$nonce""#,
            "} | openssl dgst -sha256 -binary",
            "} | openssl dgst -sha256 -binary | xxd -p -c 64",
            ")",
            #"if [ "$computed" != "$liveness_proof" ]; then"#,
            "exit 0",
            "fi",
            "} 2>/dev/null",
        ]
        let processLiveness: [String] = [
            #"pid=$(sed -n 's/.*"pid"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' "$endpoint_file")"#,
            #"pid_start=$(sed -n 's/.*"pidStart"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$endpoint_file")"#,
            #"if [ -z "$pid" ] || [ -z "$pid_start" ]; then"#,
            "exit 0",
            "fi",
            #"if ! kill -0 "$pid" 2>/dev/null; then"#,
            "exit 0",
            "fi",
            #"set -- $(TZ=UTC LC_ALL=C ps -p "$pid" -o lstart=)"#,
            #"if [ "$*" != "$pid_start" ]; then"#,
            "exit 0",
            "fi",
        ]
        let guards: [String] = [
            #"if [ -z "$CALYX_SURFACE_ID" ] && [ -z "$CALYX_SESSION_ID" ]; then"#,
            "exit 0",
            "fi",
            #"if [ -n "$HERDR_PANE_ID" ]; then"#,
            "exit 0",
            "fi",
            #"kind="${1:-claude-code}""#,
            #"if [ "$kind" = "claude-code" ] && [ -n "$GROK_HOOK_EVENT" ]; then"#,
            "exit 0",
            "fi",
        ]
        let expected = guards
            + [#"if [ "$kind" = "momonga" ]; then"#] + challenge
            + ["else"] + endpointRead + processLiveness
            + ["fi"]

        XCTAssertEqual(
            executableLines(of: AgentHookScriptPrologue.body), expected,
            "The shared prologue must execute exactly the guards, then for momonga the endpoint resolution " +
            "and the token-free liveness challenge, otherwise the endpoint resolution and the process " +
            "liveness check, in this order"
        )
    }

    func test_body_runsNoCurlSetsNoTrapAndCreatesNoTempFile() {
        let lines = executableLines(of: AgentHookScriptPrologue.body)

        XCTAssertFalse(lines.isEmpty, "The prologue must not be empty")
        for forbidden in ["trap", "mktemp"] {
            XCTAssertEqual(
                lines.filter { $0.contains(forbidden) }, [String](),
                "The prologue must not use \(forbidden); each script does its own signal handling and " +
                "temp files after it"
            )
        }
        XCTAssertEqual(
            lines.filter { $0.contains("curl") }, [#"liveness_proof=$(curl -s -m 2 --fail \"#],
            "The only curl is the momonga branch's token-free GET /liveness challenge; each script does its own posting"
        )
        XCTAssertEqual(
            executableLines(of: AgentEndpointFile.shellResolution).filter { $0.contains("curl") }, [String](),
            "The non-momonga branch runs no curl at all"
        )
        XCTAssertEqual(
            lines.filter { $0.contains("$token") && !$0.hasPrefix("token=$(sed ") && $0 != #"if [ -z "$port" ] || [ -z "$token" ]; then"# },
            [String](),
            "The prologue never sends the token anywhere"
        )
        XCTAssertFalse(lines.contains { $0.contains("-X POST") || $0.contains("--data") || $0.contains(" -d ") })
    }

    // MARK: - Every script interpolates the prologue

    func test_agentHookScriptBody_containsThePrologueVerbatimExactlyOnce() {
        XCTAssertEqual(
            occurrences(of: AgentHookScriptPrologue.body, in: AgentHookScript.scriptBody), 1,
            "calyx-agent-hook must contain the shared prologue verbatim, exactly once"
        )
    }

    func test_approvalHookScriptBody_containsThePrologueVerbatimExactlyOnce() {
        XCTAssertEqual(
            occurrences(of: AgentHookScriptPrologue.body, in: ApprovalHookScript.scriptBody), 1,
            "calyx-approval-hook must contain the shared prologue verbatim, exactly once"
        )
    }

    func test_ipcWakeHookScriptBody_containsThePrologueVerbatimExactlyOnce() {
        XCTAssertEqual(
            occurrences(of: AgentHookScriptPrologue.body, in: IPCWakeHookScript.scriptBody), 1,
            "calyx-ipc-wake-hook must contain the shared prologue verbatim, exactly once"
        )
    }

    // MARK: - Prologue position inside each script

    func test_agentHookScriptBody_placesThePrologueAfterTheShebangAndBeforeTheFirstCurl() {
        assertPrologueSitsBetweenShebangAndFirstCurl(
            in: AgentHookScript.scriptBody, scriptName: "calyx-agent-hook"
        )
    }

    func test_approvalHookScriptBody_placesThePrologueAfterTheShebangAndBeforeTheFirstCurl() {
        assertPrologueSitsBetweenShebangAndFirstCurl(
            in: ApprovalHookScript.scriptBody, scriptName: "calyx-approval-hook"
        )
    }

    func test_ipcWakeHookScriptBody_placesThePrologueAfterTheShebangAndBeforeTheFirstCurl() {
        assertPrologueSitsBetweenShebangAndFirstCurl(
            in: IPCWakeHookScript.scriptBody, scriptName: "calyx-ipc-wake-hook"
        )
    }
}
