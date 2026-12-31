// CodeBuddyConfigManager.swift
// Calyx
//
// Manages reading/writing CodeBuddy Code's user-scope MCP config
// (~/.codebuddy/.mcp.json, ~/.codebuddy/mcp.json, or ~/.codebuddy.json)
// for the Calyx IPC MCP server.

import Foundation

// MARK: - CodeBuddyConfigError

enum CodeBuddyConfigError: Error, LocalizedError {
    case directoryNotFound

    var errorDescription: String? {
        switch self {
        case .directoryNotFound:
            return "The ~/.codebuddy/ directory does not exist"
        }
    }
}

// MARK: - CodeBuddyConfigManager

struct CodeBuddyConfigManager: Sendable {

    private static let mcpServersKey = "mcpServers"
    private static let calyxIPCKey = "calyx-ipc"
    private static let calyxMCPKey = "calyx-mcp"

    // MARK: - Public API

    /// Writes `mcpServers.calyx-ipc` and `mcpServers.calyx-mcp` into
    /// CodeBuddy Code's user-scope MCP config file.
    ///
    /// CodeBuddy reads user MCP servers from the first existing candidate
    /// in `[~/.codebuddy/.mcp.json, ~/.codebuddy/mcp.json, ~/.codebuddy.json]`,
    /// defaulting to `~/.codebuddy/.mcp.json` when none exists. Resolving
    /// the same candidate list preserves any existing user servers in
    /// `mcp.json` or `.codebuddy.json` instead of shadowing them behind a
    /// newly created `.mcp.json`.
    static func enableIPC(port: Int, token: String, configPath: String? = nil) throws {
        let targetPaths: (active: String, staleCandidates: [String])
        if let configPath {
            let resolvedPath = try ConfigFileUtils.resolveConfigPath(configPath)
            let parentDir = (resolvedPath as NSString).deletingLastPathComponent
            guard ConfigFileUtils.directoryExists(at: parentDir) else {
                throw CodeBuddyConfigError.directoryNotFound
            }
            targetPaths = (configPath, [])
        } else {
            guard ConfigFileUtils.directoryExists(at: AgentToolPaths.codeBuddyConfigDirectory) else {
                throw CodeBuddyConfigError.directoryNotFound
            }
            let candidates = AgentToolPaths.codeBuddyMCPCandidatePaths
            let active = AgentToolPaths.codeBuddyMCPConfigPath
            let stale = candidates.filter { $0 != active && FileManager.default.fileExists(atPath: $0) }
            targetPaths = (active, stale)
        }

        let calyxEntry: [String: Any] = [
            "type": "http",
            "url": "http://127.0.0.1:\(port)/mcp",
            "headers": [
                "Authorization": "Bearer \(token)",
                "X-Calyx-Agent-Kind": AgentEntry.codeBuddyKind,
                "X-Calyx-Surface-ID": "${CALYX_SURFACE_ID:-}",
                "X-Calyx-Session-ID": "${CALYX_SESSION_ID:-}",
            ],
        ]
        let entryData = try JSONSerialization.data(withJSONObject: calyxEntry, options: [.sortedKeys])

        let calyxMCPEntry: [String: Any] = [
            "type": "http",
            "url": "http://127.0.0.1:\(port)\(HTTPParser.calyxMCPPath)",
            "headers": [
                "Authorization": "Bearer \(token)",
                "X-Calyx-Agent-Kind": AgentEntry.codeBuddyKind,
                "X-Calyx-Surface-ID": "${CALYX_SURFACE_ID:-}",
                "X-Calyx-Session-ID": "${CALYX_SESSION_ID:-}",
                "X-Calyx-Herdr-Pane-ID": "${HERDR_PANE_ID:-}",
                "X-Calyx-Herdr-Socket-Path": "${HERDR_SOCKET_PATH:-}",
            ],
        ]
        let calyxMCPEntryData = try JSONSerialization.data(withJSONObject: calyxMCPEntry, options: [.sortedKeys])

        try ConfigFileUtils.withExclusiveConfig(path: targetPaths.active, mode: 0o600) { current in
            let withIPC = try JSONConfigDocumentEditor.setValue(entryData, at: [mcpServersKey, calyxIPCKey], in: current)
            return try JSONConfigDocumentEditor.setValue(calyxMCPEntryData, at: [mcpServersKey, calyxMCPKey], in: withIPC)
        }

        for stalePath in targetPaths.staleCandidates {
            try removeEntries(atPath: stalePath)
        }
    }

    static func disableIPC(configPath: String? = nil) throws {
        if let configPath {
            try removeEntries(atPath: configPath)
            return
        }
        for candidate in AgentToolPaths.codeBuddyMCPCandidatePaths {
            try removeEntries(atPath: candidate)
        }
    }

    static func isIPCEnabled(configPath: String? = nil) -> Bool {
        if let configPath {
            return fileContainsCalyxEntries(atPath: configPath)
        }
        return AgentToolPaths.codeBuddyMCPCandidatePaths.contains { fileContainsCalyxEntries(atPath: $0) }
    }

    // MARK: - Private

    private static func removeEntries(atPath path: String) throws {
        try ConfigFileUtils.withExclusiveConfig(path: path) { current in
            let withoutIPC = try JSONConfigDocumentEditor.removeValue(at: [mcpServersKey, calyxIPCKey], in: current)
            return try JSONConfigDocumentEditor.removeValue(at: [mcpServersKey, calyxMCPKey], in: withoutIPC)
        }
    }

    private static func fileContainsCalyxEntries(atPath rawPath: String) -> Bool {
        guard let path = try? ConfigFileUtils.resolveConfigPath(rawPath),
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return false
        }
        return JSONConfigDocumentEditor.containsValue(at: [mcpServersKey, calyxIPCKey], in: data)
            || JSONConfigDocumentEditor.containsValue(at: [mcpServersKey, calyxMCPKey], in: data)
    }
}
