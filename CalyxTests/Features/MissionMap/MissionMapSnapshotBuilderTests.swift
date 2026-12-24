//
//  MissionMapSnapshotBuilderTests.swift
//  CalyxTests
//
//  Pins MissionMapSnapshotBuilder.build(input:) -- the pure function that
//  turns one window's live state (panes, agent entries, subagent
//  children, pending approvals, IPC events, peer bindings, edited-file
//  records, git badges) into a MissionMapSnapshot (cards + edges +
//  groups).
//
//  Also pins MissionMapCwdAbbreviator.abbreviate(_:home:maxComponents:)
//  (kept in this file per the plan's own instruction), the pure cwd
//  label formatter cards use for their `cwdLabel`.
//
//  Coverage (snapshot builder):
//  - One card per pane
//  - A pane with no matching AgentEntry gets a nil `state`
//  - A pane's subagent children populate `children`
//  - unreadCount is carried from the entry
//  - A pending `.mcpTool` approval targeting a surface -> `.allowable`
//  - A pending `.agentQuestion` approval targeting a surface -> `.openOnly`
//  - An IPC event between two bound surfaces resolves to a `.ipc` edge
//    carrying that one message
//  - Repeated messages in one direction between the same pair merge into
//    one edge, messages newest first; the opposite direction is its own
//    edge; a message past `ipcEdgeLifetime` leaves its group, and a group
//    with no live message draws no edge; edge ids are stable per
//    (from, to) across rebuilds
//  - MissionMapSnapshot.nextIPCExpiry(in:lifetime:) is the earliest
//    expiry among every live message, not each line's newest
//  - An IPC event involving the app's own peer ID is excluded
//  - An IPC event whose peer has no surface binding is dropped
//  - A broadcast event expands into one edge per OTHER bound peer,
//    excluding the sender and the app peer
//  - An IPC event older than `ipcEdgeLifetime` is dropped
//  - A 30s-old IPC event still resolves to an edge under the real
//    `MissionMapView.ipcEdgeLifetime` (2 minutes)
//  - focusTarget follows AgentRowFocusTarget.resolve(source:surfaceID:
//    focusSurfaceID:) -- an explicit focusSurfaceID always wins over the
//    pane's own surfaceID
//  - cwd label abbreviation, via MissionMapCwdAbbreviator directly
//  - a card's usage is `usage[entry.sessionID]`; nil
//    for an entry with another or no session id, a pane with no entry,
//    or an empty `usage`; the agent kind is not consulted
//

import XCTest
@testable import Calyx

final class MissionMapSnapshotBuilderTests: XCTestCase {

    // MARK: - Helpers

    private func pane(
        surfaceID: UUID = UUID(), windowID: UUID = UUID(), groupID: UUID = UUID(),
        groupName: String = "Default", parentGroupName: String? = nil, tabID: UUID = UUID(), tabTitle: String = "Shell",
        title: String? = nil, cwd: String? = "/Users/dev/project", isFocused: Bool = false,
        agentKind: String? = nil, calyxSessionID: String? = nil
    ) -> CockpitPaneInfo {
        CockpitPaneInfo(
            surfaceID: surfaceID, windowID: windowID, groupName: groupName, parentGroupName: parentGroupName, tabID: tabID,
            tabTitle: tabTitle, title: title, cwd: cwd, isFocused: isFocused,
            agentKind: agentKind, calyxSessionID: calyxSessionID
        )
    }

    private func entry(
        surfaceID: UUID, source: AgentSource = .hooks, state: AgentState = .working,
        unreadCount: Int = 0, focusSurfaceID: UUID? = nil, sessionID: String? = "session-1",
        kind: String = AgentEntry.claudeCodeKind
    ) -> AgentEntry {
        AgentEntry(
            surfaceID: surfaceID, sessionID: sessionID, source: source, state: state,
            cwd: "/Users/dev/project", kind: kind, lastEventAt: Date(),
            unreadCount: unreadCount, focusSurfaceID: focusSurfaceID
        )
    }

    private func subagent(parentSurfaceID: UUID, agentID: String = "sub-1") -> SubagentEntry {
        SubagentEntry(
            parentSurfaceID: parentSurfaceID, agentID: agentID, agentType: "explore",
            state: .working, lastToolName: "Bash", lastToolSummary: "ls -la", startedAt: Date()
        )
    }

    private func mcpToolApproval(targetSurfaceID: UUID) -> ApprovalRequest {
        ApprovalRequest(
            id: UUID(), source: .mcpTool(name: "write_file"), targetSurfaceID: targetSurfaceID,
            payload: "", createdAt: Date()
        )
    }

    private func agentQuestionApproval(targetSurfaceID: UUID) -> ApprovalRequest {
        let prompt = AgentQuestionPrompt(
            questions: [
                AgentQuestionPrompt.Question(
                    text: "Which?", header: nil,
                    options: [AgentQuestionPrompt.Option(label: "a", description: nil, preview: nil)],
                    multiSelect: false
                ),
            ],
            originalToolInputJSON: Data()
        )
        return ApprovalRequest(
            id: UUID(), source: .agentQuestion(kind: AgentEntry.claudeCodeKind, prompt: prompt),
            targetSurfaceID: targetSurfaceID, payload: "", createdAt: Date()
        )
    }

    private func input(
        panes: [CockpitPaneInfo] = [], entries: [UUID: AgentEntry] = [:],
        children: [UUID: [SubagentEntry]] = [:], pendingApprovals: [ApprovalRequest] = [],
        ipcEvents: [IPCMessageEvent] = [], peerToSurface: [UUID: UUID] = [:],
        appPeerID: UUID? = nil, editedFiles: [AgentEditedFile] = [],
        git: [String: MissionMapGitBadge] = [:], now: Date = Date(),
        conflictWindow: TimeInterval = 300, ipcEdgeLifetime: TimeInterval = 30,
        usage: [String: UsageTokenTotals] = [:]
    ) -> MissionMapInput {
        var input = MissionMapInput(
            panes: panes, entries: entries, children: children, pendingApprovals: pendingApprovals,
            ipcEvents: ipcEvents, peerToSurface: peerToSurface, appPeerID: appPeerID,
            editedFiles: editedFiles, git: git, now: now, conflictWindow: conflictWindow,
            ipcEdgeLifetime: ipcEdgeLifetime
        )
        input.usage = usage
        return input
    }

    /// A session total; `output` makes rows for different sessions
    /// distinguishable.
    private func usageRow(output: Int64 = 1_500) -> UsageTokenTotals {
        UsageTokenTotals(input: 100, output: output, cacheRead: 20, cacheCreation: 3)
    }

    // MARK: - Git badge cwd

    /// The git badge is looked up under the same cwd the label shows:
    /// the entry's cwd when it differs from the pane's.
    func test_build_gitBadge_keyedByEntryCwd_whenEntryCwdDiffersFromPaneCwd() {
        let surfaceID = UUID()
        let paneA = pane(surfaceID: surfaceID, cwd: "/Users/dev/pane-dir")
        var agent = entry(surfaceID: surfaceID)
        agent.cwd = "/Users/dev/entry-dir"
        let badge = MissionMapGitBadge(branch: "main", shortHash: "abc1234", changedFileCount: 2)

        let keyedByEntry = MissionMapSnapshotBuilder.build(input: input(
            panes: [paneA], entries: [surfaceID: agent], git: ["/Users/dev/entry-dir": badge]
        ))
        let keyedByPane = MissionMapSnapshotBuilder.build(input: input(
            panes: [paneA], entries: [surfaceID: agent], git: ["/Users/dev/pane-dir": badge]
        ))

        XCTAssertEqual(keyedByEntry.cards.first?.git, badge)
        XCTAssertNil(keyedByPane.cards.first?.git)
    }

    // MARK: - Worktree task badge

    /// `input.worktreeTasks` is keyed by pane cwd like `git`; the card
    /// carries the badge for its cwd and nil when there is none.
    func test_build_worktreeTaskBadge_keyedByCwd_nilWhenAbsent() {
        let taskPane = pane(cwd: "/Users/dev/.calyx/worktrees/repo/task-demo")
        let otherPane = pane(cwd: "/Users/dev/project")
        let badge = MissionMapWorktreeTaskBadge(
            branch: "task/demo", base: "main", worktreePath: "/Users/dev/.calyx/worktrees/repo/task-demo"
        )
        var built = input(panes: [taskPane, otherPane])
        built.worktreeTasks = ["/Users/dev/.calyx/worktrees/repo/task-demo": badge]

        let result = MissionMapSnapshotBuilder.build(input: built)
        let byID = Dictionary(uniqueKeysWithValues: result.cards.map { ($0.id, $0) })

        XCTAssertEqual(byID[taskPane.surfaceID]?.worktreeTask, badge)
        XCTAssertNotNil(byID[otherPane.surfaceID], "precondition: one card per pane")
        XCTAssertNil(byID[otherPane.surfaceID]?.worktreeTask)
    }

    // MARK: - Cards

    func test_build_createsOneCardPerPane() {
        let paneA = pane()
        let paneB = pane()

        let snapshot = MissionMapSnapshotBuilder.build(input: input(panes: [paneA, paneB]))

        XCTAssertEqual(Set(snapshot.cards.map(\.id)), Set([paneA.surfaceID, paneB.surfaceID]))
    }

    func test_build_paneWithNoMatchingEntry_hasNilState() {
        let paneA = pane()

        let snapshot = MissionMapSnapshotBuilder.build(input: input(panes: [paneA], entries: [:]))

        XCTAssertEqual(snapshot.cards.first?.state, nil)
    }

    func test_build_paneWithMatchingEntry_carriesItsState() {
        let paneA = pane()
        let entryA = entry(surfaceID: paneA.surfaceID, state: .blocked)

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(panes: [paneA], entries: [paneA.surfaceID: entryA])
        )

        XCTAssertEqual(snapshot.cards.first?.state, .blocked)
    }

    func test_build_paneWithSubagentChildren_populatesChildCards() {
        let paneA = pane()
        let entryA = entry(surfaceID: paneA.surfaceID)
        let child = subagent(parentSurfaceID: paneA.surfaceID)

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(
                panes: [paneA], entries: [paneA.surfaceID: entryA],
                children: [paneA.surfaceID: [child]]
            )
        )

        XCTAssertEqual(snapshot.cards.first?.children.count, 1)
        XCTAssertEqual(snapshot.cards.first?.children.first?.id, child.agentID)
    }

    func test_build_unreadCount_carriedFromEntry() {
        let paneA = pane()
        let entryA = entry(surfaceID: paneA.surfaceID, unreadCount: 3)

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(panes: [paneA], entries: [paneA.surfaceID: entryA])
        )

        XCTAssertEqual(snapshot.cards.first?.unreadCount, 3)
    }

    // MARK: - Approvals

    func test_build_pendingMCPToolApproval_producesAllowable() {
        let paneA = pane()
        let approval = mcpToolApproval(targetSurfaceID: paneA.surfaceID)

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(panes: [paneA], pendingApprovals: [approval])
        )

        XCTAssertEqual(snapshot.cards.first?.approval, .allowable(approval.id))
    }

    func test_build_pendingAgentQuestionApproval_producesOpenOnly() {
        let paneA = pane()
        let approval = agentQuestionApproval(targetSurfaceID: paneA.surfaceID)

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(panes: [paneA], pendingApprovals: [approval])
        )

        XCTAssertEqual(snapshot.cards.first?.approval, .openOnly(approval.id))
    }

    func test_build_noApprovalForSurface_leavesApprovalNil() {
        let paneA = pane()

        let snapshot = MissionMapSnapshotBuilder.build(input: input(panes: [paneA]))

        XCTAssertNil(snapshot.cards.first?.approval)
    }

    // MARK: - IPC edges

    func test_build_ipcEvent_betweenTwoBoundSurfaces_resolvesToEdge() {
        let paneA = pane()
        let paneB = pane()
        let peerA = UUID()
        let peerB = UUID()
        let now = Date()
        let message = IPCMessageEvent(
            id: UUID(), from: peerA, to: peerB, content: "hi", sentAt: now, isBroadcast: false
        )

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(
                panes: [paneA, paneB], ipcEvents: [message],
                peerToSurface: [peerA: paneA.surfaceID, peerB: paneB.surfaceID],
                now: now, ipcEdgeLifetime: 30
            )
        )

        let ipcEdges = snapshot.edges.filter {
            if case .ipc = $0.kind { return true }
            return false
        }
        XCTAssertEqual(ipcEdges.count, 1)
        XCTAssertEqual(ipcEdges.first?.from, paneA.surfaceID)
        XCTAssertEqual(ipcEdges.first?.to, paneB.surfaceID)
        XCTAssertEqual(ipcEdges.first?.messageCount, 1)
        XCTAssertEqual(ipcEdges.first.flatMap { ipcMessages(of: $0) }?.map(\.id), [message.id])
    }

    /// The messages an `.ipc` edge carries, or `nil` for any other kind.
    private func ipcMessages(of edge: MissionMapEdge) -> [IPCMessageEvent]? {
        guard case .ipc(let messages) = edge.kind else { return nil }
        return messages
    }

    private func ipcEdges(in snapshot: MissionMapSnapshot) -> [MissionMapEdge] {
        snapshot.edges.filter { ipcMessages(of: $0) != nil }
    }

    private func directMessage(
        from: UUID, to: UUID, content: String, sentAt: Date
    ) -> IPCMessageEvent {
        IPCMessageEvent(id: UUID(), from: from, to: to, content: content, sentAt: sentAt, isBroadcast: false)
    }

    func test_build_threeMessagesSameDirection_mergeIntoOneEdgeNewestFirst() {
        let paneA = pane()
        let paneB = pane()
        let peerA = UUID()
        let peerB = UUID()
        let now = Date()
        // Fed oldest first, the way IPCMessageEventFeed stores them.
        let events = [
            directMessage(from: peerA, to: peerB, content: "first", sentAt: now.addingTimeInterval(-2)),
            directMessage(from: peerA, to: peerB, content: "second", sentAt: now.addingTimeInterval(-1)),
            directMessage(from: peerA, to: peerB, content: "third", sentAt: now),
        ]

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(
                panes: [paneA, paneB], ipcEvents: events,
                peerToSurface: [peerA: paneA.surfaceID, peerB: paneB.surfaceID],
                now: now, ipcEdgeLifetime: 30
            )
        )

        let edges = ipcEdges(in: snapshot)
        XCTAssertEqual(edges.count, 1, "Repeated A->B messages must share one line")
        XCTAssertEqual(edges.first?.from, paneA.surfaceID)
        XCTAssertEqual(edges.first?.to, paneB.surfaceID)
        XCTAssertEqual(edges.first?.messageCount, 3)
        XCTAssertEqual(edges.first?.newestSentAt, now)
        XCTAssertEqual(edges.first.flatMap { ipcMessages(of: $0) }?.map(\.content), ["third", "second", "first"])
    }

    func test_build_messagesInBothDirections_produceTwoEdges() {
        let paneA = pane()
        let paneB = pane()
        let peerA = UUID()
        let peerB = UUID()
        let now = Date()
        let events = [
            directMessage(from: peerA, to: peerB, content: "ping", sentAt: now.addingTimeInterval(-1)),
            directMessage(from: peerB, to: peerA, content: "pong", sentAt: now),
        ]

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(
                panes: [paneA, paneB], ipcEvents: events,
                peerToSurface: [peerA: paneA.surfaceID, peerB: paneB.surfaceID],
                now: now, ipcEdgeLifetime: 30
            )
        )

        let edges = ipcEdges(in: snapshot)
        XCTAssertEqual(edges.count, 2, "A->B and B->A are separate lines")
        let aToB = edges.first { $0.from == paneA.surfaceID && $0.to == paneB.surfaceID }
        let bToA = edges.first { $0.from == paneB.surfaceID && $0.to == paneA.surfaceID }
        XCTAssertEqual(aToB.flatMap { ipcMessages(of: $0) }?.map(\.content), ["ping"])
        XCTAssertEqual(bToA.flatMap { ipcMessages(of: $0) }?.map(\.content), ["pong"])
        XCTAssertNotEqual(aToB?.id, bToA?.id)
    }

    func test_build_messageOlderThanLifetime_isExcludedFromItsGroup() {
        let paneA = pane()
        let paneB = pane()
        let peerA = UUID()
        let peerB = UUID()
        let now = Date()
        let events = [
            directMessage(from: peerA, to: peerB, content: "stale", sentAt: now.addingTimeInterval(-60)),
            directMessage(from: peerA, to: peerB, content: "live", sentAt: now.addingTimeInterval(-5)),
        ]

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(
                panes: [paneA, paneB], ipcEvents: events,
                peerToSurface: [peerA: paneA.surfaceID, peerB: paneB.surfaceID],
                now: now, ipcEdgeLifetime: 30
            )
        )

        let edges = ipcEdges(in: snapshot)
        XCTAssertEqual(edges.count, 1)
        XCTAssertEqual(edges.first?.messageCount, 1)
        XCTAssertEqual(edges.first.flatMap { ipcMessages(of: $0) }?.map(\.content), ["live"])
    }

    func test_build_groupWithOnlyExpiredMessages_producesNoEdge() {
        let paneA = pane()
        let paneB = pane()
        let peerA = UUID()
        let peerB = UUID()
        let now = Date()
        let events = [
            directMessage(from: peerA, to: peerB, content: "old", sentAt: now.addingTimeInterval(-90)),
            directMessage(from: peerA, to: peerB, content: "older", sentAt: now.addingTimeInterval(-60)),
        ]

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(
                panes: [paneA, paneB], ipcEvents: events,
                peerToSurface: [peerA: paneA.surfaceID, peerB: paneB.surfaceID],
                now: now, ipcEdgeLifetime: 30
            )
        )

        XCTAssertTrue(snapshot.edges.isEmpty, "A pair whose messages have all expired must draw no line")
    }

    /// Two broadcasts from one sender still fan out to one line per
    /// recipient pane, each carrying both broadcasts.
    func test_build_repeatedBroadcasts_fanOutToOneEdgePerRecipientPair() {
        let paneSender = pane()
        let paneB = pane()
        let paneC = pane()
        let peerSender = UUID()
        let peerB = UUID()
        let peerC = UUID()
        let now = Date()
        let events = [
            IPCMessageEvent(
                id: UUID(), from: peerSender, to: UUID(), content: "one",
                sentAt: now.addingTimeInterval(-1), isBroadcast: true
            ),
            IPCMessageEvent(id: UUID(), from: peerSender, to: UUID(), content: "two", sentAt: now, isBroadcast: true),
        ]

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(
                panes: [paneSender, paneB, paneC], ipcEvents: events,
                peerToSurface: [peerSender: paneSender.surfaceID, peerB: paneB.surfaceID, peerC: paneC.surfaceID],
                now: now, ipcEdgeLifetime: 30
            )
        )

        let edges = ipcEdges(in: snapshot)
        XCTAssertEqual(edges.count, 2, "One line per recipient pane, not per broadcast")
        XCTAssertEqual(Set(edges.map(\.to)), Set([paneB.surfaceID, paneC.surfaceID]))
        XCTAssertTrue(edges.allSatisfy { $0.from == paneSender.surfaceID })
        for edge in edges {
            XCTAssertEqual(ipcMessages(of: edge)?.map(\.content), ["two", "one"])
        }
    }

    func test_build_ipcEdgeID_isStableAcrossRebuildsWhenAMessageIsAdded() {
        let paneA = pane()
        let paneB = pane()
        let peerA = UUID()
        let peerB = UUID()
        let now = Date()
        let first = directMessage(from: peerA, to: peerB, content: "first", sentAt: now.addingTimeInterval(-2))
        let second = directMessage(from: peerA, to: peerB, content: "second", sentAt: now)
        let peers = [peerA: paneA.surfaceID, peerB: paneB.surfaceID]

        let before = MissionMapSnapshotBuilder.build(
            input: input(panes: [paneA, paneB], ipcEvents: [first], peerToSurface: peers, now: now, ipcEdgeLifetime: 30)
        )
        let after = MissionMapSnapshotBuilder.build(
            input: input(
                panes: [paneA, paneB], ipcEvents: [first, second], peerToSurface: peers, now: now, ipcEdgeLifetime: 30
            )
        )

        let expectedID = MissionMapStableID.make("ipc:\(paneA.surfaceID.uuidString):\(paneB.surfaceID.uuidString)")
        XCTAssertEqual(ipcEdges(in: before).map(\.id), [expectedID])
        XCTAssertEqual(ipcEdges(in: after).map(\.id), [expectedID])
        XCTAssertEqual(ipcEdges(in: after).first?.messageCount, 2)
    }

    /// IPC edges come out ordered by `from.uuidString`, then
    /// `to.uuidString`, whatever order their messages arrived in.
    func test_build_ipcEdges_areOrderedByFromThenTo() {
        let panes = (0..<3).map { _ in pane() }
        let peers = panes.map { _ in UUID() }
        let now = Date()
        var events: [IPCMessageEvent] = []
        for (i, from) in peers.enumerated() {
            for (j, to) in peers.enumerated() where i != j {
                events.append(directMessage(from: from, to: to, content: "\(i)->\(j)", sentAt: now))
            }
        }
        var peerToSurface: [UUID: UUID] = [:]
        for (peer, pane) in zip(peers, panes) {
            peerToSurface[peer] = pane.surfaceID
        }

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(
                panes: panes, ipcEvents: events.reversed(), peerToSurface: peerToSurface,
                now: now, ipcEdgeLifetime: 30
            )
        )

        let pairs = ipcEdges(in: snapshot).map { [$0.from.uuidString, $0.to.uuidString] }
        XCTAssertEqual(pairs.count, 6)
        XCTAssertEqual(pairs, pairs.sorted { $0.lexicographicallyPrecedes($1) })
    }

    func test_build_ipcEvent_involvingAppPeer_isExcluded() {
        let paneA = pane()
        let appPeer = UUID()
        let peerA = UUID()
        let now = Date()
        let message = IPCMessageEvent(
            id: UUID(), from: peerA, to: appPeer, content: "hi", sentAt: now, isBroadcast: false
        )

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(
                panes: [paneA], ipcEvents: [message],
                peerToSurface: [peerA: paneA.surfaceID, appPeer: UUID()],
                appPeerID: appPeer, now: now, ipcEdgeLifetime: 30
            )
        )

        XCTAssertTrue(snapshot.edges.isEmpty, "An edge touching the app's own peer must be excluded")
    }

    func test_build_ipcEvent_unresolvedPeer_isDropped() {
        let paneA = pane()
        let peerA = UUID()
        let unresolvedPeer = UUID()
        let now = Date()
        let message = IPCMessageEvent(
            id: UUID(), from: peerA, to: unresolvedPeer, content: "hi", sentAt: now, isBroadcast: false
        )

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(
                panes: [paneA], ipcEvents: [message], peerToSurface: [peerA: paneA.surfaceID],
                now: now, ipcEdgeLifetime: 30
            )
        )

        XCTAssertTrue(snapshot.edges.isEmpty, "An event whose recipient peer has no surface binding must be dropped")
    }

    /// A broadcast expands into one edge per OTHER bound peer (excluding
    /// the sender and the app peer), regardless of the event's own `to`
    /// field.
    func test_build_broadcastEvent_expandsToOneEdgePerOtherBoundPeer() {
        let paneSender = pane()
        let paneB = pane()
        let paneC = pane()
        let peerSender = UUID()
        let peerB = UUID()
        let peerC = UUID()
        let appPeer = UUID()
        let now = Date()
        let broadcast = IPCMessageEvent(
            id: UUID(), from: peerSender, to: UUID(), content: "hello all", sentAt: now, isBroadcast: true
        )

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(
                panes: [paneSender, paneB, paneC], ipcEvents: [broadcast],
                peerToSurface: [
                    peerSender: paneSender.surfaceID, peerB: paneB.surfaceID, peerC: paneC.surfaceID,
                    appPeer: UUID(),
                ],
                appPeerID: appPeer, now: now, ipcEdgeLifetime: 30
            )
        )

        let ipcEdges = snapshot.edges.filter {
            if case .ipc = $0.kind { return true }
            return false
        }
        XCTAssertEqual(ipcEdges.count, 2, "One edge per recipient (B and C), excluding the sender and app peer")
        XCTAssertEqual(Set(ipcEdges.map(\.to)), Set([paneB.surfaceID, paneC.surfaceID]))
        XCTAssertTrue(ipcEdges.allSatisfy { $0.from == paneSender.surfaceID })
    }

    func test_build_expiredIpcEvent_isDropped() {
        let paneA = pane()
        let paneB = pane()
        let peerA = UUID()
        let peerB = UUID()
        let now = Date()
        let staleMessage = IPCMessageEvent(
            id: UUID(), from: peerA, to: peerB, content: "old", sentAt: now.addingTimeInterval(-60),
            isBroadcast: false
        )

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(
                panes: [paneA, paneB], ipcEvents: [staleMessage],
                peerToSurface: [peerA: paneA.surfaceID, peerB: paneB.surfaceID],
                now: now, ipcEdgeLifetime: 30
            )
        )

        XCTAssertTrue(snapshot.edges.isEmpty, "An IPC event older than ipcEdgeLifetime must be dropped")
    }

    /// Reproduces the user's own flow: two Claude Code panes, both bound
    /// to peers, one `send_message` 30 seconds ago -- well past the old
    /// 6-second `MissionMapView.ipcEdgeLifetime`, but still comfortably
    /// inside the real one (`MissionMapView.ipcEdgeLifetime`, 120s) a
    /// human opening the map a few seconds after switching windows would
    /// actually see. Pins the production constant directly (not a
    /// test-local literal), so a future lifetime regression fails here
    /// too, not just in `test_build_expiredIpcEvent_isDropped`'s own
    /// shorter, test-local window.
    func test_build_sendMessage30SecondsAgo_stillProducesOneIPCEdge() {
        let paneA = pane()
        let paneB = pane()
        let peerA = UUID()
        let peerB = UUID()
        let now = Date()
        let message = IPCMessageEvent(
            id: UUID(), from: peerA, to: peerB, content: "hi", sentAt: now.addingTimeInterval(-30),
            isBroadcast: false
        )

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(
                panes: [paneA, paneB], ipcEvents: [message],
                peerToSurface: [peerA: paneA.surfaceID, peerB: paneB.surfaceID],
                now: now, ipcEdgeLifetime: MissionMapView.ipcEdgeLifetime
            )
        )

        let ipcEdges = snapshot.edges.filter {
            if case .ipc = $0.kind { return true }
            return false
        }
        XCTAssertEqual(ipcEdges.count, 1, "A 30s-old message must still draw its pulse line under the real lifetime")
    }

    // MARK: - Next IPC expiry

    /// The expiry tick must fire when the OLDEST live message expires, so
    /// the rebuild drops it from its line: messages at t=0 and t=100 with
    /// a 120 s lifetime expire first at t=120, not t=220.
    func test_nextIPCExpiry_isEarliestExpiryAmongAllMessages() {
        let base = Date(timeIntervalSince1970: 1_000)
        let peer = UUID()
        func message(at offset: TimeInterval) -> IPCMessageEvent {
            directMessage(from: peer, to: peer, content: "m", sentAt: base.addingTimeInterval(offset))
        }
        let edges = [
            MissionMapEdge(id: UUID(), from: UUID(), to: UUID(), kind: .ipc(messages: [message(at: 100), message(at: 0)])),
            MissionMapEdge(id: UUID(), from: UUID(), to: UUID(), kind: .ipc(messages: [message(at: 50)])),
            MissionMapEdge(id: UUID(), from: UUID(), to: UUID(), kind: .conflict(file: "a", fullPath: "/a")),
        ]

        XCTAssertEqual(
            MissionMapSnapshot.nextIPCExpiry(in: edges, lifetime: 120), base.addingTimeInterval(120)
        )
    }

    func test_nextIPCExpiry_noIPCEdges_isNil() {
        let edges = [MissionMapEdge(id: UUID(), from: UUID(), to: UUID(), kind: .conflict(file: "a", fullPath: "/a"))]

        XCTAssertNil(MissionMapSnapshot.nextIPCExpiry(in: edges, lifetime: 120))
    }

    // MARK: - focusTarget

    func test_build_focusTarget_explicitFocusSurfaceID_winsOverPaneSurfaceID() {
        let paneA = pane()
        let otherSurface = UUID()
        let entryA = entry(surfaceID: paneA.surfaceID, source: .external, focusSurfaceID: otherSurface)

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(panes: [paneA], entries: [paneA.surfaceID: entryA])
        )

        XCTAssertEqual(snapshot.cards.first?.focusTarget, otherSurface)
    }

    func test_build_focusTarget_noFocusSurfaceID_fallsBackToPaneSurfaceID() {
        let paneA = pane()
        let entryA = entry(surfaceID: paneA.surfaceID, source: .hooks, focusSurfaceID: nil)

        let snapshot = MissionMapSnapshotBuilder.build(
            input: input(panes: [paneA], entries: [paneA.surfaceID: entryA])
        )

        XCTAssertEqual(snapshot.cards.first?.focusTarget, paneA.surfaceID)
    }

    // MARK: - MissionMapCwdAbbreviator

    func test_abbreviate_nilPath_returnsNA() {
        XCTAssertEqual(MissionMapCwdAbbreviator.abbreviate(nil, home: "/Users/dev", maxComponents: 2), "N/A")
    }

    func test_abbreviate_emptyPath_returnsNA() {
        XCTAssertEqual(MissionMapCwdAbbreviator.abbreviate("", home: "/Users/dev", maxComponents: 2), "N/A")
    }

    /// Under home, with the remaining path no longer than maxComponents:
    /// no truncation ellipsis, just the "~/" prefix.
    func test_abbreviate_underHome_shortPath_prefixesWithTilde_noTruncation() {
        let result = MissionMapCwdAbbreviator.abbreviate(
            "/Users/dev/project", home: "/Users/dev", maxComponents: 2
        )

        XCTAssertEqual(result, "~/project")
    }

    /// Under home, with more remaining components than maxComponents:
    /// keeps only the LAST maxComponents, with a "…" marker for the
    /// elided prefix.
    func test_abbreviate_underHome_longPath_keepsLastComponentsWithEllipsis() {
        let result = MissionMapCwdAbbreviator.abbreviate(
            "/Users/dev/workspace/calyx/Sources/App", home: "/Users/dev", maxComponents: 2
        )

        XCTAssertEqual(result, "~/…/Sources/App")
    }

    /// Not under home, path longer than maxComponents: same "…" +
    /// last-N-components shape, without a leading "~".
    func test_abbreviate_notUnderHome_longPath_keepsLastComponentsWithEllipsis() {
        let result = MissionMapCwdAbbreviator.abbreviate(
            "/var/tmp/build/output/artifacts", home: "/Users/dev", maxComponents: 2
        )

        XCTAssertEqual(result, "…/output/artifacts")
    }

    /// Not under home, path no longer than maxComponents: returned as-is.
    func test_abbreviate_notUnderHome_shortPath_returnsUnchanged() {
        let result = MissionMapCwdAbbreviator.abbreviate("/var/tmp", home: "/Users/dev", maxComponents: 2)

        XCTAssertEqual(result, "/var/tmp")
    }

    // MARK: - Usage

    /// A pane whose agent entry's session has a usage row carries that row.
    func test_build_usage_isTheSessionsRow_whenEntrySessionHasARow() {
        let surfaceID = UUID()
        let row = usageRow()
        let result = MissionMapSnapshotBuilder.build(input: input(
            panes: [pane(surfaceID: surfaceID)],
            entries: [surfaceID: entry(surfaceID: surfaceID, sessionID: "session-1")],
            usage: ["session-1": row]
        ))

        XCTAssertEqual(result.cards.first?.usage, row)
    }

    /// Each pane gets its own session's row, not another pane's.
    func test_build_usage_followsEachPanesOwnSession() {
        let a = UUID()
        let b = UUID()
        let rowA = usageRow(output: 1_500)
        let rowB = usageRow(output: 2_700)
        let result = MissionMapSnapshotBuilder.build(input: input(
            panes: [pane(surfaceID: a), pane(surfaceID: b)],
            entries: [
                a: entry(surfaceID: a, sessionID: "session-a"),
                b: entry(surfaceID: b, sessionID: "session-b"),
            ],
            usage: ["session-a": rowA, "session-b": rowB]
        ))

        let rows = Dictionary(uniqueKeysWithValues: result.cards.map { ($0.id, $0.usage) })
        XCTAssertEqual(rows[a], rowA)
        XCTAssertEqual(rows[b], rowB)
    }

    func test_build_usage_isNil_whenEntrySessionHasNoRow() {
        let surfaceID = UUID()
        let result = MissionMapSnapshotBuilder.build(input: input(
            panes: [pane(surfaceID: surfaceID)],
            entries: [surfaceID: entry(surfaceID: surfaceID, sessionID: "session-2")],
            usage: ["session-1": usageRow()]
        ))

        XCTAssertEqual(result.cards.count, 1)
        XCTAssertNil(result.cards.first?.usage)
    }

    func test_build_usage_isNil_whenEntryHasNoSessionID() {
        let surfaceID = UUID()
        let result = MissionMapSnapshotBuilder.build(input: input(
            panes: [pane(surfaceID: surfaceID)],
            entries: [surfaceID: entry(surfaceID: surfaceID, sessionID: nil)],
            usage: ["session-1": usageRow(), "": usageRow()]
        ))

        XCTAssertEqual(result.cards.count, 1)
        XCTAssertNil(result.cards.first?.usage)
    }

    /// A pane no agent has reported from has no session, even when its
    /// pane carries a Calyx session id that matches a usage key.
    func test_build_usage_isNil_whenPaneHasNoEntry() {
        let surfaceID = UUID()
        let result = MissionMapSnapshotBuilder.build(input: input(
            panes: [pane(surfaceID: surfaceID, agentKind: AgentEntry.claudeCodeKind, calyxSessionID: "session-1")],
            usage: ["session-1": usageRow()]
        ))

        XCTAssertEqual(result.cards.count, 1)
        XCTAssertNil(result.cards.first?.usage)
    }

    func test_build_usage_isNilOnEveryCard_whenUsageIsEmpty() {
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let result = MissionMapSnapshotBuilder.build(input: input(
            panes: [pane(surfaceID: a), pane(surfaceID: b), pane(surfaceID: c)],
            entries: [
                a: entry(surfaceID: a, sessionID: "session-1"),
                b: entry(surfaceID: b, sessionID: "session-2"),
            ]
        ))

        XCTAssertEqual(result.cards.count, 3)
        XCTAssertEqual(result.cards.map(\.usage), [nil, nil, nil])
    }

    /// The agent kind is not checked: a row keyed by the entry's session
    /// is carried whatever the kind.
    func test_build_usage_doesNotDependOnAgentKind() {
        let surfaceID = UUID()
        let row = usageRow()
        let result = MissionMapSnapshotBuilder.build(input: input(
            panes: [pane(surfaceID: surfaceID)],
            entries: [surfaceID: entry(surfaceID: surfaceID, sessionID: "session-1", kind: AgentEntry.codexKind)],
            usage: ["session-1": row]
        ))

        XCTAssertEqual(result.cards.first?.usage, row)
    }

    func test_build_nestedGroupsWithSameChildName_produceDistinctLanes() {
        let paneA = pane(surfaceID: UUID(), groupName: "Agents", parentGroupName: "Auto Order Entry")
        let paneB = pane(surfaceID: UUID(), groupName: "Agents", parentGroupName: "Inventory Sync")
        let topPane = pane(surfaceID: UUID(), groupName: "Default", parentGroupName: nil)

        let result = MissionMapSnapshotBuilder.build(input: input(panes: [paneA, paneB, topPane]))

        XCTAssertEqual(result.groups.map(\.name), [
            "Auto Order Entry / Agents",
            "Inventory Sync / Agents",
            "Default",
        ])
        XCTAssertEqual(result.cards.map(\.groupName), [
            "Auto Order Entry / Agents",
            "Inventory Sync / Agents",
            "Default",
        ])
        XCTAssertNotEqual(result.cards[0].groupID, result.cards[1].groupID)
    }
}
