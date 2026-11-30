//
//  AgentHookProofFragmentTests.swift
//  CalyxTests
//
//  Covers AgentHookProof (spec C.3 G4): the proof-related lines shared by
//  `calyx-approval-hook` and `calyx-ipc-wake-hook`. `readBlocks` reads the
//  endpoint file's two HMAC blocks and exits 0 when either is missing;
//  `nonce` makes a fresh uppercase uuidgen nonce and exits 0 when it is
//  empty. Each script interpolates each constant exactly once, before
//  AgentHookLongPoll.guardBeforeCurl.
//

import XCTest
@testable import Calyx

final class AgentHookProofFragmentTests: XCTestCase {

    private func executableLines(of text: String) -> [String] {
        text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    private func occurrences(of needle: String, in haystack: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        return haystack.components(separatedBy: needle).count - 1
    }

    private var scripts: [(name: String, body: String)] {
        [("calyx-approval-hook", ApprovalHookScript.scriptBody), ("calyx-ipc-wake-hook", IPCWakeHookScript.scriptBody)]
    }

    private var constants: [(name: String, text: String)] {
        [("readBlocks", AgentHookProof.readBlocks), ("nonce", AgentHookProof.nonce)]
    }

    func test_readBlocks_executableLinesAreExact() {
        XCTAssertEqual(executableLines(of: AgentHookProof.readBlocks), [
            #"proof_inner=$(sed -n 's/.*"wakeProofInner"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$endpoint_file")"#,
            #"proof_outer=$(sed -n 's/.*"wakeProofOuter"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$endpoint_file")"#,
            #"if [ -z "$proof_inner" ] || [ -z "$proof_outer" ]; then"#,
            "exit 0",
            "fi",
        ])
    }

    func test_nonce_executableLinesAreExact() {
        XCTAssertEqual(executableLines(of: AgentHookProof.nonce), [
            "nonce=$(uuidgen) || exit 0",
            #"nonce=$(printf '%s' "$nonce" | tr 'abcdef' 'ABCDEF')"#,
            #"if [ -z "$nonce" ]; then"#,
            "exit 0",
            "fi",
        ])
    }

    func test_constants_haveNoLeadingOrTrailingNewline() {
        for constant in constants {
            XCTAssertFalse(constant.text.isEmpty, constant.name)
            XCTAssertFalse(constant.text.hasPrefix("\n"), constant.name)
            XCTAssertFalse(constant.text.hasSuffix("\n"), constant.name)
            XCTAssertFalse(constant.text.first?.isWhitespace ?? true, "\(constant.name) starts at column 0")
        }
    }

    private func path(of script: String, resolvedWith resolution: String) -> String {
        script.replacingOccurrences(of: AgentEndpointFile.shellResolution(kindVariable: "kind"), with: resolution)
    }

    func test_eachConstantAppearsExactlyOnceInBothScripts_beforeGuardBeforeCurl() throws {
        for script in scripts {
            XCTAssertEqual(occurrences(of: AgentEndpointFile.shellResolution(kindVariable: "kind"), in: script.body), 1,
                           "\(script.name) holds the kind dispatch exactly once")
            let processPath = path(of: script.body, resolvedWith: AgentEndpointFile.shellResolution)
            let guardRange = try XCTUnwrap(processPath.range(of: AgentHookLongPoll.guardBeforeCurl), script.name)
            for constant in constants {
                XCTAssertEqual(occurrences(of: constant.text, in: processPath), 1,
                               "\(script.name) interpolates AgentHookProof.\(constant.name) exactly once")
                let range = try XCTUnwrap(processPath.range(of: constant.text), "\(script.name) \(constant.name)")
                XCTAssertLessThanOrEqual(range.upperBound, guardRange.lowerBound,
                                         "\(script.name): \(constant.name) comes before guardBeforeCurl")
            }
        }
    }

    func test_momongaPath_challengeHoldsEachConstantOnce_andTheScriptRegeneratesItsOwnBeforeGuardBeforeCurl() throws {
        for constant in constants {
            XCTAssertEqual(occurrences(of: constant.text, in: AgentEndpointFile.shellChallengeResolution), 1,
                           "the liveness challenge interpolates AgentHookProof.\(constant.name) exactly once")
        }
        for script in scripts {
            let challengePath = path(of: script.body, resolvedWith: AgentEndpointFile.shellChallengeResolution)
            let challengeRange = try XCTUnwrap(challengePath.range(of: AgentEndpointFile.shellChallengeResolution),
                                               script.name)
            let guardRange = try XCTUnwrap(challengePath.range(of: AgentHookLongPoll.guardBeforeCurl), script.name)
            let afterChallenge = String(challengePath[challengeRange.upperBound..<guardRange.lowerBound])
            for constant in constants {
                XCTAssertEqual(occurrences(of: constant.text, in: challengePath), 2,
                               "\(script.name): AgentHookProof.\(constant.name) once in the challenge, once in the script")
                XCTAssertEqual(occurrences(of: constant.text, in: afterChallenge), 1,
                               "\(script.name): its own AgentHookProof.\(constant.name) follows the challenge and " +
                               "precedes guardBeforeCurl, so the poll never reuses the liveness nonce")
            }
        }
    }
}
