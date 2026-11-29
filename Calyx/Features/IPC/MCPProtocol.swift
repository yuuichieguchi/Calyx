//
//  MCPProtocol.swift
//  Calyx
//
//  MCP (Model Context Protocol) message types and router for the Calyx IPC system.
//  JSON-RPC base types live in JSONRPC.swift.
//

import Foundation

// MARK: - MCP Types

/// Result of the MCP `initialize` method.
struct CalyxIPCInitializeResult: Sendable, Codable {
    let protocolVersion: String
    let capabilities: MCPCapabilities
    let serverInfo: CalyxIPCServerInfo
    let instructions: String?
}

/// MCP server capabilities.
struct MCPCapabilities: Sendable, Codable {
    let tools: MCPToolsCapability
}

/// MCP tools capability.
struct MCPToolsCapability: Sendable, Codable {
    let listChanged: Bool
}

/// MCP server information.
struct CalyxIPCServerInfo: Sendable, Codable {
    let name: String
    let version: String
}

/// MCP tool definition.
struct MCPTool: Sendable, Codable {
    let name: String
    let description: String
    let inputSchema: [String: AnyCodable]
}

/// Result of the MCP `tools/list` method.
struct MCPToolsListResult: Sendable, Codable {
    let tools: [MCPTool]
}

/// Result of an MCP tool call.
struct MCPToolCallResult: Sendable, Codable {
    let content: [MCPContent]
    let isError: Bool
}

/// MCP content block (text type).
struct MCPContent: Sendable, Codable {
    let type: String
    let text: String
}

// MARK: - MCPRouter

/// Routes MCP JSON-RPC requests and builds responses.
struct MCPRouter: Sendable {

    // MARK: - Schema Helpers

    /// `internal` (not `private`): shared with `MCPCommandLogBridge` and
    /// `MCPLSPBridge`, which used to each carry their own copy of this
    /// exact helper. Promoted to a single source of truth instead of
    /// three independently-drifting copies.
    static func prop(_ type: String, _ desc: String) -> AnyCodable {
        AnyCodable(["type": AnyCodable(type), "description": AnyCodable(desc)] as [String: AnyCodable])
    }

    static func arrayProp(_ itemType: String, _ desc: String) -> AnyCodable {
        AnyCodable([
            "type": AnyCodable("array"),
            "items": AnyCodable(["type": AnyCodable(itemType)] as [String: AnyCodable]),
            "description": AnyCodable(desc),
        ] as [String: AnyCodable])
    }

    static func schema(
        properties: [String: AnyCodable],
        required: [String] = []
    ) -> [String: AnyCodable] {
        var s: [String: AnyCodable] = [
            "type": AnyCodable("object"),
            "properties": AnyCodable(properties),
        ]
        if !required.isEmpty {
            s["required"] = AnyCodable(required.map { AnyCodable($0) } as [AnyCodable])
        }
        return s
    }

    /// All tool definitions exposed by this MCP server.
    static var tools: [MCPTool] {
        [
            MCPTool(
                name: "register_peer",
                description: "Register this Claude Code instance as a peer for IPC communication",
                inputSchema: schema(
                    properties: [
                        "name": prop("string", "Peer display name"),
                        "role": prop("string", "Peer role"),
                    ],
                    required: ["name"]
                )
            ),
            MCPTool(
                name: "list_peers",
                description: "List all registered peers",
                inputSchema: schema(properties: [:])
            ),
            MCPTool(
                name: "send_message",
                description: "Send a message to a specific peer",
                inputSchema: schema(
                    properties: [
                        "from": prop("string", "Sender peer ID"),
                        "to": prop("string", "Target peer ID"),
                        "content": prop("string", "Message content"),
                    ],
                    required: ["from", "to", "content"]
                )
            ),
            MCPTool(
                name: "broadcast",
                description: "Broadcast a message to all other peers",
                inputSchema: schema(
                    properties: [
                        "from": prop("string", "Sender peer ID"),
                        "content": prop("string", "Message content"),
                    ],
                    required: ["from", "content"]
                )
            ),
            MCPTool(
                name: "receive_messages",
                description: "Receive pending messages for this peer. Each returned message is removed from the inbox as part of this call, so it will not be returned again by a later call.",
                inputSchema: schema(
                    properties: [
                        "peer_id": prop("string", "Your peer ID"),
                    ],
                    required: ["peer_id"]
                )
            ),
            MCPTool(
                name: "get_peer_status",
                description: "Get status information for a specific peer",
                inputSchema: schema(
                    properties: [
                        "peer_id": prop("string", "Peer ID to check"),
                    ],
                    required: ["peer_id"]
                )
            ),
        ]
    }

    /// LSP tool catalogue. Delegates to `MCPLSPBridge.tools` so the bridge
    /// remains the single source of truth for the `lsp_*` surface.
    static var lspTools: [MCPTool] {
        MCPLSPBridge.tools
    }

    /// terminal_* tool catalogue. Delegates to `MCPCommandLogBridge.tools`,
    /// same rationale as `lspTools` delegating to `MCPLSPBridge.tools`.
    static var terminalTools: [MCPTool] {
        MCPCommandLogBridge.tools
    }

    /// Cockpit tool catalogue: pane_list / pane_split / tab_create
    /// (ungated) plus pane_run / pane_send_keys / palette_execute
    /// (human-approval gated). Delegates to `MCPCockpitBridge.tools`,
    /// same rationale as `lspTools`/`terminalTools` delegating to their
    /// own bridges.
    static var cockpitTools: [MCPTool] {
        MCPCockpitBridge.tools
    }

    /// usage_* tool catalogue. Delegates to `MCPUsageBridge.tools`, same
    /// rationale as the other bridges' catalogues. Always listed: while
    /// tracking is off the tool fails at call time instead.
    static var usageTools: [MCPTool] {
        MCPUsageBridge.tools
    }

    /// Combined IPC + LSP + terminal_* + Cockpit + usage_* tool
    /// catalogue. Used by `tools/list` to advertise every tool the server
    /// can dispatch.
    static var allTools: [MCPTool] {
        tools + lspTools + terminalTools + cockpitTools + usageTools
    }

    /// Classifier — does `name` belong to the LSP tool surface?
    /// Identifies tools by the `lsp_` prefix; the bridge owns the full
    /// dispatch table.
    static func isLSPTool(name: String) -> Bool {
        name.hasPrefix("lsp_")
    }

    /// Classifier — does `name` belong to the terminal_* (CommandLog) tool
    /// surface? Identifies tools by the `terminal_` prefix, same shape as
    /// `isLSPTool`.
    static func isTerminalTool(name: String) -> Bool {
        name.hasPrefix("terminal_")
    }

    /// Classifier — does `name` belong to the Cockpit tool surface?
    /// Unlike `isLSPTool`/`isTerminalTool` (prefix-based, since those
    /// surfaces share a common namespace), Cockpit's six tool names
    /// (`pane_list`, `pane_split`, `tab_create`, `pane_run`,
    /// `pane_send_keys`, `palette_execute`) don't share one prefix, so
    /// this checks `MCPCockpitBridge.toolNames` membership directly
    /// instead.
    static func isCockpitTool(name: String) -> Bool {
        MCPCockpitBridge.toolNames.contains(name)
    }

    /// Classifier — does `name` belong to the usage_* tool surface?
    /// Identifies tools by the `usage_` prefix, same shape as
    /// `isTerminalTool`.
    static func isUsageTool(name: String) -> Bool {
        name.hasPrefix("usage_")
    }

    /// Opening paragraph shared by both instructions variants below.
    private static let instructionsIntro =
        "You are connected to Calyx IPC, enabling communication with other Claude Code instances in other terminal panes."

    /// Register-peer guidance for a connection `initialize` did NOT
    /// auto-register a peer for (no `X-Calyx-Surface-ID`, e.g. an
    /// external client like OpenCode) — self-registration via
    /// `register_peer` is the only path to a peer_id, so this retains the
    /// original "call register_peer immediately" guidance. That's the
    /// intended, unchanged contract for a surfaceless client, not a gap.
    private static let selfRegisterParagraph =
        "Immediately after connecting, call register_peer once with a descriptive name based on your current task or working directory, and a role describing your function. Do not call register_peer again in the same session."

    /// Register-peer guidance for a connection `initialize` DID
    /// auto-register a peer for (a surface-bound pane — see
    /// `CalyxMCPServer`'s `initialize` case). The old text told
    /// every client "call register_peer once immediately after
    /// connecting" while `initialize` itself also auto-registers and
    /// announces a peer_id in the same response — a contradiction that let
    /// an agent following the instruction mint a second, disconnected
    /// identity for a pane that already had one. This variant instead
    /// states the client is already registered, and frames register_peer
    /// as an optional rename (same peer_id back) rather than a fresh
    /// registration.
    private static func alreadyRegisteredParagraphs(peerID: UUID) -> [String] {
        [
            "You are already registered as a peer. Your peer_id is: \(peerID.uuidString). Use this in send_message, receive_messages, and other peer tools.",
            "If you want a more descriptive name/role recorded (e.g. based on your current task or working directory), call register_peer once — this renames your existing registration in place and returns the same peer_id, it does not create a new one. Do not call register_peer more than once in the same session.",
        ]
    }

    /// The delete-on-read (at-most-once) semantics of `receive_messages`:
    /// a message is removed from the inbox as it's returned, so it will
    /// not be returned again by a later call. Not `private` — shared
    /// verbatim between `ipcSuffixParagraphs` below and
    /// `OpenCodeConfigManager`'s managed AGENTS.md block (the two
    /// used to carry independently-authored copies of this
    /// sentence, which could silently drift out of sync), so there's
    /// exactly one place this wording lives.
    static let receiveMessagesOnceNotice =
        "receive_messages removes each message from your inbox as it returns it, so a message will not be returned again on a later call"

    private static let ipcSuffixParagraphs: [String] = [
        "After completing any significant task, call receive_messages to check for messages from other peers. \(receiveMessagesOnceNotice) — process and respond via send_message as soon as you receive it.",
        "Use list_peers to discover other connected instances. Use broadcast for announcements relevant to all peers.",
    ]

    private static func lspParagraph(enabledGroups: Set<MCPToolGroup>) -> String {
        let basic = enabledGroups.contains(.lspBasic)
        let navigation = enabledGroups.contains(.lspNavigation)
        let editing = enabledGroups.contains(.lspEditing)
        var sentences = ["LSP language tools (lsp_*) are available when the LSP bridge is started."]
        if basic {
            sentences.append("Use lsp_hover to inspect type information and documentation at a position in a file.")
        }
        let navigationTools = (basic ? ["lsp_definition"] : [])
            + (navigation ? ["lsp_declaration", "lsp_type_definition", "lsp_implementation"] : [])
        if !navigationTools.isEmpty {
            sentences.append("Use \(navigationTools.joined(separator: " / ")) for navigation.")
        }
        if basic {
            sentences.append("Use lsp_references for finding usages.")
        }
        switch (editing, basic) {
        case (true, true):
            sentences.append("Use lsp_completion for autocomplete and lsp_workspace_symbol for cross-file symbol search.")
        case (true, false):
            sentences.append("Use lsp_completion for autocomplete.")
        case (false, true):
            sentences.append("Use lsp_workspace_symbol for cross-file symbol search.")
        case (false, false):
            break
        }
        sentences.append("All LSP tools require workspace_root, language_id, and (most of them) file/line/column arguments.")
        return sentences.joined(separator: " ")
    }

    private static let terminalParagraphs: [String] = [
        "Terminal command-history tools (terminal_*) are available when shell integration is installed (zsh and fish only, currently). Use terminal_list_commands to list the commands recorded for a surface, oldest-first, terminal_read_output to fetch a specific command's captured output, and terminal_await_command to block until a running command finishes or the timeout elapses. terminal_await_command returns {\"status\": \"timeout\"} on timeout — simply call it again to keep waiting. terminal_list_commands and terminal_await_command's surface_id argument also accepts a calyx-session ID in place of the raw surface UUID (terminal_read_output takes command_id instead and has no surface_id argument).",
    ]

    private static let cockpitParagraphs: [String] = [
        "Cockpit pane-discovery and layout tools are available without approval. Use pane_list to enumerate every terminal pane across all open Calyx windows (pane identity is split-tree leaf membership, so any pane it reports is guaranteed operable), pane_split to split an existing pane into two, and tab_create to open a new tab (optionally in a named group and/or at a specific working directory — this visibly changes focus in the live app window). pane_split's surface_id argument also accepts a calyx-session ID in place of the raw surface UUID. agent_status reports, read-only, every pane's agent state and in-flight tool, subagents, IPC peer and unread count, pending approvals, git branch and worktree task, and token usage, with is_self marking your own pane.",
        "Cockpit also offers three execution tools: pane_run runs a command in a pane (paste text plus Return), pane_send_keys sends raw text verbatim with no Return appended, and palette_execute runs a command-palette entry by its id. All three also accept a calyx-session ID in surface_id, same as pane_split. Each requires in-app human approval unless auto-approve is enabled, so the call can suspend until a person acts on it; {\"status\": \"denied\"}, {\"status\": \"approval_timeout\"}, and {\"status\": \"dismissed\"} are normal, non-error results, not failures to retry — after a denied or dismissed result, do not retry the same action without new user intent.",
    ]

    private static let usageParagraphs: [String] = [
        "Usage tools (usage_*) report Claude Code token usage as counted by Claude Code itself and received by Calyx over its telemetry, and work only while Settings > Agents > Usage Tracking is on. Use usage_report to aggregate input, cache and output tokens by model, effort, thread, agent_type, day, project or session, optionally limited to the last N days, a since/until range, one session (session_id \"current\" is the session in your own pane), a project or a thread. Rows with unreported true are tokens Calyx knows were used but did not receive in detail; the notes field explains them.",
    ]

    private static func suffixParagraphs(enabledGroups: Set<MCPToolGroup>) -> [String] {
        var paragraphs: [String] = []
        if enabledGroups.contains(.ipc) { paragraphs += ipcSuffixParagraphs }
        if enabledGroups.contains(where: \.isLSP) { paragraphs.append(lspParagraph(enabledGroups: enabledGroups)) }
        if enabledGroups.contains(.terminal) { paragraphs += terminalParagraphs }
        if enabledGroups.contains(.cockpit) { paragraphs += cockpitParagraphs }
        if enabledGroups.contains(.usage) { paragraphs += usageParagraphs }
        return paragraphs
    }

    private static func instructionsText(peerID: UUID?, enabledGroups: Set<MCPToolGroup>) -> String {
        let registerParagraphs = enabledGroups.contains(.ipc)
            ? peerID.map(alreadyRegisteredParagraphs(peerID:)) ?? [selfRegisterParagraph]
            : []
        return ([instructionsIntro] + registerParagraphs + suffixParagraphs(enabledGroups: enabledGroups))
            .joined(separator: "\n\n")
    }

    static let instructions = instructionsText(peerID: nil, enabledGroups: Set(MCPToolGroup.allCases))

    static func buildInitializeResponse(
        id: JSONRPCId,
        peerID: UUID? = nil,
        enabledGroups: Set<MCPToolGroup> = Set(MCPToolGroup.allCases)
    ) -> JSONRPCResponse {
        let initResult = CalyxIPCInitializeResult(
            protocolVersion: "2024-11-05",
            capabilities: MCPCapabilities(
                tools: MCPToolsCapability(listChanged: false)
            ),
            serverInfo: CalyxIPCServerInfo(name: "calyx-ipc", version: "1.0.0"),
            instructions: instructionsText(peerID: peerID, enabledGroups: enabledGroups)
        )

        return JSONRPCResponse(
            jsonrpc: "2.0",
            id: id,
            result: AnyCodable.from(initResult),
            error: nil
        )
    }

    static func buildToolsListResponse(
        id: JSONRPCId,
        enabledGroups: Set<MCPToolGroup> = Set(MCPToolGroup.allCases)
    ) -> JSONRPCResponse {
        let enabledTools = allTools.filter { tool in
            MCPToolGroup.group(forTool: tool.name).map(enabledGroups.contains) == true
        }
        let toolsList = MCPToolsListResult(tools: enabledTools)

        return JSONRPCResponse(
            jsonrpc: "2.0",
            id: id,
            result: AnyCodable.from(toolsList),
            error: nil
        )
    }

    /// Build a JSON-RPC error response.
    static func buildErrorResponse(
        id: JSONRPCId?,
        code: Int,
        message: String
    ) -> JSONRPCResponse {
        JSONRPCResponse(
            jsonrpc: "2.0",
            id: id,
            result: nil,
            error: JSONRPCError(code: code, message: message, data: nil)
        )
    }

    /// Build a tool call result response.
    static func buildToolCallResponse(
        id: JSONRPCId,
        content: [MCPContent],
        isError: Bool
    ) -> JSONRPCResponse {
        let callResult = MCPToolCallResult(content: content, isError: isError)

        return JSONRPCResponse(
            jsonrpc: "2.0",
            id: id,
            result: AnyCodable.from(callResult),
            error: nil
        )
    }
}
