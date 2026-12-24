// CockpitAppAccess.swift
// Calyx
//
// The Cockpit MCP tool boundary's view onto the
// live app -- pane enumeration, pane commands, splitting, tab creation,
// and command-palette execution. `SplitDirection` is deliberately NOT
// redeclared here: Calyx/Models/SplitTree.swift already defines a
// Swift (not C) `SplitDirection` enum (.horizontal/.vertical) used by
// SplitTree.insert(at:direction:) and CalyxWindowController.performSplit
// -- exactly the "cockpit-facing direction type" this boundary needs,
// so it's reused directly rather than introducing a second, colliding
// `right`/`down` type that would just need translating back and forth.
//
// LiveCockpitAppAccess implements it against the live app
// (NSApp.delegate -> AppDelegate.appSession walk, mirroring pane_list's
// own). It has no unit tests of its own: see
// CalyxTests/Cockpit/CockpitAppAccessSeamTests.swift, which instead
// drives the CalyxWindowController seams (performSplit,
// normalizedCwdOverride, cockpitSendCommand) it calls, since
// LiveCockpitAppAccess itself has no app to drive in this
// unit-test host.

import AppKit
import Foundation
import GhosttyKit

struct CockpitPaneInfo: Sendable {
    let surfaceID: UUID
    let windowID: UUID
    let groupName: String
    let parentGroupName: String?
    let tabID: UUID
    let tabTitle: String
    let title: String?
    /// The pane's own working directory, from its own OSC 7 report
    /// (`SurfacePropertyStore`). Falls back to the owning tab's `pwd`
    /// ONLY when the tab has exactly one pane (the only case that `pwd`
    /// is unambiguously this pane's own); with multiple panes and no
    /// OSC 7 report of its own yet, `nil` -- on this agent-facing read
    /// path, silently omitting is safer than silently misattributing a
    /// sibling pane's cwd.
    let cwd: String?
    let isFocused: Bool
    let agentKind: String?
    let calyxSessionID: String?

    init(
        surfaceID: UUID,
        windowID: UUID,
        groupName: String,
        parentGroupName: String? = nil,
        tabID: UUID,
        tabTitle: String,
        title: String?,
        cwd: String?,
        isFocused: Bool,
        agentKind: String?,
        calyxSessionID: String?
    ) {
        self.surfaceID = surfaceID
        self.windowID = windowID
        self.groupName = groupName
        self.parentGroupName = parentGroupName
        self.tabID = tabID
        self.tabTitle = tabTitle
        self.title = title
        self.cwd = cwd
        self.isFocused = isFocused
        self.agentKind = agentKind
        self.calyxSessionID = calyxSessionID
    }
}

struct CockpitNewTab: Sendable, Equatable {
    let tabID: UUID
    let surfaceID: UUID
    let groupName: String
    let parentGroupName: String?

    init(tabID: UUID, surfaceID: UUID, groupName: String, parentGroupName: String? = nil) {
        self.tabID = tabID
        self.surfaceID = surfaceID
        self.groupName = groupName
        self.parentGroupName = parentGroupName
    }
}

enum CockpitTabTarget: Sendable, Equatable {
    case tabID(UUID)
    case surfaceID(UUID)
}

struct CockpitMovedTab: Sendable, Equatable {
    let tabID: UUID
    let fromGroupName: String
    let fromParentGroupName: String?
    let groupName: String
    let parentGroupName: String?
    let moved: Bool
    let createdGroup: Bool

    init(
        tabID: UUID,
        fromGroupName: String,
        fromParentGroupName: String? = nil,
        groupName: String,
        parentGroupName: String? = nil,
        moved: Bool,
        createdGroup: Bool
    ) {
        self.tabID = tabID
        self.fromGroupName = fromGroupName
        self.fromParentGroupName = fromParentGroupName
        self.groupName = groupName
        self.parentGroupName = parentGroupName
        self.moved = moved
        self.createdGroup = createdGroup
    }
}

struct CockpitPaletteCommand: Sendable {
    let id: String
    let title: String
    let category: String
    let isAvailable: Bool
}

enum CockpitAccessError: Error, Equatable {
    case appUnavailable
    case paneNotFound(UUID)
    case tabNotFound(UUID)
    case groupNotFound(name: String, available: [String])
    case nestingDepthExceeded(String)
    case commandFailed
    case tabCreationFailed
    case paletteCommandNotFound(String)
    case paletteCommandUnavailable(String)
}

/// Pane identity = split-tree leaf membership: `paneExists` and every
/// pane operation below resolve a `surfaceID` the SAME way
/// (`CalyxWindowController.ownsSplitLeaf`/`findTab(bySplitLeaf:)`), the
/// same source of truth `listPanes()` itself enumerates from -- a pane
/// `listPanes()` reports is guaranteed operable by construction, not by
/// two independently-maintained membership checks staying in sync.
@MainActor
protocol CockpitAppAccessing: AnyObject {
    func listPanes() -> [CockpitPaneInfo]
    func paneExists(_ id: UUID) -> Bool
    func sendCommand(surfaceID: UUID, command: String, doubleReturn: Bool) throws
    func sendKeys(surfaceID: UUID, text: String) throws
    func splitPane(surfaceID: UUID, direction: SplitDirection) throws -> UUID
    func createTab(groupName: String?, parentGroupName: String?, cwd: String?) throws -> CockpitNewTab
    func moveTab(target: CockpitTabTarget, groupName: String, parentGroupName: String?, createIfMissing: Bool) throws -> CockpitMovedTab
    func availablePaletteCommands() -> [CockpitPaletteCommand]
    func executePaletteCommand(id: String) throws -> CockpitPaletteCommand
}

/// Live, app-wide implementation. Resolves `NSApp.delegate as? AppDelegate`
/// fresh on every call (never cached as a stored property) since the
/// delegate/its window list can change between two MCP tool calls.
///
/// Not unit-tested -- driving it needs a live `AppDelegate`
/// with real windows, which this project's unit-test host cannot safely
/// construct (see CockpitAppAccessSeamTests.swift's header for why the
/// `CalyxWindowController` seams this delegates to are tested directly
/// instead). Covered end-to-end instead.
@MainActor
final class LiveCockpitAppAccess: CockpitAppAccessing {

    private var appDelegate: AppDelegate? {
        NSApp.delegate as? AppDelegate
    }

    /// `AppDelegate.currentWindowController` -- the key window while one
    /// exists, else the front-most window that is visible and on the
    /// active Space, else the last one that was key, else the first open
    /// window -- so a `palette_execute` approved with no window
    /// currently key still executes somewhere sensible instead of
    /// failing with `.appUnavailable`.
    private func designatedWindowController(_ appDelegate: AppDelegate) -> CalyxWindowController? {
        appDelegate.currentWindowController
    }

    /// The single window controller whose `windowSession` owns
    /// `surfaceID` as a split-tree leaf -- the same membership test
    /// `paneExists`/`listPanes()` use (see `CockpitAppAccessing`'s own
    /// doc comment on why this is the one pane-identity source of
    /// truth). Each surface is a leaf in exactly one tab's `splitTree`
    /// for its whole lifetime, so at most one window ever matches.
    private func owningController(for surfaceID: UUID, in appDelegate: AppDelegate) -> CalyxWindowController? {
        appDelegate.allWindowControllers.first { $0.ownsSplitLeaf(surfaceID) }
    }

    private func owningController(for target: CockpitTabTarget, in appDelegate: AppDelegate) -> CalyxWindowController? {
        switch target {
        case .tabID(let tabID):
            return appDelegate.allWindowControllers.first { $0.ownsTab(tabID) }
        case .surfaceID(let surfaceID):
            return owningController(for: surfaceID, in: appDelegate)
        }
    }

    func listPanes() -> [CockpitPaneInfo] {
        guard let appDelegate else { return [] }

        var panes: [CockpitPaneInfo] = []
        for controller in appDelegate.allWindowControllers {
            let windowSession = controller.windowSession
            let isKeyWindow = controller.window?.isKeyWindow ?? false
            for group in windowSession.groups {
                let isActiveGroup = group.id == windowSession.activeGroupID
                for tab in group.tabs {
                    let isActiveTab = tab.id == group.activeTabID
                    let leafIDs = tab.splitTree.allLeafIDs()
                    for leafID in leafIDs {
                        let isFocused = isKeyWindow && isActiveGroup && isActiveTab
                            && leafID == tab.splitTree.focusedLeafID
                        let cwd: String?
                        if let recorded = SurfacePropertyStore.shared.cwd(for: leafID) {
                            cwd = recorded
                        } else if leafIDs.count == 1 {
                            cwd = tab.pwd
                        } else {
                            cwd = nil
                        }
                        panes.append(CockpitPaneInfo(
                            surfaceID: leafID,
                            windowID: windowSession.id,
                            groupName: group.name,
                            parentGroupName: windowSession.parentGroup(of: group)?.name,
                            tabID: tab.id,
                            tabTitle: tab.title,
                            title: SurfacePropertyStore.shared.title(for: leafID),
                            cwd: cwd,
                            isFocused: isFocused,
                            agentKind: AgentRegistry.shared.entries[leafID]?.kind,
                            calyxSessionID: SessionSurfaceMap.shared.sessionID(for: leafID)
                        ))
                    }
                }
            }
        }
        return panes
    }

    func paneExists(_ id: UUID) -> Bool {
        guard let appDelegate else { return false }
        return owningController(for: id, in: appDelegate) != nil
    }

    func sendCommand(surfaceID: UUID, command: String, doubleReturn: Bool) throws {
        guard let appDelegate else { throw CockpitAccessError.appUnavailable }
        guard let controller = owningController(for: surfaceID, in: appDelegate) else {
            throw CockpitAccessError.paneNotFound(surfaceID)
        }
        guard controller.cockpitSendCommand(surfaceID: surfaceID, command: command, doubleReturn: doubleReturn) else {
            throw CockpitAccessError.paneNotFound(surfaceID)
        }
    }

    func sendKeys(surfaceID: UUID, text: String) throws {
        guard let appDelegate else { throw CockpitAccessError.appUnavailable }
        guard let controller = owningController(for: surfaceID, in: appDelegate) else {
            throw CockpitAccessError.paneNotFound(surfaceID)
        }
        guard controller.cockpitSendKeys(surfaceID: surfaceID, text: text) else {
            throw CockpitAccessError.paneNotFound(surfaceID)
        }
    }

    func splitPane(surfaceID: UUID, direction: SplitDirection) throws -> UUID {
        guard let appDelegate else { throw CockpitAccessError.appUnavailable }
        guard let app = GhosttyAppController.shared.app else { throw CockpitAccessError.appUnavailable }
        guard let controller = owningController(for: surfaceID, in: appDelegate) else {
            throw CockpitAccessError.paneNotFound(surfaceID)
        }
        guard let newSurfaceID = controller.performSplit(surfaceID: surfaceID, direction: direction, app: app) else {
            throw CockpitAccessError.paneNotFound(surfaceID)
        }
        return newSurfaceID
    }

    func createTab(groupName: String?, parentGroupName: String?, cwd: String?) throws -> CockpitNewTab {
        guard let appDelegate else { throw CockpitAccessError.appUnavailable }
        guard let app = GhosttyAppController.shared.app else { throw CockpitAccessError.appUnavailable }
        guard let controller = designatedWindowController(appDelegate) else { throw CockpitAccessError.appUnavailable }

        return try controller.cockpitCreateTab(
            groupName: groupName,
            parentGroupName: parentGroupName,
            cwd: cwd,
            app: app
        )
    }

    func moveTab(target: CockpitTabTarget, groupName: String, parentGroupName: String?, createIfMissing: Bool) throws -> CockpitMovedTab {
        guard let appDelegate else { throw CockpitAccessError.appUnavailable }
        guard let controller = owningController(for: target, in: appDelegate) else {
            switch target {
            case .tabID(let id): throw CockpitAccessError.tabNotFound(id)
            case .surfaceID(let id): throw CockpitAccessError.paneNotFound(id)
            }
        }
        return try controller.cockpitMoveTab(
            target: target,
            toGroupNamed: groupName,
            parentGroupNamed: parentGroupName,
            createIfMissing: createIfMissing
        )
    }

    func availablePaletteCommands() -> [CockpitPaletteCommand] {
        guard let appDelegate, let controller = designatedWindowController(appDelegate) else { return [] }
        return controller.commandRegistry.allCommands.map {
            CockpitPaletteCommand(id: $0.id, title: $0.title, category: $0.category, isAvailable: $0.isAvailable())
        }
    }

    /// Unlike `CommandPaletteView.executeSelected()` (which relies on
    /// `search(query:)` having already filtered unavailable commands out
    /// before the user could select one), an MCP caller can name any
    /// command id directly with no such filter upstream -- gates on
    /// `isAvailable()` via `cockpitExecutePaletteCommand`, throwing
    /// `.paletteCommandUnavailable` rather than ever running a handler
    /// with unmet preconditions (crash risk). The gated MCP tools re-check
    /// after the human-approval gate; this base layer must never execute an
    /// unavailable handler regardless.
    func executePaletteCommand(id: String) throws -> CockpitPaletteCommand {
        guard let appDelegate else { throw CockpitAccessError.appUnavailable }
        guard let controller = designatedWindowController(appDelegate) else { throw CockpitAccessError.appUnavailable }
        guard let (command, executed) = controller.cockpitExecutePaletteCommand(id: id) else {
            throw CockpitAccessError.paletteCommandNotFound(id)
        }
        guard executed else {
            throw CockpitAccessError.paletteCommandUnavailable(id)
        }

        return CockpitPaletteCommand(id: command.id, title: command.title, category: command.category, isAvailable: command.isAvailable())
    }
}
