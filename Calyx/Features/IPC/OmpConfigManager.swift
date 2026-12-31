// OmpConfigManager.swift
// Calyx
//
// Manages reading/writing ~/.omp/agent/mcp.json for the Calyx IPC MCP server.

import Foundation

// MARK: - OmpConfigError

enum OmpConfigError: Error, LocalizedError {
    case directoryNotFound

    var errorDescription: String? {
        switch self {
        case .directoryNotFound:
            return "The ~/.omp/agent/ directory does not exist"
        }
    }
}

// MARK: - OmpConfigManager

struct OmpConfigManager: Sendable {

    private static let mcpServersKey = "mcpServers"
    private static let calyxIPCKey = "calyx-ipc"
    private static let calyxMCPKey = "calyx-mcp"

    // MARK: - Public API

    /// Writes `mcpServers.calyx-ipc` and `mcpServers.calyx-mcp` into
    /// `~/.omp/agent/mcp.json`.
    ///
    /// Oh My Pi expands `${VAR:-}` header values from its process
    /// environment and drops empty resolved headers before connecting.
    /// It also resolves `!command` header values through `/bin/sh -c`,
    /// omitting the header when the command prints nothing and
    /// invalidating cached command results on 401/403 responses. When
    /// `headersHelperPath` is non-nil, `Authorization` uses `!` to pipe
    /// `calyx-mcp-headers <port>` into `sed`, keeping `mcp.json` free of
    /// bearer token bytes while picking up rotated tokens automatically.
    /// When `headersHelperPath` is nil, `Authorization` falls back to the
    /// literal `Bearer <token>` header.
    static func enableIPC(
        port: Int,
        token: String,
        headersHelperPath: String? = nil,
        configPath: String? = nil
    ) throws {
        let path = configPath ?? defaultConfigPath
        let resolvedPath = try ConfigFileUtils.resolveConfigPath(path)
        let parentDir = (resolvedPath as NSString).deletingLastPathComponent

        guard ConfigFileUtils.directoryExists(at: parentDir) else {
            throw OmpConfigError.directoryNotFound
        }

        let authorizationValue: String
        if let headersHelperPath {
            let helper = MCPHeadersHelperScript.helperCommand(path: headersHelperPath, port: port)
            authorizationValue = "!\(helper) | /usr/bin/sed -n 's/.*\"Bearer \\([^\"]*\\)\".*/Bearer \\1/p'"
        } else {
            authorizationValue = "Bearer \(token)"
        }

        let calyxEntry: [String: Any] = [
            "type": "http",
            "url": "http://127.0.0.1:\(port)/mcp",
            "headers": [
                "Authorization": authorizationValue,
                "X-Calyx-Agent-Kind": AgentEntry.ompKind,
                "X-Calyx-Surface-ID": "${CALYX_SURFACE_ID:-}",
                "X-Calyx-Session-ID": "${CALYX_SESSION_ID:-}",
            ],
        ]
        let entryData = try JSONSerialization.data(withJSONObject: calyxEntry, options: [.sortedKeys])

        let calyxMCPEntry: [String: Any] = [
            "type": "http",
            "url": "http://127.0.0.1:\(port)\(HTTPParser.calyxMCPPath)",
            "headers": [
                "Authorization": authorizationValue,
                "X-Calyx-Agent-Kind": AgentEntry.ompKind,
                "X-Calyx-Surface-ID": "${CALYX_SURFACE_ID:-}",
                "X-Calyx-Session-ID": "${CALYX_SESSION_ID:-}",
                "X-Calyx-Herdr-Pane-ID": "${HERDR_PANE_ID:-}",
                "X-Calyx-Herdr-Socket-Path": "${HERDR_SOCKET_PATH:-}",
            ],
        ]
        let calyxMCPEntryData = try JSONSerialization.data(withJSONObject: calyxMCPEntry, options: [.sortedKeys])

        // 0600: fallback writes carry the bearer token; matched with
        // ClaudeConfigManager and CodexConfigManager.
        try ConfigFileUtils.withExclusiveConfig(path: path, mode: 0o600) { current in
            let withIPC = try JSONConfigDocumentEditor.setValue(entryData, at: [mcpServersKey, calyxIPCKey], in: current)
            return try JSONConfigDocumentEditor.setValue(calyxMCPEntryData, at: [mcpServersKey, calyxMCPKey], in: withIPC)
        }
    }

    static func disableIPC(configPath: String? = nil) throws {
        let path = configPath ?? defaultConfigPath
        try ConfigFileUtils.withExclusiveConfig(path: path) { current in
            let withoutIPC = try JSONConfigDocumentEditor.removeValue(at: [mcpServersKey, calyxIPCKey], in: current)
            return try JSONConfigDocumentEditor.removeValue(at: [mcpServersKey, calyxMCPKey], in: withoutIPC)
        }
    }

    static func isIPCEnabled(configPath: String? = nil) -> Bool {
        guard let path = try? ConfigFileUtils.resolveConfigPath(configPath ?? defaultConfigPath),
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return false
        }
        return JSONConfigDocumentEditor.containsValue(at: [mcpServersKey, calyxIPCKey], in: data)
            || JSONConfigDocumentEditor.containsValue(at: [mcpServersKey, calyxMCPKey], in: data)
    }

    // MARK: - Private

    private static var defaultConfigPath: String {
        AgentToolPaths.ompMCPConfigPath
    }
}
