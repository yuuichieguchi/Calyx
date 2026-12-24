// SessionSnapshot.swift
// Calyx
//
// Codable DTOs for session persistence. Off-main-thread safe.

import Foundation

struct SessionSnapshot: Codable, Equatable {
    static let currentSchemaVersion = 7

    let schemaVersion: Int
    let windows: [WindowSnapshot]

    init(schemaVersion: Int = Self.currentSchemaVersion, windows: [WindowSnapshot] = []) {
        self.schemaVersion = schemaVersion
        self.windows = windows
    }
}

extension SessionSnapshot {
    static func migrate(_ snapshot: SessionSnapshot) -> SessionSnapshot {
        // Currently v2→v3 defaults are handled by Decodable init.
        // Just normalize the version number.
        return SessionSnapshot(schemaVersion: currentSchemaVersion, windows: snapshot.windows)
    }

    /// Drops persisted windows that contain no persisted tabs, and drops
    /// empty tab groups inside otherwise-restorable windows. This treats a
    /// "window with zero tabs" the same as a truly empty snapshot: there is
    /// nothing restorable there, and trying to restore it only creates a
    /// transient window that immediately closes again.
    func removingEmptyWindows() -> SessionSnapshot {
        SessionSnapshot(
            schemaVersion: schemaVersion,
            windows: windows.compactMap { $0.removingEmptyTabGroups() }
        )
    }
}

struct WindowSnapshot: Codable, Equatable {
    let id: UUID
    let frame: CGRect
    let groups: [TabGroupSnapshot]
    let activeGroupID: UUID?
    let showSidebar: Bool
    let sidebarWidth: CGFloat
    let isFullScreen: Bool

    private enum CodingKeys: String, CodingKey {
        case id, frame, groups, activeGroupID, showSidebar, sidebarWidth, isFullScreen
    }

    init(id: UUID = UUID(), frame: CGRect = .zero, groups: [TabGroupSnapshot] = [], activeGroupID: UUID? = nil, showSidebar: Bool = true, sidebarWidth: CGFloat = SidebarLayout.defaultWidth, isFullScreen: Bool = false) {
        self.id = id
        self.frame = frame
        self.groups = groups
        self.activeGroupID = activeGroupID
        self.showSidebar = showSidebar
        self.sidebarWidth = sidebarWidth
        self.isFullScreen = isFullScreen
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        frame = try container.decode(CGRect.self, forKey: .frame)
        groups = try container.decode([TabGroupSnapshot].self, forKey: .groups)
        activeGroupID = try container.decodeIfPresent(UUID.self, forKey: .activeGroupID)
        showSidebar = try container.decodeIfPresent(Bool.self, forKey: .showSidebar) ?? true
        let rawWidth = try container.decodeIfPresent(CGFloat.self, forKey: .sidebarWidth) ?? SidebarLayout.defaultWidth
        sidebarWidth = SidebarLayout.clampWidth(rawWidth)
        isFullScreen = try container.decodeIfPresent(Bool.self, forKey: .isFullScreen) ?? false
    }

    func clampedToScreen(screenFrame: CGRect) -> WindowSnapshot {
        // If frame doesn't intersect screen at all, center it
        if !screenFrame.intersects(frame) {
            let w = max(frame.width, 400)
            let h = max(frame.height, 300)
            let centered = CGRect(
                x: screenFrame.midX - w / 2,
                y: screenFrame.midY - h / 2,
                width: w, height: h
            )
            return WindowSnapshot(id: id, frame: centered, groups: groups, activeGroupID: activeGroupID, showSidebar: showSidebar, sidebarWidth: sidebarWidth, isFullScreen: isFullScreen)
        }

        var f = frame
        // Enforce minimum size first so clamping uses correct dimensions
        f.size.width = max(f.size.width, 400)
        f.size.height = max(f.size.height, 300)
        if f.origin.x < screenFrame.origin.x { f.origin.x = screenFrame.origin.x }
        if f.origin.y < screenFrame.origin.y { f.origin.y = screenFrame.origin.y }
        if f.maxX > screenFrame.maxX { f.origin.x = screenFrame.maxX - f.width }
        if f.maxY > screenFrame.maxY { f.origin.y = screenFrame.maxY - f.height }
        return WindowSnapshot(id: id, frame: f, groups: groups, activeGroupID: activeGroupID, showSidebar: showSidebar, sidebarWidth: sidebarWidth, isFullScreen: isFullScreen)
    }

    func removingEmptyTabGroups() -> WindowSnapshot? {
        let rawParents: [UUID: UUID?] = Dictionary(
            groups.map { ($0.id, $0.parentGroupID) },
            uniquingKeysWith: { first, _ in first }
        )
        let sanitized: [TabGroupSnapshot] = groups.map { group in
            guard let pid = group.parentGroupID else { return group }
            guard pid != group.id,
                  let parentParent = rawParents[pid],
                  parentParent == nil else {
                return TabGroupSnapshot(
                    id: group.id,
                    name: group.name,
                    color: group.color,
                    tabs: group.tabs,
                    activeTabID: group.activeTabID,
                    isCollapsed: group.isCollapsed,
                    parentGroupID: nil
                )
            }
            return group
        }

        let nonEmptyChildren = sanitized.filter { $0.parentGroupID != nil && !$0.tabs.isEmpty }
        let parentIDsWithChildren = Set(nonEmptyChildren.compactMap(\.parentGroupID))

        var keptGroups: [TabGroupSnapshot] = []
        for parent in sanitized where parent.parentGroupID == nil {
            if !parent.tabs.isEmpty || parentIDsWithChildren.contains(parent.id) {
                keptGroups.append(parent)
                keptGroups.append(contentsOf: nonEmptyChildren.filter { $0.parentGroupID == parent.id })
            }
        }

        guard keptGroups.contains(where: { !$0.tabs.isEmpty }) else { return nil }

        let resolvedActiveGroupID: UUID?
        if let aid = activeGroupID, let activeSnap = keptGroups.first(where: { $0.id == aid }) {
            if !activeSnap.tabs.isEmpty {
                resolvedActiveGroupID = aid
            } else {
                resolvedActiveGroupID = keptGroups.first(where: { $0.parentGroupID == aid && !$0.tabs.isEmpty })?.id
                    ?? keptGroups.first(where: { !$0.tabs.isEmpty })?.id
            }
        } else {
            resolvedActiveGroupID = keptGroups.first(where: { !$0.tabs.isEmpty })?.id
        }

        return WindowSnapshot(
            id: id,
            frame: frame,
            groups: keptGroups,
            activeGroupID: resolvedActiveGroupID,
            showSidebar: showSidebar,
            sidebarWidth: sidebarWidth,
            isFullScreen: isFullScreen
        )
    }
}

struct TabGroupSnapshot: Codable, Equatable {
    let id: UUID
    let name: String
    let color: String?
    let tabs: [TabSnapshot]
    let activeTabID: UUID?
    let isCollapsed: Bool
    let parentGroupID: UUID?

    private enum CodingKeys: String, CodingKey {
        case id, name, color, tabs, activeTabID, isCollapsed, parentGroupID
    }

    init(id: UUID = UUID(), name: String = "Default", color: String? = nil, tabs: [TabSnapshot] = [], activeTabID: UUID? = nil, isCollapsed: Bool = false, parentGroupID: UUID? = nil) {
        self.id = id
        self.name = name
        self.color = color
        self.tabs = tabs
        self.activeTabID = activeTabID
        self.isCollapsed = isCollapsed
        self.parentGroupID = parentGroupID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        color = try container.decodeIfPresent(String.self, forKey: .color)
        tabs = try container.decode([TabSnapshot].self, forKey: .tabs)
        activeTabID = try container.decodeIfPresent(UUID.self, forKey: .activeTabID)
        isCollapsed = try container.decodeIfPresent(Bool.self, forKey: .isCollapsed) ?? false
        parentGroupID = try container.decodeIfPresent(UUID.self, forKey: .parentGroupID)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(color, forKey: .color)
        try container.encode(tabs, forKey: .tabs)
        try container.encodeIfPresent(activeTabID, forKey: .activeTabID)
        try container.encode(isCollapsed, forKey: .isCollapsed)
        try container.encodeIfPresent(parentGroupID, forKey: .parentGroupID)
    }
}

struct TabSnapshot: Codable, Equatable {
    let id: UUID
    let title: String
    let titleOverride: String?
    let pwd: String?
    let splitTree: SplitTree
    let browserURL: URL?
    /// Schema v6: calyx-session references keyed by leaf surface UUID
    /// (a subset of `splitTree`'s leaf IDs). `nil` for a v5-and-earlier
    /// snapshot or a tab with no persistent sessions — synthesized
    /// Codable already decodes a missing/absent key as `nil` for an
    /// Optional stored property, so no custom `init(from:)` is needed
    /// for backward compatibility here (contrast `WindowSnapshot` /
    /// `TabGroupSnapshot`, whose custom inits exist only because their
    /// added fields default to non-nil values).
    let sessionRefs: [UUID: SessionRef]?
    /// Herdr pane-bridge references keyed by leaf surface UUID,
    /// mirroring `sessionRefs` exactly: `nil` for a snapshot that
    /// predates this field, or a tab with no herdr-bridged leaves. Same nil-when-empty write
    /// and absent-or-null-decodes-to-nil read shape, so no custom
    /// Codable is needed here either.
    let herdrPaneRefs: [UUID: HerdrPaneRef]?
    /// Schema v7: Mission Map card drag offsets keyed by leaf surface
    /// UUID, mirroring `sessionRefs`/`herdrPaneRefs`: `nil` for a
    /// v6-and-earlier snapshot or a tab with no moved cards, with the
    /// same nil-when-empty write and absent-decodes-to-nil read.
    let missionMapCardOffsets: [UUID: CGSize]?

    init(id: UUID = UUID(), title: String = "Terminal", titleOverride: String? = nil, pwd: String? = nil, splitTree: SplitTree = SplitTree(), browserURL: URL? = nil, sessionRefs: [UUID: SessionRef]? = nil, herdrPaneRefs: [UUID: HerdrPaneRef]? = nil, missionMapCardOffsets: [UUID: CGSize]? = nil) {
        self.id = id
        self.title = title
        self.titleOverride = titleOverride
        self.pwd = pwd
        self.splitTree = splitTree
        self.browserURL = browserURL
        self.sessionRefs = sessionRefs
        self.herdrPaneRefs = herdrPaneRefs
        self.missionMapCardOffsets = missionMapCardOffsets
    }
}

extension Dictionary where Key == UUID {
    /// Re-keys a leaf-UUID-keyed dictionary the same way
    /// `SplitTree.remapLeafIDs(_:)` re-keys leaves: a key present in
    /// `mapping` moves to its mapped value; a key absent from `mapping`
    /// is left exactly as it was. Generic over `Value` (originally
    /// `SessionRef`-only, reused verbatim for
    /// `[UUID: HerdrPaneRef]` -- `tab.herdrPaneRefs.remappingKeys(mapping)`
    /// alongside `tab.sessionRefs.remappingKeys(mapping)` -- rather than
    /// duplicating this loop for a second value type). Used directly on
    /// the runtime `Tab.sessionRefs`/`Tab.herdrPaneRefs`/
    /// `Tab.missionMapCardOffsets` dictionaries by
    /// both `AppDelegate.restoreTabSurfaces` (full-restore success) and
    /// `CalyxWindowController.performReconnect` (surface swap) -- there
    /// is no `TabSnapshot`-level equivalent; restore/reconnect always
    /// operate on the live `Tab`, never reconstruct a whole
    /// `TabSnapshot` mid-flight.
    func remappingKeys(_ mapping: [UUID: UUID]) -> [UUID: Value] {
        var result: [UUID: Value] = [:]
        for (leafID, ref) in self {
            result[mapping[leafID] ?? leafID] = ref
        }
        return result
    }
}

// MARK: - Conversion to/from Runtime Models

extension AppSession {
    func snapshot() -> SessionSnapshot {
        SessionSnapshot(
            windows: windows.map { $0.snapshot() }
        )
    }
}

extension WindowSession {
    func snapshot() -> WindowSnapshot {
        WindowSnapshot(
            id: id,
            frame: .zero, // Frame is set by the caller from NSWindow
            groups: groups.map { $0.snapshot() },
            activeGroupID: activeGroupID,
            showSidebar: showSidebar,
            sidebarWidth: sidebarWidth
        )
    }
}

extension TabGroup {
    func snapshot(browserURLOverride: (UUID) -> URL? = { _ in nil }) -> TabGroupSnapshot {
        let persistedTabs = tabs.compactMap { $0.snapshot(browserURLOverride: browserURLOverride($0.id)) }
        return TabGroupSnapshot(
            id: id,
            name: name,
            color: color.rawValue,
            tabs: persistedTabs,
            activeTabID: activeTabID(ifOnlyTabsRemain: Set(persistedTabs.map(\.id))),
            isCollapsed: isCollapsed,
            parentGroupID: parentGroupID
        )
    }
}

extension Tab {
    func snapshot(browserURLOverride: URL? = nil) -> TabSnapshot? {
        let refs = sessionRefs.isEmpty ? nil : sessionRefs
        let herdrRefs = herdrPaneRefs.isEmpty ? nil : herdrPaneRefs
        let cardOffsets = missionMapCardOffsets.isEmpty ? nil : missionMapCardOffsets
        switch content {
        case .diff:
            return nil
        case .terminal:
            return TabSnapshot(id: id, title: title, titleOverride: titleOverride, pwd: pwd, splitTree: splitTree, browserURL: nil, sessionRefs: refs, herdrPaneRefs: herdrRefs, missionMapCardOffsets: cardOffsets)
        case .browser(let url):
            return TabSnapshot(id: id, title: title, titleOverride: titleOverride, pwd: pwd, splitTree: splitTree, browserURL: browserURLOverride ?? url, sessionRefs: refs, herdrPaneRefs: herdrRefs, missionMapCardOffsets: cardOffsets)
        }
    }

    convenience init(snapshot: TabSnapshot) {
        let content: TabContent = if let url = snapshot.browserURL {
            .browser(url: url)
        } else {
            .terminal
        }
        self.init(
            id: snapshot.id,
            title: snapshot.title,
            titleOverride: snapshot.titleOverride,
            pwd: snapshot.pwd,
            splitTree: snapshot.splitTree,
            content: content,
            sessionRefs: snapshot.sessionRefs ?? [:]
        )
        // Parallel side-channel, restored independently of sessionRefs --
        // never routed through the Tab designated init (see Tab.swift's
        // own herdrPaneRefs doc comment).
        self.herdrPaneRefs = snapshot.herdrPaneRefs ?? [:]
        self.missionMapCardOffsets = snapshot.missionMapCardOffsets ?? [:]
    }
}

extension TabGroup {
    convenience init(snapshot: TabGroupSnapshot) {
        let tabs = snapshot.tabs.map { Tab(snapshot: $0) }
        let color = TabGroupColor(rawValue: snapshot.color ?? "blue") ?? .blue
        let activeTabStillExists = tabs.contains { $0.id == snapshot.activeTabID }
        self.init(
            id: snapshot.id,
            name: snapshot.name,
            color: color,
            isCollapsed: snapshot.isCollapsed,
            tabs: tabs,
            activeTabID: activeTabStillExists ? snapshot.activeTabID : tabs.first?.id,
            parentGroupID: snapshot.parentGroupID
        )
    }
}

extension WindowSession {
    convenience init(snapshot: WindowSnapshot) {
        let groups = snapshot.groups.map { TabGroup(snapshot: $0) }
        self.init(
            id: snapshot.id,
            groups: groups,
            activeGroupID: snapshot.activeGroupID,
            showSidebar: snapshot.showSidebar,
            sidebarWidth: snapshot.sidebarWidth
        )
    }
}
