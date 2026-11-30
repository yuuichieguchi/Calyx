import Foundation

enum MomongaConfigError: Error, LocalizedError {
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .writeFailed(let reason):
            return "Failed to write MomongaCode MCP file: \(reason)"
        }
    }
}

struct MomongaConfigManager: Sendable {

    static let fileName = "calyx.json"

    private static let ipcServerName = "calyx-ipc"
    private static let calyxMCPServerName = "calyx-mcp"

    private static let ipcKeepEnv = ["CALYX_SESSION_ID", "CALYX_SURFACE_ID", "CALYX_ENDPOINT_FILE"]
    private static let calyxMCPKeepEnv = ipcKeepEnv + ["HERDR_PANE_ID", "HERDR_SOCKET_PATH"]

    private static let ipcHeaders: [String: String] = [
        "X-Calyx-Agent-Kind": AgentEntry.momongaKind,
        "X-Calyx-Session-ID": "${CALYX_SESSION_ID:-}",
        "X-Calyx-Surface-ID": "${CALYX_SURFACE_ID:-}",
    ]
    private static let calyxMCPHeaders: [String: String] = ipcHeaders.merging([
        "X-Calyx-Herdr-Pane-ID": "${HERDR_PANE_ID:-}",
        "X-Calyx-Herdr-Socket-Path": "${HERDR_SOCKET_PATH:-}",
    ]) { _, new in new }

    static func enableIPC(port: Int, token: String, headersHelperPath: String, configPath: String? = nil) throws {
        let path = try ConfigFileUtils.resolveConfigPath(configPath ?? defaultConfigPath)
        let directory = (path as NSString).deletingLastPathComponent
        if !FileManager.default.fileExists(atPath: directory) {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        }

        let helper = MCPHeadersHelperScript.helperCommand(path: headersHelperPath, port: port)
            + " " + AgentEntry.momongaKind
        let servers: [String: Any] = [
            ipcServerName: server(
                url: "http://127.0.0.1:\(port)/mcp", helper: helper, keepEnv: ipcKeepEnv, headers: ipcHeaders
            ),
            calyxMCPServerName: server(
                url: "http://127.0.0.1:\(port)\(HTTPParser.calyxMCPPath)", helper: helper,
                keepEnv: calyxMCPKeepEnv, headers: calyxMCPHeaders
            ),
        ]
        guard let data = try? JSONSerialization.data(
            withJSONObject: ["mcpServers": servers], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ) else {
            throw MomongaConfigError.writeFailed("JSON encoding failed")
        }
        try ConfigFileUtils.withExclusiveConfig(path: path, mode: 0o600, restoreModeOnNoWrite: true) { _ in data }
    }

    static func disableIPC(configPath: String? = nil) throws {
        let path = configPath ?? defaultConfigPath
        try ConfigFileUtils.withExclusiveConfig(path: path) { _ in nil }
    }

    static func isIPCEnabled(configPath: String? = nil) -> Bool {
        guard let path = try? ConfigFileUtils.resolveConfigPath(configPath ?? defaultConfigPath),
              let data = FileManager.default.contents(atPath: path),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = root["mcpServers"] as? [String: Any] else {
            return false
        }
        return servers[ipcServerName] != nil
    }

    private static func server(
        url: String, helper: String, keepEnv: [String], headers: [String: String]
    ) -> [String: Any] {
        [
            "type": "http",
            "url": url,
            "headersHelper": helper,
            "hosts": ["127.0.0.1"],
            "keepEnv": keepEnv,
            "headers": headers,
        ]
    }

    static var defaultConfigPath: String {
        AgentToolPaths.momongaConfigDirectory + "/mcp/" + fileName
    }
}
