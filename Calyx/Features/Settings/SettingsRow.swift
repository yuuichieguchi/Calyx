//
//  SettingsRow.swift
//  Calyx
//
//  Enumerates every interactive element in the Settings window and pins
//  which SettingsPane it belongs to. SettingsWindowController builds each
//  pane's content by filtering SettingsRow.allCases on `pane`, so moving a
//  row between panes (or dropping one) is a change to this file alone,
//  not to a second, independently-maintained layout.
//

import Foundation

enum SettingsRow: String, CaseIterable {
    case themeColorPreset
    case themeColorWell
    case themeColorHex
    case glassOpacity
    case glassOpacityCells
    case smoothScrolling
    case paneCards
    /// Changes-sidebar diffs open in a reusable preview tab (issue #51).
    case gitDiffPreviewTab
    /// Diff layout preference: Automatic / Inline / Side by Side.
    case gitDiffLayout
    case gitDiffHideUnchangedRegions
    case gitDiffIgnoreTrimWhitespace
    /// Overview ruler at the diff view's trailing edge (VS Code `renderOverviewRuler`).
    case gitDiffOverviewRuler
    /// Word wrap in the diff view (VS Code `diffEditor.wordWrap`).
    case gitDiffWordWrap
    case lspAutoInstall
    case lspRequireConfirmation
    case persistentSessions
    case historyPersistence
    case agentIPC
    case ipcWake
    case agentResume
    case agentResumeAutoExecute
    case cockpitAutoApprove
    case commandTracking
    case agentHookApproval
    case usageTracking
    case mcpServers
    case openSessionBrowserButton
    case openConfigFileFooter

    var pane: SettingsPane {
        switch self {
        case .themeColorPreset, .themeColorWell, .themeColorHex,
             .glassOpacity, .glassOpacityCells, .smoothScrolling, .paneCards, .gitDiffPreviewTab,
             .gitDiffLayout, .gitDiffHideUnchangedRegions, .gitDiffIgnoreTrimWhitespace, .gitDiffOverviewRuler,
             .gitDiffWordWrap,
             .openConfigFileFooter:
            return .appearance
        case .lspAutoInstall, .lspRequireConfirmation:
            return .lsp
        case .persistentSessions, .historyPersistence, .openSessionBrowserButton:
            return .sessions
        case .agentIPC, .ipcWake, .agentResume, .agentResumeAutoExecute, .cockpitAutoApprove, .commandTracking,
             .agentHookApproval, .usageTracking:
            return .agents
        case .mcpServers:
            return .mcpServers
        }
    }
}
