// MissionMapSnapshotBuilder.swift
// Calyx
//
// Turns one window's live state into the MissionMapSnapshot its map
// draws. Pure: every input arrives through MissionMapInput, so the
// view can call this from `body` (where reading the registries keeps
// @Observable tracking alive) and tests can pin every rule directly.

import Foundation

enum MissionMapSnapshotBuilder {

    /// How many trailing cwd components a card's cwd label keeps.
    static let cwdLabelComponents = 2

    static func build(input: MissionMapInput) -> MissionMapSnapshot {
        let groups = makeGroups(from: input.panes)
        let cards = input.panes.map { makeCard(for: $0, input: input) }
        let cardIDs = Set(cards.map(\.id))
        let edges = ipcEdges(input: input, cardIDs: cardIDs) + conflictEdges(input: input, cardIDs: cardIDs)
        return MissionMapSnapshot(cards: cards, edges: edges, groups: groups)
    }

    // MARK: - Groups

    /// One group per distinct effective group name (`"Parent / Child"` for
    /// nested groups, plain `groupName` for top-level), in first-appearance
    /// order. `CockpitPaneInfo` carries names but not group IDs, so the ID
    /// is derived from the effective name (`MissionMapStableID`).
    private static func effectiveGroupName(for pane: CockpitPaneInfo) -> String {
        pane.parentGroupName.map { "\($0) / \(pane.groupName)" } ?? pane.groupName
    }

    private static func makeGroups(from panes: [CockpitPaneInfo]) -> [MissionMapGroup] {
        var seen: Set<String> = []
        var groups: [MissionMapGroup] = []
        for pane in panes {
            let name = effectiveGroupName(for: pane)
            if seen.insert(name).inserted {
                groups.append(MissionMapGroup(id: groupID(forName: name), name: name))
            }
        }
        return groups
    }

    private static func groupID(forName name: String) -> UUID {
        MissionMapStableID.make("group:\(name)")
    }

    // MARK: - Cards

    /// The one cwd a card stands for: the agent entry's own cwd when it
    /// has a non-empty one (as in the sidebar,
    /// `AgentRowDisplay.cwdLabel(entryCwd:...)`), otherwise the pane's.
    /// Both the cwd label and the git badge lookup use it, and
    /// `CalyxWindowController.showMissionMap()` feeds
    /// `MissionMapGitPoller` the same cwds, so a badge is always polled
    /// for the directory the card names.
    static func resolvedCwd(entryCwd: String?, paneCwd: String?) -> String? {
        entryCwd.flatMap { $0.isEmpty ? nil : $0 } ?? paneCwd
    }

    private static func makeCard(for pane: CockpitPaneInfo, input: MissionMapInput) -> MissionMapCard {
        let entry = input.entries[pane.surfaceID]
        let kind = entry?.kind ?? pane.agentKind
        let cwd = resolvedCwd(entryCwd: entry?.cwd, paneCwd: pane.cwd)
        let effectiveName = effectiveGroupName(for: pane)
        return MissionMapCard(
            id: pane.surfaceID,
            groupID: groupID(forName: effectiveName),
            groupName: effectiveName,
            tabID: pane.tabID,
            kindLabel: kind.map(AgentEntry.displayName(forKind:)),
            paneTitle: AgentRowDisplay.primaryLabel(title: pane.title),
            cwdLabel: MissionMapCwdAbbreviator.abbreviate(
                cwd, home: input.homeDirectory, maxComponents: cwdLabelComponents
            ),
            state: entry?.state,
            toolLine: AgentRowDisplay.toolLine(toolName: entry?.currentToolName, toolSummary: entry?.currentToolSummary),
            children: (input.children[pane.surfaceID] ?? []).map {
                MissionMapChildCard(
                    id: $0.agentID, agentType: $0.agentType, state: $0.state,
                    toolLine: AgentRowDisplay.toolLine(toolName: $0.lastToolName, toolSummary: $0.lastToolSummary)
                )
            },
            unreadCount: entry?.unreadCount ?? 0,
            approval: approval(for: pane.surfaceID, in: input.pendingApprovals),
            git: cwd.flatMap { input.git[$0] },
            // A pane with no agent row is still a real pane: its own
            // surface is the target, exactly as for a `.hooks` row.
            focusTarget: entry.map {
                AgentRowFocusTarget.resolve(source: $0.source, surfaceID: $0.surfaceID, focusSurfaceID: $0.focusSurfaceID)
            } ?? pane.surfaceID,
            // Only an agent's own session id is looked up: a pane with no
            // agent row has no session, whatever its Calyx session id is.
            // No kind check, since only Claude Code sessions get a row.
            usage: entry?.sessionID.flatMap { input.usage[$0] },
            worktreeTask: cwd.flatMap { input.worktreeTasks[$0] }
        )
    }

    /// The oldest pending request targeting `surfaceID` -- the one the
    /// agent has been waiting on longest. Internal rather than private:
    /// `MCPCockpitBridge`'s `agent_status` applies the same allowable
    /// rule to each pending request.
    static func approval(for surfaceID: UUID, in pending: [ApprovalRequest]) -> MissionMapApproval? {
        let oldest = pending
            .filter { $0.targetSurfaceID == surfaceID }
            .min { $0.createdAt < $1.createdAt }
        guard let oldest else { return nil }
        switch oldest.source {
        case .mcpTool, .agentHook:
            return .allowable(oldest.id)
        case .agentQuestion, .mcpApp:
            // A question needs one of its options chosen, and an MCP App
            // consent names a link or message the human must read before
            // agreeing: neither is a blind yes, so both open the panel.
            return .openOnly(oldest.id)
        }
    }

    // MARK: - IPC Edges

    /// One line per direction between two panes, carrying every message
    /// still within `ipcEdgeLifetime` sent that way, newest first. A
    /// message is dropped when either end is Calyx's own app peer, is
    /// bound to no pane, is bound to a pane outside this window, or both
    /// ends are the same pane; a broadcast (whose own `to` is just its
    /// first recipient) instead counts toward the line to every other
    /// bound pane in this window. The line's id derives from its
    /// (from, to) pair, so it keeps its route and selection as new
    /// messages arrive. Lines are ordered by `from`, then `to`.
    private static func ipcEdges(input: MissionMapInput, cardIDs: Set<UUID>) -> [MissionMapEdge] {
        var groups: [IPCPair: [IPCMessageEvent]] = [:]
        var seen: Set<IPCPairMessage> = []
        func add(_ event: IPCMessageEvent, from: UUID, to: UUID) {
            let pair = IPCPair(from: from, to: to)
            // Several peers can be bound to one pane, so a broadcast can
            // reach the same pair more than once.
            guard seen.insert(IPCPairMessage(pair: pair, messageID: event.id)).inserted else { return }
            groups[pair, default: []].append(event)
        }

        for event in input.ipcEvents where input.now.timeIntervalSince(event.sentAt) <= input.ipcEdgeLifetime {
            guard event.from != input.appPeerID,
                  let fromSurface = input.peerToSurface[event.from], cardIDs.contains(fromSurface)
            else { continue }

            if event.isBroadcast {
                let recipients = input.peerToSurface.filter { peer, surface in
                    peer != event.from && peer != input.appPeerID
                        && surface != fromSurface && cardIDs.contains(surface)
                }
                for surface in recipients.values {
                    add(event, from: fromSurface, to: surface)
                }
            } else {
                guard event.to != input.appPeerID,
                      let toSurface = input.peerToSurface[event.to], cardIDs.contains(toSurface),
                      toSurface != fromSurface
                else { continue }
                add(event, from: fromSurface, to: toSurface)
            }
        }

        return groups
            .sorted { lhs, rhs in
                let lhsFrom = lhs.key.from.uuidString
                let rhsFrom = rhs.key.from.uuidString
                return lhsFrom != rhsFrom ? lhsFrom < rhsFrom : lhs.key.to.uuidString < rhs.key.to.uuidString
            }
            .map { pair, messages in
                MissionMapEdge(
                    id: MissionMapStableID.make("ipc:\(pair.from.uuidString):\(pair.to.uuidString)"),
                    from: pair.from, to: pair.to,
                    kind: .ipc(messages: messages.sorted(by: isNewer))
                )
            }
    }

    /// Newest first; a tie falls back to the message id so the order
    /// never depends on the feed's.
    private static func isNewer(_ lhs: IPCMessageEvent, _ rhs: IPCMessageEvent) -> Bool {
        lhs.sentAt != rhs.sentAt ? lhs.sentAt > rhs.sentAt : lhs.id.uuidString < rhs.id.uuidString
    }

    /// One direction between two panes, by surface ID.
    private struct IPCPair: Hashable {
        let from: UUID
        let to: UUID
    }

    private struct IPCPairMessage: Hashable {
        let pair: IPCPair
        let messageID: UUID
    }

    // MARK: - Conflict Edges

    private static func conflictEdges(input: MissionMapInput, cardIDs: Set<UUID>) -> [MissionMapEdge] {
        MissionMapConflictDetector
            .conflicts(in: input.editedFiles, now: input.now, window: input.conflictWindow)
            .filter { cardIDs.contains($0.surfaceA) && cardIDs.contains($0.surfaceB) }
            .map { conflict in
                MissionMapEdge(
                    id: MissionMapStableID.make(
                        "conflict:\(conflict.surfaceA.uuidString):\(conflict.surfaceB.uuidString):\(conflict.file)"
                    ),
                    from: conflict.surfaceA, to: conflict.surfaceB,
                    kind: .conflict(file: (conflict.file as NSString).lastPathComponent, fullPath: conflict.file)
                )
            }
    }
}
