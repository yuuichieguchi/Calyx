import XCTest
@testable import Calyx

final class MomongaConfigManagerTests: XCTestCase {

    private var tempDir: String!
    private var configPath: String!
    private var helperPath: String!
    private let token = String(repeating: "7c", count: 32)

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        try! FileManager.default.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        configPath = tempDir + "/.momonga/mcp/calyx.json"
        helperPath = tempDir + "/Application Support/Calyx/bin/calyx-mcp-headers"
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: tempDir)
        tempDir = nil
        super.tearDown()
    }

    private func enable(port: Int = 41830) throws {
        try MomongaConfigManager.enableIPC(port: port, token: token, headersHelperPath: helperPath, configPath: configPath)
    }

    private func readRoot() throws -> [String: Any] {
        let data = try XCTUnwrap(FileManager.default.contents(atPath: configPath), "the MCP file must exist")
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func expectedIPC(port: Int) -> NSDictionary {
        [
            "type": "http",
            "url": "http://127.0.0.1:\(port)/mcp",
            "headersHelper": "\"\(helperPath!)\" \(port) momonga",
            "hosts": ["127.0.0.1"],
            "keepEnv": ["CALYX_SESSION_ID", "CALYX_SURFACE_ID", "CALYX_ENDPOINT_FILE"],
            "headers": [
                "X-Calyx-Agent-Kind": "momonga",
                "X-Calyx-Session-ID": "${CALYX_SESSION_ID:-}",
                "X-Calyx-Surface-ID": "${CALYX_SURFACE_ID:-}",
            ],
        ]
    }

    private func expectedMCP(port: Int) -> NSDictionary {
        [
            "type": "http",
            "url": "http://127.0.0.1:\(port)/calyx-mcp",
            "headersHelper": "\"\(helperPath!)\" \(port) momonga",
            "hosts": ["127.0.0.1"],
            "keepEnv": ["CALYX_SESSION_ID", "CALYX_SURFACE_ID", "CALYX_ENDPOINT_FILE", "HERDR_PANE_ID", "HERDR_SOCKET_PATH"],
            "headers": [
                "X-Calyx-Agent-Kind": "momonga",
                "X-Calyx-Session-ID": "${CALYX_SESSION_ID:-}",
                "X-Calyx-Surface-ID": "${CALYX_SURFACE_ID:-}",
                "X-Calyx-Herdr-Pane-ID": "${HERDR_PANE_ID:-}",
                "X-Calyx-Herdr-Socket-Path": "${HERDR_SOCKET_PATH:-}",
            ],
        ]
    }

    func test_calyxMCPPath_isTheSpelledPath() {
        XCTAssertEqual(HTTPParser.calyxMCPPath, "/calyx-mcp")
    }

    func test_enable_writesExactlyTheTwoServers() throws {
        try enable()
        let root = try readRoot()
        XCTAssertEqual(Set(root.keys), ["mcpServers"])
        let servers = try XCTUnwrap(root["mcpServers"] as? [String: Any])
        XCTAssertEqual(Set(servers.keys), ["calyx-ipc", "calyx-mcp"])
        XCTAssertEqual(servers["calyx-ipc"] as? NSDictionary, expectedIPC(port: 41830))
        XCTAssertEqual(servers["calyx-mcp"] as? NSDictionary, expectedMCP(port: 41830))
    }

    func test_enable_tokenAppearsNowhere_andNoAuthorizationHeader() throws {
        try enable()
        let text = try String(contentsOfFile: configPath, encoding: .utf8)
        XCTAssertFalse(text.contains(token))
        XCTAssertFalse(text.contains("Authorization"))
        XCTAssertFalse(text.contains("Bearer"))
    }

    func test_enable_listsTheKeepEnvArrayInTheSpecifiedOrder() throws {
        try enable()
        let servers = try XCTUnwrap(try readRoot()["mcpServers"] as? [String: Any])
        XCTAssertEqual((servers["calyx-ipc"] as? [String: Any])?["keepEnv"] as? [String],
                       ["CALYX_SESSION_ID", "CALYX_SURFACE_ID", "CALYX_ENDPOINT_FILE"])
        XCTAssertEqual((servers["calyx-mcp"] as? [String: Any])?["keepEnv"] as? [String],
                       ["CALYX_SESSION_ID", "CALYX_SURFACE_ID", "CALYX_ENDPOINT_FILE", "HERDR_PANE_ID", "HERDR_SOCKET_PATH"])
    }

    func test_enable_withANewPort_rewritesBothURLsAndTheHelperPort() throws {
        try enable(port: 41830)
        try enable(port: 41907)
        let servers = try XCTUnwrap(try readRoot()["mcpServers"] as? [String: Any])
        XCTAssertEqual(servers["calyx-ipc"] as? NSDictionary, expectedIPC(port: 41907))
        XCTAssertEqual(servers["calyx-mcp"] as? NSDictionary, expectedMCP(port: 41907))
        XCTAssertFalse(try String(contentsOfFile: configPath, encoding: .utf8).contains("41830"))
    }

    func test_enable_createsTheFileWithMode0600() throws {
        try enable()
        let attributes = try FileManager.default.attributesOfItem(atPath: configPath)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func test_enable_overwritesAForeignFileWholesale() throws {
        try FileManager.default.createDirectory(atPath: (configPath as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try Data(#"{"mcpServers":{"other":{"type":"http","url":"http://x"}},"extra":true}"#.utf8)
            .write(to: URL(fileURLWithPath: configPath))
        try enable()
        let root = try readRoot()
        XCTAssertEqual(Set(root.keys), ["mcpServers"])
        XCTAssertEqual(Set(try XCTUnwrap(root["mcpServers"] as? [String: Any]).keys), ["calyx-ipc", "calyx-mcp"])
    }

    func test_disable_deletesTheFile_andDetectionAgrees() throws {
        XCTAssertFalse(MomongaConfigManager.isIPCEnabled(configPath: configPath))
        try enable()
        XCTAssertTrue(MomongaConfigManager.isIPCEnabled(configPath: configPath))
        try MomongaConfigManager.disableIPC(configPath: configPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: configPath))
        XCTAssertFalse(MomongaConfigManager.isIPCEnabled(configPath: configPath))
    }

    func test_disable_whenAbsent_isANoOp() throws {
        XCTAssertNoThrow(try MomongaConfigManager.disableIPC(configPath: configPath))
        XCTAssertFalse(FileManager.default.fileExists(atPath: configPath))
    }

    func test_defaultConfigPath_isUnderThePathRootScopedMomongaDirectory() {
        XCTAssertEqual(MomongaConfigManager.defaultConfigPath, AgentToolPaths.momongaConfigDirectory + "/mcp/calyx.json")
    }
}

final class IPCConfigManagerMomongaWiringTests: XCTestCase {

    private struct UnsafeEnvironment: Error, CustomStringConvertible { let description: String }

    private var momongaDirectory: String!
    private var aside: String?
    private var owns = false

    override func setUpWithError() throws {
        try super.setUpWithError()
        let root = try XCTUnwrap(CalyxPathRoot.testRoot, "CalyxPathRoot.testRoot must be set in the unit-test host")
        momongaDirectory = AgentToolPaths.momongaConfigDirectory
        guard momongaDirectory.hasPrefix(root + "/") else {
            throw UnsafeEnvironment(description: "\(momongaDirectory!) does not lie beneath the test root \(root)")
        }
        if FileManager.default.fileExists(atPath: momongaDirectory) {
            let destination = root + "/IPCConfigManagerMomongaWiringTests-aside-" + UUID().uuidString
            try FileManager.default.moveItem(atPath: momongaDirectory, toPath: destination)
            aside = destination
        }
        owns = true
    }

    override func tearDown() {
        if owns {
            _ = IPCConfigManager.disableIPC()
            try? FileManager.default.removeItem(atPath: momongaDirectory)
            if let aside { try? FileManager.default.moveItem(atPath: aside, toPath: momongaDirectory) }
        }
        aside = nil
        owns = false
        super.tearDown()
    }

    private func isSuccess(_ status: ConfigStatus) -> Bool {
        if case .success = status { return true }
        return false
    }

    private func isSkipped(_ status: ConfigStatus) -> Bool {
        if case .skipped = status { return true }
        return false
    }

    private var mcpPath: String { momongaDirectory + "/mcp/calyx.json" }

    func test_enable_withoutMomongaDirectory_skipsTheMomongaAxis() {
        let result = IPCConfigManager.enableIPC(port: 41830, token: String(repeating: "ab", count: 32), grokVersion: nil)
        XCTAssertTrue(isSkipped(result.momonga))
        XCTAssertFalse(FileManager.default.fileExists(atPath: mcpPath))
    }

    func test_enableThenDisable_writesAndRemovesTheMomongaFile() throws {
        try FileManager.default.createDirectory(atPath: momongaDirectory, withIntermediateDirectories: true)
        let token = String(repeating: "ab", count: 32)

        let enabled = IPCConfigManager.enableIPC(port: 41830, token: token, grokVersion: nil)
        XCTAssertTrue(isSuccess(enabled.momonga))
        XCTAssertTrue(FileManager.default.fileExists(atPath: mcpPath))
        XCTAssertFalse(try String(contentsOfFile: mcpPath, encoding: .utf8).contains(token))
        XCTAssertTrue(IPCConfigManager.isIPCEnabled().momonga)

        let disabled = IPCConfigManager.disableIPC()
        XCTAssertTrue(isSuccess(disabled.momonga))
        XCTAssertFalse(FileManager.default.fileExists(atPath: mcpPath))
        XCTAssertFalse(IPCConfigManager.isIPCEnabled().momonga)
    }
}
