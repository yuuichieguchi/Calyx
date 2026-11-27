import CryptoKit
import XCTest
@testable import Calyx

final class MomongaLivenessScriptTests: XCTestCase {

    private var tempDir: String!

    private let port = 41_879
    private let token = "momonga-liveness-token"
    private let fakeUuid = "1a2b3c4d-5e6f-4a1b-8c2d-3e4f5a6b7c8d"
    private var upperNonce: String { fakeUuid.uppercased() }

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MomongaLivenessScriptTests-" + UUID().uuidString).path
        try! FileManager.default.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let tempDir { try? FileManager.default.removeItem(atPath: tempDir) }
        tempDir = nil
        super.tearDown()
    }

    // MARK: - Harness

    private enum Answer {
        case validProof
        case proofUnderAnotherKey
        case proofOverApprovalDomain
        case proofForAnotherNonce
        case uppercaseProof
        case noAnswer
        case emptyBody
    }

    private struct Run {
        let exitCode: Int32
        let stdout: String
        let sequence: [String]
        let curlRecord: String
        let psInvocations: Int
    }

    private func hmacHex(key: Data, message: String) -> String {
        HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: key))
            .map { String(format: "%02x", $0) }.joined()
    }

    private func body(for answer: Answer, key: Data?) -> (stdout: String, exit: Int32) {
        let realKey = key ?? Data(repeating: 0x11, count: 32)
        switch answer {
        case .validProof:
            return (hmacHex(key: realKey, message: "liveness\n" + upperNonce), 0)
        case .proofUnderAnotherKey:
            return (hmacHex(key: Data(repeating: 0x5A, count: 32), message: "liveness\n" + upperNonce), 0)
        case .proofOverApprovalDomain:
            return (hmacHex(key: realKey, message: "approval\n" + upperNonce + "\n"), 0)
        case .proofForAnotherNonce:
            return (hmacHex(key: realKey, message: "liveness\n00000000-0000-4000-8000-000000000000"), 0)
        case .uppercaseProof:
            return (hmacHex(key: realKey, message: "liveness\n" + upperNonce).uppercased(), 0)
        case .noAnswer:
            return ("", 7)
        case .emptyBody:
            return ("", 0)
        }
    }

    private func installFakeCurl(binDir: String, recordDir: String, sequencePath: String, liveness: (stdout: String, exit: Int32)) throws {
        try FileManager.default.createDirectory(atPath: recordDir, withIntermediateDirectories: true)
        let livenessBody = binDir + "/liveness-body"
        try FileManager.default.createDirectory(atPath: binDir, withIntermediateDirectories: true)
        try Data(liveness.stdout.utf8).write(to: URL(fileURLWithPath: livenessBody))
        try writeFakeTool(named: "curl", atDirectory: binDir, body: """
        /bin/cat > /dev/null
        { printf 'ARGV curl'; for a in "$@"; do printf ' [%s]' "$a"; done; printf '\\n'; printf 'END\\n'; } >> "\(recordDir)/curl.$$"
        is_liveness=0
        for a in "$@"; do
            case "$a" in
                */liveness*) is_liveness=1 ;;
            esac
        done
        if [ "$is_liveness" = 1 ]; then
            printf 'liveness\\n' >> "\(sequencePath)"
            /bin/cat "\(livenessBody)"
            exit \(liveness.exit)
        fi
        printf 'other\\n' >> "\(sequencePath)"
        exit 0
        """)
    }

    private func installPsShim(binDir: String, psRecord: String) throws {
        try writeFakeTool(named: "ps", atDirectory: binDir, body: """
        printf 'ps\\n' >> "\(psRecord)"
        exec /bin/ps "$@"
        """)
    }

    private func run(
        install: (String) throws -> String,
        arguments: [String],
        stdin: String,
        answer: Answer,
        withKeyBlocks: Bool = true,
        withPid: Bool = true,
        removeEndpointFile: Bool = false,
        endpointOverrides: [String: Any] = [:],
        uuidgenFails: Bool = false
    ) throws -> Run {
        let root = tempDir + "/" + UUID().uuidString
        let keyBytes: Data? = withKeyBlocks ? IPCWakeTestCrypto.randomKeyBytes() : nil
        let fixture = try makeFakeCurlScriptFixture(
            rootDirectory: root, port: port, token: token, wakeKeyBytes: keyBytes,
            pid: withPid ? TestHostLiveness.pid : nil, pidStart: withPid ? TestHostLiveness.startText : nil,
            install: install
        )
        if removeEndpointFile { try FileManager.default.removeItem(atPath: fixture.endpointFilePath) }
        if !endpointOverrides.isEmpty {
            let url = URL(fileURLWithPath: fixture.endpointFilePath)
            var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            json.merge(endpointOverrides) { _, override in override }
            try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fixture.endpointFilePath)
        }
        let recordDir = root + "/record.d"
        let sequencePath = root + "/sequence"
        let psRecord = root + "/ps-record"
        try installFakeCurl(binDir: fixture.fakeBinDir, recordDir: recordDir, sequencePath: sequencePath,
                            liveness: body(for: answer, key: keyBytes))
        try installPsShim(binDir: fixture.fakeBinDir, psRecord: psRecord)
        try makeFakeUuidgen(atDirectory: fixture.fakeBinDir, stdout: fakeUuid + "\n", exitCode: uuidgenFails ? 1 : 0)
        let scriptTmp = root + "/script-tmp"
        try FileManager.default.createDirectory(atPath: scriptTmp, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [fixture.scriptPath] + arguments
        let inheritedPath = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = [
            "HOME": fixture.home,
            "PATH": "\(fixture.fakeBinDir):\(inheritedPath)",
            "CALYX_SURFACE_ID": UUID().uuidString,
            "CALYX_ENDPOINT_FILE": fixture.endpointFilePath,
            "TMPDIR": scriptTmp,
        ]
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        stdinPipe.fileHandleForWriting.write(Data(stdin.utf8))
        stdinPipe.fileHandleForWriting.closeFile()
        let out = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let sequence = ((try? String(contentsOfFile: sequencePath, encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
        let psCount = ((try? String(contentsOfFile: psRecord, encoding: .utf8)) ?? "")
            .split(separator: "\n").count
        return Run(
            exitCode: process.terminationStatus,
            stdout: String(data: out, encoding: .utf8) ?? "",
            sequence: sequence,
            curlRecord: readRecordDirectory(recordDir),
            psInvocations: psCount
        )
    }

    private let agentStdin = #"{"hook_event_name":"Stop","session_id":"m-1"}"#
    private let approvalStdin =
        #"{"hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"ls"}}"#

    private func hookScripts() -> [(name: String, install: (String) throws -> String, stdin: String)] {
        [
            ("calyx-agent-hook", AgentHookScript.install(toDirectory:), agentStdin),
            ("calyx-approval-hook", ApprovalHookScript.install(toDirectory:), approvalStdin),
            ("calyx-ipc-wake-hook", IPCWakeHookScript.install(toDirectory:), agentStdin),
        ]
    }

    private func livenessInvocationRecords(_ record: String) -> [String] {
        record.components(separatedBy: "END\n").filter { $0.contains("/liveness") }
    }

    // MARK: - Hook scripts, kind momonga

    func test_hookScripts_momonga_validProof_sendsTheTokenRequestOnlyAfterTheChallenge() throws {
        for script in hookScripts() {
            let run = try run(install: script.install, arguments: ["momonga"], stdin: script.stdin, answer: .validProof)
            XCTAssertEqual(run.sequence, ["liveness", "other"], "[\(script.name)]")
            XCTAssertEqual(run.exitCode, 0, "[\(script.name)]")
            XCTAssertEqual(run.stdout, "", "[\(script.name)]")
            let liveness = livenessInvocationRecords(run.curlRecord)
            XCTAssertEqual(liveness.count, 1, "[\(script.name)]")
            XCTAssertTrue(liveness.first?.contains("http://127.0.0.1:\(port)/liveness") ?? false,
                          "[\(script.name)] the challenge goes to the endpoint's port, got \(liveness)")
            XCTAssertTrue(liveness.first?.contains("X-Calyx-Liveness-Nonce: \(upperNonce)") ?? false,
                          "[\(script.name)] the challenge carries the uppercased uuidgen nonce, got \(liveness)")
            XCTAssertFalse(liveness.first?.contains(token) ?? true,
                           "[\(script.name)] the challenge must not carry the token")
            XCTAssertTrue(run.curlRecord.contains(token), "[\(script.name)] the token request carries the token")
        }
    }

    func test_hookScripts_momonga_neverRunPs() throws {
        for script in hookScripts() {
            for answer in [Answer.validProof, .proofUnderAnotherKey, .noAnswer] {
                let run = try run(install: script.install, arguments: ["momonga"], stdin: script.stdin, answer: answer)
                XCTAssertEqual(run.psInvocations, 0, "[\(script.name), \(answer)] momonga must not run ps")
            }
        }
    }

    func test_hookScripts_momonga_validProof_doesNotNeedPidOrPidStart() throws {
        for script in hookScripts() {
            let run = try run(install: script.install, arguments: ["momonga"], stdin: script.stdin,
                              answer: .validProof, withPid: false)
            XCTAssertEqual(run.sequence, ["liveness", "other"],
                           "[\(script.name)] the challenge replaces the pid check for momonga")
        }
    }

    func test_hookScripts_momonga_failedChallenge_sendsNothing_exit0_noStdout() throws {
        let failures: [Answer] = [
            .proofUnderAnotherKey, .proofOverApprovalDomain, .proofForAnotherNonce, .uppercaseProof, .noAnswer, .emptyBody,
        ]
        for script in hookScripts() {
            for answer in failures {
                let run = try run(install: script.install, arguments: ["momonga"], stdin: script.stdin, answer: answer)
                XCTAssertEqual(run.sequence, ["liveness"], "[\(script.name), \(answer)] no token request")
                XCTAssertFalse(run.curlRecord.contains(token), "[\(script.name), \(answer)] the token never leaves")
                XCTAssertEqual(run.exitCode, 0, "[\(script.name), \(answer)]")
                XCTAssertEqual(run.stdout, "", "[\(script.name), \(answer)]")
            }
        }
    }

    func test_hookScripts_momonga_missingKeyBlocks_sendsNoTokenRequest() throws {
        for script in hookScripts() {
            let run = try run(install: script.install, arguments: ["momonga"], stdin: script.stdin,
                              answer: .validProof, withKeyBlocks: false)
            XCTAssertFalse(run.sequence.contains("other"), "[\(script.name)]")
            XCTAssertFalse(run.curlRecord.contains(token), "[\(script.name)]")
            XCTAssertEqual(run.exitCode, 0, "[\(script.name)]")
            XCTAssertEqual(run.stdout, "", "[\(script.name)]")
        }
    }

    func test_hookScripts_momonga_noEndpointFile_sendsNothing() throws {
        for script in hookScripts() {
            let run = try run(install: script.install, arguments: ["momonga"], stdin: script.stdin,
                              answer: .validProof, removeEndpointFile: true)
            XCTAssertEqual(run.sequence, [], "[\(script.name)]")
            XCTAssertEqual(run.exitCode, 0, "[\(script.name)]")
            XCTAssertEqual(run.stdout, "", "[\(script.name)]")
        }
    }

    func test_hookScripts_momonga_uuidgenFails_sendsNothing() throws {
        for script in hookScripts() {
            let run = try run(install: script.install, arguments: ["momonga"], stdin: script.stdin,
                              answer: .validProof, uuidgenFails: true)
            XCTAssertEqual(run.sequence, [], "[\(script.name)] no challenge and no token request without a nonce")
            XCTAssertFalse(run.curlRecord.contains(token), "[\(script.name)] the token never leaves")
            XCTAssertEqual(run.exitCode, 0, "[\(script.name)]")
            XCTAssertEqual(run.stdout, "", "[\(script.name)]")
        }
    }

    func test_hookScripts_momonga_agentHook_keepsTheMomongaKindHeader() throws {
        let run = try run(install: AgentHookScript.install(toDirectory:), arguments: ["momonga"],
                          stdin: agentStdin, answer: .validProof)
        XCTAssertTrue(run.curlRecord.contains("[X-Calyx-Agent-Kind: momonga]"), run.curlRecord)
    }

    // MARK: - Other kinds keep the ps path

    func test_hookScripts_otherKinds_stillUsePs_andNeverChallenge() throws {
        for script in hookScripts() {
            for kind: String? in [nil, "claude-code", "codex", "grok"] {
                let run = try run(install: script.install, arguments: kind.map { [$0] } ?? [], stdin: script.stdin,
                                  answer: .validProof)
                let label = "[\(script.name), \(kind ?? "default")]"
                XCTAssertGreaterThan(run.psInvocations, 0, "\(label) must still run ps")
                XCTAssertEqual(run.sequence, ["other"], "\(label) must not send a /liveness challenge")
            }
        }
    }

    func test_hookScripts_otherKinds_withoutPid_stillSendNothing() throws {
        for script in hookScripts() {
            let run = try run(install: script.install, arguments: ["codex"], stdin: script.stdin,
                              answer: .validProof, withPid: false)
            XCTAssertEqual(run.sequence, [], "[\(script.name)] a missing pid still stops a non-momonga kind")
        }
    }

    // MARK: - calyx-mcp-headers

    func test_headersHelper_momonga_validProof_printsTheBearer_withoutPs() throws {
        let run = try run(install: MCPHeadersHelperScript.install(toDirectory:), arguments: [String(port), "momonga"],
                          stdin: "", answer: .validProof)
        XCTAssertEqual(run.stdout, "{\"Authorization\":\"Bearer \(token)\"}")
        XCTAssertEqual(run.exitCode, 0)
        XCTAssertEqual(run.sequence, ["liveness"])
        XCTAssertEqual(run.psInvocations, 0)
        XCTAssertFalse(run.curlRecord.contains(token), "the helper's own challenge must not carry the token")
    }

    func test_headersHelper_momonga_validProof_doesNotNeedPid() throws {
        let run = try run(install: MCPHeadersHelperScript.install(toDirectory:), arguments: [String(port), "momonga"],
                          stdin: "", answer: .validProof, withPid: false)
        XCTAssertEqual(run.stdout, "{\"Authorization\":\"Bearer \(token)\"}")
        XCTAssertEqual(run.exitCode, 0)
    }

    func test_headersHelper_momonga_everyFailure_printsNothing_exits1_sendsNoTokenRequest() throws {
        let install = MCPHeadersHelperScript.install(toDirectory:)
        var runs: [(String, Run)] = []
        for answer: Answer in [.proofUnderAnotherKey, .proofOverApprovalDomain, .proofForAnotherNonce,
                               .uppercaseProof, .noAnswer, .emptyBody] {
            runs.append(("\(answer)", try run(install: install, arguments: [String(port), "momonga"], stdin: "", answer: answer)))
        }
        runs.append(("no key blocks", try run(install: install, arguments: [String(port), "momonga"], stdin: "",
                                               answer: .validProof, withKeyBlocks: false)))
        runs.append(("no endpoint file", try run(install: install, arguments: [String(port), "momonga"], stdin: "",
                                                  answer: .validProof, removeEndpointFile: true)))
        runs.append(("port mismatch", try run(install: install, arguments: [String(port + 1), "momonga"], stdin: "",
                                               answer: .validProof)))
        runs.append(("uuidgen fails", try run(install: install, arguments: [String(port), "momonga"], stdin: "",
                                               answer: .validProof, uuidgenFails: true)))
        runs.append(("empty port argument", try run(install: install, arguments: ["", "momonga"], stdin: "",
                                                     answer: .validProof)))
        XCTAssertEqual(runs.count, 11)
        for (label, run) in runs {
            XCTAssertEqual(run.stdout, "", label)
            XCTAssertEqual(run.exitCode, 1, label)
            XCTAssertEqual(run.psInvocations, 0, label)
            XCTAssertFalse(run.curlRecord.contains(token), label)
            XCTAssertFalse(run.sequence.contains("other"), label)
        }
    }

    func test_headersHelper_momonga_emptyEndpointField_printsNothing_exits1_sendsNoChallenge() throws {
        let install = MCPHeadersHelperScript.install(toDirectory:)
        let runs: [(String, Run)] = [
            ("empty port in endpoint file", try run(install: install, arguments: [String(port), "momonga"], stdin: "",
                                                     answer: .validProof, endpointOverrides: ["port": ""])),
            ("empty token in endpoint file", try run(install: install, arguments: [String(port), "momonga"], stdin: "",
                                                      answer: .validProof, endpointOverrides: ["token": ""])),
        ]
        for (label, run) in runs {
            XCTAssertEqual(run.stdout, "", label)
            XCTAssertEqual(run.exitCode, 1, label)
            XCTAssertFalse(run.curlRecord.contains(token), label)
            XCTAssertFalse(run.sequence.contains("other"), label)
            XCTAssertEqual(run.sequence, [], label)
            XCTAssertEqual(run.psInvocations, 0, label)
        }
    }

    func test_headersHelper_withoutKindArgument_keepsThePsPath() throws {
        let run = try run(install: MCPHeadersHelperScript.install(toDirectory:), arguments: [String(port)],
                          stdin: "", answer: .validProof)
        XCTAssertEqual(run.stdout, "{\"Authorization\":\"Bearer \(token)\"}")
        XCTAssertGreaterThan(run.psInvocations, 0)
        XCTAssertEqual(run.sequence, [])
    }

    func test_headersHelper_otherKindArgument_keepsThePsPath() throws {
        let run = try run(install: MCPHeadersHelperScript.install(toDirectory:), arguments: [String(port), "codex"],
                          stdin: "", answer: .validProof, withPid: false)
        XCTAssertEqual(run.stdout, "{}")
        XCTAssertEqual(run.sequence, [])
    }

    func test_headersHelper_codexKind_failures_stillPrintEmptyObject_exit0() throws {
        let install = MCPHeadersHelperScript.install(toDirectory:)
        let runs: [(String, Run)] = [
            ("port mismatch", try run(install: install, arguments: [String(port + 1), "codex"], stdin: "",
                                       answer: .validProof)),
            ("no endpoint file", try run(install: install, arguments: [String(port), "codex"], stdin: "",
                                          answer: .validProof, removeEndpointFile: true)),
            ("empty port argument", try run(install: install, arguments: ["", "codex"], stdin: "",
                                             answer: .validProof)),
            ("empty port in endpoint file", try run(install: install, arguments: [String(port), "codex"], stdin: "",
                                                     answer: .validProof, endpointOverrides: ["port": ""])),
            ("empty token in endpoint file", try run(install: install, arguments: [String(port), "codex"], stdin: "",
                                                      answer: .validProof, endpointOverrides: ["token": ""])),
        ]
        for (label, run) in runs {
            XCTAssertEqual(run.stdout, "{}", label)
            XCTAssertEqual(run.exitCode, 0, label)
            XCTAssertFalse(run.sequence.contains("other"), label)
        }
        for (label, run) in runs where label.hasSuffix("in endpoint file") {
            XCTAssertEqual(run.psInvocations, 0, label)
            XCTAssertFalse(run.curlRecord.contains(token), label)
        }
    }
}
