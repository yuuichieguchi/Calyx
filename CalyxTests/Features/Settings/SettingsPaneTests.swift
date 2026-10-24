import XCTest
import AppKit
@testable import Calyx

final class SettingsPaneTests: XCTestCase {
    func test_settingsPane_orderIsAppearanceThenSessionsThenAgentsThenMCPServersThenLSP() {
        XCTAssertEqual(SettingsPane.allCases, [.appearance, .sessions, .agents, .mcpServers, .lsp],
                       "Pane order must match the user's requested restructure order -- Agents sits right " +
                       "after Sessions, since its rows moved out of that pane, and MCP Servers right after Agents")
    }

    func test_settingsPane_titles() {
        XCTAssertEqual(SettingsPane.appearance.title, "Appearance")
        XCTAssertEqual(SettingsPane.sessions.title, "Sessions")
        XCTAssertEqual(SettingsPane.agents.title, "Agents")
        XCTAssertEqual(SettingsPane.mcpServers.title, "MCP Apps")
        XCTAssertEqual(SettingsPane.lsp.title, "LSP")
    }

    private static let expectedRows: [(rawValue: String, pane: SettingsPane)] = [
        ("themeColorPreset", .appearance),
        ("themeColorWell", .appearance),
        ("themeColorHex", .appearance),
        ("glassOpacity", .appearance),
        ("glassOpacityCells", .appearance),
        ("smoothScrolling", .appearance),
        ("paneCards", .appearance),
        ("gitDiffPreviewTab", .appearance),
        ("gitDiffLayout", .appearance),
        ("gitDiffHideUnchangedRegions", .appearance),
        ("gitDiffIgnoreTrimWhitespace", .appearance),
        ("gitDiffOverviewRuler", .appearance),
        ("gitDiffWordWrap", .appearance),
        ("lspAutoInstall", .lsp),
        ("lspRequireConfirmation", .lsp),
        ("persistentSessions", .sessions),
        ("historyPersistence", .sessions),
        ("agentIPC", .agents),
        ("ipcWake", .agents),
        ("agentResume", .agents),
        ("agentResumeAutoExecute", .agents),
        ("cockpitAutoApprove", .agents),
        ("commandTracking", .agents),
        ("agentHookApproval", .agents),
        ("usageTracking", .agents),
        ("mcpServers", .mcpServers),
        ("openSessionBrowserButton", .sessions),
        ("openConfigFileFooter", .appearance),
    ]

    func test_everyPreShuffleSettingRow_stillExistsAndMapsToItsExpectedPane() {
        for (rawValue, expectedPane) in Self.expectedRows {
            guard let row = SettingsRow(rawValue: rawValue) else {
                XCTFail("SettingsRow is missing a case for '\(rawValue)' -- " +
                        "a setting from the pre-tab layout was dropped")
                continue
            }
            XCTAssertEqual(row.pane, expectedPane,
                           "\(rawValue) must belong to \(expectedPane), not \(row.pane)")
        }
    }

    func test_settingsRow_hasExactlyTheExpectedCaseCount() {
        XCTAssertEqual(SettingsRow.allCases.count, Self.expectedRows.count,
                       "SettingsRow gained or lost a case without updating this pin's " +
                       "expectedRows -- update it deliberately, not by coincidence")
    }

    func test_settingsPane_iconSymbolNames() {
        XCTAssertEqual(SettingsPane.appearance.icon, "paintbrush")
        XCTAssertEqual(SettingsPane.sessions.icon, "terminal")
        XCTAssertEqual(SettingsPane.agents.icon, "sparkles")
        XCTAssertEqual(SettingsPane.mcpServers.icon, "server.rack")
        XCTAssertEqual(SettingsPane.lsp.icon, "gearshape.2")
    }

    func test_settingsPane_icon_resolvesToARealSFSymbolOnThisDeploymentTarget() {
        for pane in SettingsPane.allCases {
            let image = NSImage(systemSymbolName: pane.icon, accessibilityDescription: nil)
            XCTAssertNotNil(
                image,
                "SF Symbol \"\(pane.icon)\" for \(pane) must resolve to a real NSImage on this " +
                "deployment target, or the toolbar tab item ends up with no icon again"
            )
        }
    }
}
