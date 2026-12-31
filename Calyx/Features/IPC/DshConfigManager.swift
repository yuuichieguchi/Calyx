// DshConfigManager.swift
// Calyx
//
// Manages reading/writing ~/.dsh/cordis.patch.yml for the Calyx IPC and
// Calyx MCP `@deepseek-ai/dsh-mcp-client` entries.

import Foundation

// MARK: - DshConfigError

enum DshConfigError: Error, LocalizedError {
    case directoryNotFound

    var errorDescription: String? {
        switch self {
        case .directoryNotFound:
            return "The ~/.dsh/ directory does not exist"
        }
    }
}

// MARK: - DshConfigManager

struct DshConfigManager: Sendable {

    // MARK: - Constants

    static let beginLine = "# BEGIN CALYX IPC (managed by Calyx, do not edit)"
    static let endLine = "# END CALYX IPC"

    private static let ownedItemIDs: Set<String> = ["calyx-ipc", "calyx-mcp"]

    private static let markerEditor = MarkerConfigDocumentEditor(
        beginLine: beginLine,
        endLine: endLine,
        isOwnBodyLine: { doc, index in
            isOwnBodyLine(DshPatchDocument.lineString(doc, index))
        },
        foreignBodyBytes: { doc, bodyLines in
            DshPatchDocument.foreignInsertItemsBytes(in: doc, bodyLines: bodyLines, ownedItemIDs: ownedItemIDs)
        }
    )

    // MARK: - Public API

    /// Upserts Calyx's `# BEGIN CALYX IPC` ... `# END CALYX IPC` block in
    /// `~/.dsh/cordis.patch.yml`, inserting `calyx-ipc` (`/mcp`) and
    /// `calyx-mcp` (`/calyx-mcp`) via `@deepseek-ai/dsh-mcp-client`.
    ///
    /// `failOnStartupError: false` ensures a DSH profile started while
    /// Calyx is closed still boots normally instead of rolling back its
    /// fiber. `!!js` header expressions read `CALYX_SURFACE_ID`,
    /// `CALYX_SESSION_ID`, `HERDR_PANE_ID`, and `HERDR_SOCKET_PATH` from
    /// the DSH process environment at launch time.
    static func enableIPC(port: Int, token: String, configPath: String? = nil) throws {
        let path = configPath ?? defaultConfigPath
        let resolvedPath = try ConfigFileUtils.resolveConfigPath(path)
        let parentDir = (resolvedPath as NSString).deletingLastPathComponent

        guard ConfigFileUtils.directoryExists(at: parentDir) else {
            throw DshConfigError.directoryNotFound
        }

        let ipcURLScalar = try DshPatchDocument.yamlSingleQuotedScalar("http://127.0.0.1:\(port)/mcp")
        let mcpURLScalar = try DshPatchDocument.yamlSingleQuotedScalar("http://127.0.0.1:\(port)\(HTTPParser.calyxMCPPath)")
        let authScalar = try DshPatchDocument.yamlSingleQuotedScalar("Bearer \(token)")

        let body = managedBlockBody(
            ipcURLScalar: ipcURLScalar,
            mcpURLScalar: mcpURLScalar,
            authScalar: authScalar
        )

        // 0600: this block carries the bearer token; ~/.dsh/cordis.patch.yml
        // is shared with DshPluginManager's secret-free hooks block (which
        // uses mode: nil), mirroring CodexConfigManager + CodexHooksConfigManager.
        try ConfigFileUtils.withExclusiveConfig(path: path, mode: 0o600) { current in
            let prepared = DshPatchDocument.stripStandaloneEmptyArrayPlaceholder(in: current)
            return try markerEditor.upsertBlock(body: body, in: prepared)
        }
    }

    static func disableIPC(configPath: String? = nil) throws {
        let path = configPath ?? defaultConfigPath

        try ConfigFileUtils.withExclusiveConfig(path: path) { current in
            let removed = try markerEditor.removeBlock(in: current)
            return DshPatchDocument.restoreEmptyArrayPlaceholderIfNeeded(
                afterRemovingFrom: current,
                removed: removed
            )
        }
    }

    static func isIPCEnabled(configPath: String? = nil) -> Bool {
        guard let path = try? ConfigFileUtils.resolveConfigPath(configPath ?? defaultConfigPath),
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return false
        }
        return markerEditor.containsBlock(in: data)
    }

    // MARK: - Private

    private static var defaultConfigPath: String {
        AgentToolPaths.dshPatchPath
    }

    private static func managedBlockBody(
        ipcURLScalar: String,
        mcpURLScalar: String,
        authScalar: String
    ) -> String {
        """
        - insert:
            - id: calyx-ipc
              name: '@deepseek-ai/dsh-mcp-client'
              config:
                transport: streamable-http
                serverName: calyx-ipc
                url: \(ipcURLScalar)
                failOnStartupError: false
                headers:
                  Authorization: \(authScalar)
                  X-Calyx-Agent-Kind: \(AgentEntry.dshKind)
                  X-Calyx-Surface-ID: !!js process.env.CALYX_SURFACE_ID ?? ''
                  X-Calyx-Session-ID: !!js process.env.CALYX_SESSION_ID ?? ''
            - id: calyx-mcp
              name: '@deepseek-ai/dsh-mcp-client'
              config:
                transport: streamable-http
                serverName: calyx-mcp
                url: \(mcpURLScalar)
                failOnStartupError: false
                headers:
                  Authorization: \(authScalar)
                  X-Calyx-Agent-Kind: \(AgentEntry.dshKind)
                  X-Calyx-Surface-ID: !!js process.env.CALYX_SURFACE_ID ?? ''
                  X-Calyx-Session-ID: !!js process.env.CALYX_SESSION_ID ?? ''
                  X-Calyx-Herdr-Pane-ID: !!js process.env.HERDR_PANE_ID ?? ''
                  X-Calyx-Herdr-Socket-Path: !!js process.env.HERDR_SOCKET_PATH ?? ''
        """
    }

    private static func isOwnBodyLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.hasPrefix("#") { return true }
        let ownPrefixes = [
            "- insert:",
            "- id: calyx-ipc",
            "- id: calyx-mcp",
            "name: '@deepseek-ai/dsh-mcp-client'",
            "config:",
            "transport:",
            "serverName: calyx-ipc",
            "serverName: calyx-mcp",
            "url:",
            "failOnStartupError:",
            "headers:",
            "Authorization:",
            "X-Calyx-Agent-Kind:",
            "X-Calyx-Surface-ID:",
            "X-Calyx-Session-ID:",
            "X-Calyx-Herdr-Pane-ID:",
            "X-Calyx-Herdr-Socket-Path:",
        ]
        return ownPrefixes.contains { trimmed.hasPrefix($0) }
    }
}
