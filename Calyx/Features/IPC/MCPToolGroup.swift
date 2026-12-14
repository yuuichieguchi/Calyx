import Foundation

enum MCPToolGroup: String, CaseIterable, Sendable {
    case ipc
    case terminal
    case cockpit
    case usage
    case lspBasic
    case lspSetup
    case lspNavigation
    case lspInfo
    case lspEditing
    case lspPresentation
    case lspWorkspace
    case lspNotebook
    case lspComposite

    var defaultEnabled: Bool {
        switch self {
        case .ipc, .terminal, .cockpit, .usage, .lspBasic, .lspSetup:
            return true
        case .lspNavigation, .lspInfo, .lspEditing, .lspPresentation, .lspWorkspace, .lspNotebook, .lspComposite:
            return false
        }
    }

    var isLSP: Bool {
        switch self {
        case .lspBasic, .lspSetup, .lspNavigation, .lspInfo, .lspEditing, .lspPresentation, .lspWorkspace,
             .lspNotebook, .lspComposite:
            return true
        case .ipc, .terminal, .cockpit, .usage:
            return false
        }
    }

    var displayName: String {
        switch self {
        case .ipc: return "IPC messaging"
        case .terminal: return "Terminal command history"
        case .cockpit: return "Cockpit panes and commands"
        case .usage: return "Usage report"
        case .lspBasic: return "LSP basics"
        case .lspSetup: return "LSP setup and sessions"
        case .lspNavigation: return "LSP navigation and hierarchies"
        case .lspInfo: return "LSP signatures, hints and lenses"
        case .lspEditing: return "LSP completion, actions and formatting"
        case .lspPresentation: return "LSP folding, tokens, links and colors"
        case .lspWorkspace: return "LSP workspace and file operations"
        case .lspNotebook: return "LSP notebooks"
        case .lspComposite: return "LSP composite tools"
        }
    }

    var toolNames: [String] {
        switch self {
        case .ipc:
            return ["register_peer", "list_peers", "send_message", "broadcast", "receive_messages", "get_peer_status"]
        case .terminal:
            return ["terminal_list_commands", "terminal_read_output", "terminal_await_command"]
        case .cockpit:
            return ["pane_list", "pane_split", "tab_create", "tab_move", "agent_status", "pane_run", "pane_send_keys",
                    "palette_execute"]
        case .usage:
            return ["usage_report"]
        case .lspBasic:
            return ["lsp_hover", "lsp_definition", "lsp_references", "lsp_diagnostics", "lsp_document_symbol",
                    "lsp_workspace_symbol", "lsp_prepare_rename", "lsp_rename"]
        case .lspSetup:
            return ["lsp_check_installation", "lsp_install", "lsp_install_status", "lsp_session_status",
                    "lsp_session_warmup", "lsp_session_shutdown", "lsp_capabilities"]
        case .lspNavigation:
            return ["lsp_declaration", "lsp_type_definition", "lsp_implementation", "lsp_document_highlight",
                    "lsp_call_hierarchy_prepare", "lsp_call_hierarchy_incoming", "lsp_call_hierarchy_outgoing",
                    "lsp_type_hierarchy_prepare", "lsp_type_hierarchy_supertypes", "lsp_type_hierarchy_subtypes",
                    "lsp_moniker"]
        case .lspInfo:
            return ["lsp_signature_help", "lsp_inlay_hint", "lsp_inlay_hint_resolve", "lsp_inline_value",
                    "lsp_code_lens", "lsp_code_lens_resolve"]
        case .lspEditing:
            return ["lsp_completion", "lsp_completion_resolve", "lsp_code_action", "lsp_code_action_resolve",
                    "lsp_formatting", "lsp_range_formatting", "lsp_on_type_formatting", "lsp_linked_editing_range"]
        case .lspPresentation:
            return ["lsp_folding_range", "lsp_selection_range", "lsp_semantic_tokens_full",
                    "lsp_semantic_tokens_range", "lsp_semantic_tokens_delta", "lsp_document_link",
                    "lsp_document_link_resolve", "lsp_document_color", "lsp_color_presentation"]
        case .lspWorkspace:
            return ["lsp_workspace_symbol_resolve", "lsp_workspace_diagnostic_pull", "lsp_workspace_execute_command",
                    "lsp_workspace_apply_edit", "lsp_workspace_configuration_get", "lsp_workspace_configuration_set",
                    "lsp_will_create_files", "lsp_did_create_files", "lsp_will_rename_files", "lsp_did_rename_files",
                    "lsp_will_delete_files", "lsp_did_delete_files"]
        case .lspNotebook:
            return ["lsp_notebook_did_open", "lsp_notebook_did_change", "lsp_notebook_did_close"]
        case .lspComposite:
            return ["lsp_batch", "lsp_hover_bundle", "lsp_symbol_walk", "lsp_global_workspace_symbol",
                    "lsp_cross_workspace_definition", "lsp_diagnostics_diff"]
        }
    }

    private static let groupByTool: [String: MCPToolGroup] = Dictionary(
        uniqueKeysWithValues: allCases.flatMap { group in group.toolNames.map { ($0, group) } }
    )

    static func group(forTool name: String) -> MCPToolGroup? {
        groupByTool[name]
    }

    static func disabledToolMessage(tool: String, group: MCPToolGroup) -> String {
        "Tool \(tool) belongs to the \(group.rawValue) tool group, which is turned off in Calyx Settings -> Agents -> MCP Tool Groups."
    }
}

struct MCPToolGroupSettings: Sendable {

    private static let settingsStore = SettingsStore()

    static func _testUseSuite(named name: String) {
        settingsStore.testUseSuite(named: name)
    }

    static func _testTeardownSuite(named name: String) {
        settingsStore.testTeardownSuite(named: name)
    }

    private static var store: UserDefaults {
        settingsStore.store
    }

    static func key(for group: MCPToolGroup) -> String {
        "calyx.mcp.toolGroup.\(group.rawValue).enabled"
    }

    static func isEnabled(_ group: MCPToolGroup) -> Bool {
        guard store.object(forKey: key(for: group)) != nil else { return group.defaultEnabled }
        return store.bool(forKey: key(for: group))
    }

    static func setEnabled(_ enabled: Bool, for group: MCPToolGroup) {
        store.set(enabled, forKey: key(for: group))
    }

    static var enabledGroups: [MCPToolGroup] {
        MCPToolGroup.allCases.filter(isEnabled)
    }
}
