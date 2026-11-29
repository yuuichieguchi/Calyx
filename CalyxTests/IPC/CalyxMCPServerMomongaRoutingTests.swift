import CryptoKit
import XCTest
@testable import Calyx

@MainActor
final class CalyxMCPServerMomongaRoutingTests: XCTestCase {

    private var server: CalyxMCPServer!
    private var registry: AgentRegistry!
    private var approvalInbox: ApprovalInboxStore!
    private let testToken = "momonga-routing-test-token"
    private let settingsSuiteName = "com.calyx.tests.CalyxMCPServerMomongaRoutingTests"
    private var agentEndpointDir: String!

    private let nonce = "6F1C2A9E-0B7D-4E21-9A53-C4D8E7F00112"
    private let livenessNonceHeader = "X-Calyx-Liveness-Nonce"

    override func setUp() async throws {
        try await super.setUp()
        CockpitSettings._testUseSuite(named: settingsSuiteName)
        agentEndpointDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).path
        server = CalyxMCPServer(agentEndpointDirectory: agentEndpointDir)
        registry = AgentRegistry()
        server.agentRegistry = registry
        approvalInbox = ApprovalInboxStore()
        server.approvalInbox = approvalInbox
        server.agentHookApprovalMemory = AgentHookApprovalMemory()
        server._testSetToken(testToken)
    }

    override func tearDown() async throws {
        await server.stopAndWait()
        server = nil
        registry = nil
        approvalInbox = nil
        if let agentEndpointDir { try? FileManager.default.removeItem(atPath: agentEndpointDir) }
        agentEndpointDir = nil
        CockpitSettings._testTeardownSuite(named: settingsSuiteName)
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func request(
        method: String = "POST", path: String, kind: String?, surface: UUID?, body: Data?,
        token: String? = nil, extraHeaders: [String: String] = [:]
    ) -> HTTPRequest {
        var headers: [String: String] = ["Authorization": "Bearer \(token ?? testToken)"]
        if let surface { headers["X-Calyx-Surface-ID"] = surface.uuidString }
        if let kind { headers["X-Calyx-Agent-Kind"] = kind }
        for (key, value) in extraHeaders { headers[key] = value }
        return HTTPRequest(method: method, path: path, headers: headers, body: body)
    }

    private func livenessRequest(
        method: String = "GET", path: String = "/liveness", headers: [String: String]
    ) -> HTTPRequest {
        HTTPRequest(method: method, path: path, headers: headers, body: nil)
    }

    private let permissionRequestBody = Data(
        #"{"hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"ls"}}"#.utf8
    )

    private func headerValue(_ name: String, in response: HTTPResponse) -> String? {
        response.headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    private func yieldToScheduler() async {
        for _ in 0..<50 { await Task.yield() }
    }

    private func expectedLivenessProof(keyBytes: Data, nonce: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(
            for: Data(("liveness\n" + nonce).utf8), using: SymmetricKey(data: keyBytes)
        )
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    private func sendAgentEvent(_ json: String, kind: String, surface: UUID) async -> HTTPResponse {
        await server.route(request: request(path: "/agent-event", kind: kind, surface: surface, body: Data(json.utf8)))
    }

    // MARK: - /agent-event

    func test_agentEvent_momongaKind_createsAMomongaRow() async {
        let surface = UUID()
        let response = await sendAgentEvent(
            #"{"hook_event_name":"SessionStart","session_id":"m1","event_id":"019ac3f0-0000-7000-8000-000000000001","client_id":"c-1","cwd":"/tmp/repo"}"#, kind: "momonga", surface: surface
        )
        XCTAssertEqual(response.statusCode, 204)
        XCTAssertEqual(registry.entries[surface]?.kind, "momonga")
        XCTAssertEqual(registry.entries[surface]?.sessionID, "m1")
    }

    func test_agentEvent_momongaStopFailure_settlesTheRowLikeStop() async {
        let surface = UUID()
        _ = await sendAgentEvent(#"{"hook_event_name":"SessionStart","session_id":"m1","event_id":"019ac3f0-0000-7000-8000-000000000002","client_id":"c-1"}"#, kind: "momonga", surface: surface)
        _ = await sendAgentEvent(#"{"hook_event_name":"UserPromptSubmit","session_id":"m1","event_id":"019ac3f0-0000-7000-8000-000000000003","client_id":"c-1","run_id":"r1"}"#, kind: "momonga", surface: surface)
        XCTAssertNotEqual(registry.entries[surface]?.state, .idle, "precondition: the prompt set the row working")

        let response = await sendAgentEvent(#"{"hook_event_name":"StopFailure","session_id":"m1","event_id":"019ac3f0-0000-7000-8000-000000000004","client_id":"c-1","run_id":"r1"}"#, kind: "momonga", surface: surface)

        XCTAssertEqual(response.statusCode, 204)
        XCTAssertEqual(registry.entries[surface]?.state, .idle)
    }

    // MARK: - Stop does not expire momonga approvals

    private func stopAfterSessionStart(kind: String, surface: UUID, stopName: String = "Stop") async {
        _ = await sendAgentEvent(#"{"hook_event_name":"SessionStart","session_id":"s1","event_id":"019ac3f0-0000-7000-8000-000000000005","client_id":"c-1"}"#, kind: kind, surface: surface)
        let pending = ApprovalRequest(
            id: UUID(),
            source: .agentHook(toolName: "Bash", kind: kind, summary: "ls", offers: .none),
            targetSurfaceID: surface, payload: "", createdAt: Date()
        )
        approvalInbox.submit(pending)
        XCTAssertEqual(approvalInbox.pending.count, 1, "precondition: one pending request")
        _ = await sendAgentEvent("{\"hook_event_name\":\"\(stopName)\",\"session_id\":\"s1\",\"event_id\":\"019ac3f0-0000-7000-8000-000000000006\",\"client_id\":\"c-1\",\"run_id\":\"r1\"}", kind: kind, surface: surface)
        XCTAssertEqual(registry.entries[surface]?.state, .idle, "precondition: the Stop settled the row idle")
    }

    func test_momongaStop_settlingIdle_leavesThePendingApproval() async {
        for stopName in ["Stop", "StopFailure", "StopCancelled"] {
            approvalInbox = ApprovalInboxStore()
            server.approvalInbox = approvalInbox
            await stopAfterSessionStart(kind: "momonga", surface: UUID(), stopName: stopName)
            XCTAssertEqual(approvalInbox.pending.count, 1, "[\(stopName)] a momonga Stop must not expire the request")
        }
    }

    func test_claudeCodeStop_settlingIdle_stillExpiresThePendingApproval() async {
        await stopAfterSessionStart(kind: "claude-code", surface: UUID())
        XCTAssertTrue(approvalInbox.pending.isEmpty)
    }

    // MARK: - /approval-request

    func test_approvalRequest_momonga_reachesTheInboxAsMomonga_andAllowIsTheCodexEnvelope() async throws {
        CockpitSettings.agentHookApprovalEnabled = true
        server.approvalSurfaceExists = { _ in true }
        let surface = UUID()
        let req = request(path: "/approval-request", kind: "momonga", surface: surface, body: permissionRequestBody)
        let task = Task { @MainActor in await self.server.route(request: req) }
        await yieldToScheduler()

        let pending = try XCTUnwrap(approvalInbox.pending.first, "a momonga PermissionRequest must be submitted")
        XCTAssertEqual(pending.targetSurfaceID, surface)
        guard case .agentHook(let toolName, let kind, _, _) = pending.source else {
            return XCTFail("expected an agent-hook source, got \(pending.source)")
        }
        XCTAssertEqual(toolName, "Bash")
        XCTAssertEqual(kind, "momonga")

        approvalInbox.decide(id: pending.id, .allowed)
        let response = await task.value
        XCTAssertEqual(response.statusCode, 200)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: try XCTUnwrap(response.body)) as? NSDictionary)
        XCTAssertEqual(json, [
            "hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": ["behavior": "allow"]],
        ] as NSDictionary)
    }

    func test_approvalRequest_momonga_denyIsTheCodexDenyEnvelope() async throws {
        CockpitSettings.agentHookApprovalEnabled = true
        server.approvalSurfaceExists = { _ in true }
        let req = request(path: "/approval-request", kind: "momonga", surface: UUID(), body: permissionRequestBody)
        let task = Task { @MainActor in await self.server.route(request: req) }
        await yieldToScheduler()

        let id = try XCTUnwrap(approvalInbox.pending.first?.id)
        approvalInbox.decide(id: id, .denied(.userRejected))
        let response = await task.value
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: try XCTUnwrap(response.body)) as? NSDictionary)
        XCTAssertEqual(json, [
            "hookSpecificOutput": [
                "hookEventName": "PermissionRequest",
                "decision": ["behavior": "deny", "message": "Denied from the Calyx approval inbox."],
            ],
        ] as NSDictionary)
    }

    func test_approvalRequest_hermesIsStillAnUnknownKind() async {
        CockpitSettings.agentHookApprovalEnabled = true
        server.approvalSurfaceExists = { _ in true }
        let response = await server.route(
            request: request(path: "/approval-request", kind: "hermes", surface: UUID(), body: permissionRequestBody)
        )
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertNil(response.body)
        XCTAssertTrue(approvalInbox.pending.isEmpty)
    }

    // MARK: - /liveness

    func test_liveness_keyPublished_answersTheProofOverLivenessAndNonce_withoutAnyAuthorization() async throws {
        try await server.start(token: testToken, preferredPort: 0)
        XCTAssertTrue(server.wakeProofKeyPublished, "precondition: start() published the key")
        let keyBytes = server.wakeProofKey.bytes

        let response = await server.route(request: livenessRequest(headers: [livenessNonceHeader: nonce]))

        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(headerValue("Content-Type", in: response), "text/plain; charset=utf-8")
        let body = String(data: try XCTUnwrap(response.body), encoding: .utf8)
        XCTAssertEqual(body, expectedLivenessProof(keyBytes: keyBytes, nonce: nonce))
        XCTAssertEqual(body?.count, 64)
    }

    func test_liveness_ignoresAWrongBearer() async throws {
        try await server.start(token: testToken, preferredPort: 0)
        let keyBytes = server.wakeProofKey.bytes

        let response = await server.route(request: livenessRequest(
            headers: [livenessNonceHeader: nonce, "Authorization": "Bearer wrong"]
        ))

        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(response.body.flatMap { String(data: $0, encoding: .utf8) },
                       expectedLivenessProof(keyBytes: keyBytes, nonce: nonce))
    }

    func test_liveness_differentNonces_getDifferentProofs() async throws {
        try await server.start(token: testToken, preferredPort: 0)
        let other = "00000000-0000-4000-8000-000000000000"
        let first = await server.route(request: livenessRequest(headers: [livenessNonceHeader: nonce]))
        let second = await server.route(request: livenessRequest(headers: [livenessNonceHeader: other]))
        XCTAssertEqual(second.body.flatMap { String(data: $0, encoding: .utf8) },
                       expectedLivenessProof(keyBytes: server.wakeProofKey.bytes, nonce: other))
        XCTAssertNotEqual(first.body, second.body)
    }

    func test_liveness_responseNeverCarriesTheTokenOrTheKeyBlocks() async throws {
        try await server.start(token: testToken, preferredPort: 0)
        let blocks = IPCWakeTestCrypto.blocksHex(keyBytes: server.wakeProofKey.bytes)
        let response = await server.route(request: livenessRequest(headers: [livenessNonceHeader: nonce]))
        let text = String(data: response.body ?? Data(), encoding: .utf8) ?? ""
        let headerText = response.headers.map { $0.key + ":" + $0.value }.joined(separator: "\n")
        for secret in [testToken, blocks.inner, blocks.outer] {
            XCTAssertFalse(text.contains(secret))
            XCTAssertFalse(headerText.contains(secret))
        }
    }

    func test_liveness_malformedOrMissingNonce_returns400() async throws {
        try await server.start(token: testToken, preferredPort: 0)
        let cases: [(String, [String: String])] = [
            ("missing", [:]),
            ("lowercase", [livenessNonceHeader: nonce.lowercased()]),
            ("garbage", [livenessNonceHeader: "garbage"]),
            ("empty", [livenessNonceHeader: ""]),
            ("braced", [livenessNonceHeader: "{" + nonce + "}"]),
            ("no dashes", [livenessNonceHeader: nonce.replacingOccurrences(of: "-", with: "")]),
            ("trailing newline", [livenessNonceHeader: nonce + "\n"]),
            ("wrong header", ["X-Calyx-Approval-Nonce": nonce]),
        ]
        for (label, headers) in cases {
            let response = await server.route(request: livenessRequest(headers: headers))
            XCTAssertEqual(response.statusCode, 400, label)
            XCTAssertNil(response.body, label)
        }
    }

    func test_liveness_keyNotPublished_returns204() async {
        XCTAssertFalse(server.wakeProofKeyPublished, "precondition: a server never started has no published key")
        let response = await server.route(request: livenessRequest(headers: [livenessNonceHeader: nonce]))
        XCTAssertEqual(response.statusCode, 204)
        XCTAssertNil(response.body)
    }

    func test_liveness_otherMethods_return404() async throws {
        try await server.start(token: testToken, preferredPort: 0)
        for method in ["POST", "PUT", "DELETE"] {
            let response = await server.route(request: livenessRequest(
                method: method, headers: [livenessNonceHeader: nonce, "Authorization": "Bearer \(testToken)"]
            ))
            XCTAssertEqual(response.statusCode, 404, method)
        }
    }

    // MARK: - Liveness message builder

    func test_livenessMessage_isTheDomainPrefixThenTheNonce() {
        XCTAssertEqual(LivenessProof.message(nonce: nonce), Data(("liveness\n" + nonce).utf8))
        XCTAssertEqual(LivenessProof.nonceHeader, "X-Calyx-Liveness-Nonce")
    }

    func test_livenessMessage_neverEqualsAnApprovalOrWakeMessage() {
        let nonces = [nonce, "00000000-0000-4000-8000-000000000000", "", "liveness", "approval",
                      "liveness\n" + nonce, "approval\n" + nonce]
        let notes = ["", "\n", nonce, "liveness", "liveness\n" + nonce, "approval\n", "x"]
        let bodies = [Data(), Data("\n".utf8), Data(nonce.utf8), Data("{}".utf8)]
        for livenessNonce in nonces {
            let liveness = LivenessProof.message(nonce: livenessNonce)
            for other in nonces {
                for body in bodies {
                    XCTAssertNotEqual(liveness, ApprovalHookResponse.message(nonce: other, body: body),
                                      "liveness(\(livenessNonce.debugDescription)) vs approval(\(other.debugDescription))")
                }
                for note in notes where UUID(uuidString: other) != nil {
                    XCTAssertNotEqual(liveness, Data((other + "\n" + note).utf8),
                                      "liveness(\(livenessNonce.debugDescription)) vs wake(\(other), \(note.debugDescription))")
                }
            }
        }
    }

    func test_livenessProof_differsFromTheApprovalAndWakeProofsForTheSameNonce() {
        let key = IPCWakeProofKey(bytes: Data(repeating: 0x2A, count: 32))
        let liveness = key.proof(over: LivenessProof.message(nonce: nonce))
        XCTAssertNotEqual(liveness, key.proof(over: ApprovalHookResponse.message(nonce: nonce, body: Data())))
        XCTAssertNotEqual(liveness, key.proof(nonce: nonce, note: ""))
        XCTAssertEqual(liveness, expectedLivenessProof(keyBytes: key.bytes, nonce: nonce))
    }

    // MARK: - Momonga client records end to end

    func test_agentEvent_momongaClients_rowFollowsTheNewestOpenClient_thenFallsBack() async {
        let procs = FakeMomongaProcesses()
        procs.spawn(4242, at: MomongaTestTime.at(0))
        procs.spawn(4343, at: MomongaTestTime.at(0))
        registry.momongaLiveness = procs.liveness
        let surface = UUID()
        let startedAt = MomongaTestTime.startedAtText

        _ = await sendAgentEvent("""
        {"hook_event_name":"SessionStart","session_id":"s-a","event_id":"019ac3f0-0000-7000-8000-000000000007","client_id":"0190a","client_pid":4242,"client_started_at":"\(startedAt)"}
        """, kind: "momonga", surface: surface)
        _ = await sendAgentEvent("""
        {"hook_event_name":"SessionStart","session_id":"s-b","event_id":"019ac3f0-0000-7000-8000-000000000008","client_id":"0190b","client_pid":4343,"client_started_at":"\(startedAt)"}
        """, kind: "momonga", surface: surface)
        _ = await sendAgentEvent("""
        {"hook_event_name":"UserPromptSubmit","session_id":"s-b","event_id":"019ac3f0-0000-7000-8000-000000000009","client_id":"0190b","run_id":"0190r1","client_pid":4343,"client_started_at":"\(startedAt)"}
        """, kind: "momonga", surface: surface)
        let late = await sendAgentEvent("""
        {"hook_event_name":"UserPromptSubmit","session_id":"s-a","event_id":"019ac3f0-0000-7000-8000-00000000000a","client_id":"0190a","run_id":"0190r0","client_pid":4242,"client_started_at":"\(startedAt)"}
        """, kind: "momonga", surface: surface)

        XCTAssertEqual(late.statusCode, 204)
        XCTAssertEqual(registry.entries[surface]?.sessionID, "s-b")
        XCTAssertEqual(registry.entries[surface]?.state, .working)

        _ = await sendAgentEvent("""
        {"hook_event_name":"SessionEnd","session_id":"s-b","event_id":"019ac3f0-0000-7000-8000-00000000000b","client_id":"0190b","client_pid":4343,"client_started_at":"\(startedAt)"}
        """, kind: "momonga", surface: surface)

        XCTAssertEqual(registry.entries[surface]?.sessionID, "s-a")
        XCTAssertEqual(registry.entries[surface]?.state, .working)
        XCTAssertEqual(registry.entries[surface]?.kind, "momonga")
    }

    func test_agentEvent_momongaWithoutClientID_createsNoRow() async {
        let surface = UUID()
        let response = await sendAgentEvent(#"{"hook_event_name":"SessionStart","session_id":"m1"}"#, kind: "momonga", surface: surface)
        XCTAssertEqual(response.statusCode, 204)
        XCTAssertNil(registry.entries[surface])
    }
}
