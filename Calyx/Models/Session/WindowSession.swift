// WindowSession.swift
// Calyx
//
// Represents a single window's state with tab groups.

import Foundation

enum TabRemoveResult {
    case switchedTab(groupID: UUID, tabID: UUID)
    case switchedGroup(groupID: UUID, tabID: UUID)
    case windowShouldClose
}

@MainActor @Observable
class WindowSession: Identifiable {
    let id: UUID
    var groups: [TabGroup]
    var activeGroupID: UUID?
    var showSidebar: Bool
    var showCommandPalette: Bool = false
    var showComposeOverlay: Bool = false
    /// Mission Map (the all-panes overview). Transient like the two
    /// overlays above: never serialized, always starts hidden.
    var showMissionMap: Bool = false
    var composeOverlayHeight: CGFloat = 120
    var composeOverlayText: String = ""
    var sidebarMode: SidebarMode = .tabs
    /// Phase of the Changes sidebar as a whole: `.notLoaded` before the
    /// first discovery, `.loading` during it, `.loaded` once sections are
    /// on screen, `.notRepository` when no seed directory is inside a
    /// repository, and `.error` when discovery itself could not run.
    /// Per-section state lives in `gitRepoChanges`.
    var gitChangesState: GitChangesState = .notLoaded
    /// Commit file lists keyed by full SHA. Global rather than per-repo
    /// because a commit's file list is identical from every worktree that
    /// can see it.
    var commitFiles: [String: [CommitFileEntry]] = [:]
    var isGitRefreshing: Bool = false
    /// Set when repository discovery itself fails while sections are still
    /// on screen. Per-section failures use `GitRepoChanges.staleRefreshMessage`.
    var gitStaleRefreshMessage: String?
    var gitRepoSections: [GitRepoDescriptor] = []
    var gitRepoChanges: [String: GitRepoChanges] = [:]
    var gitActiveRepoID: String?
    var gitExpandedRepoIDs: Set<String> = []
    /// Per-section ref-picker choice, keyed by repo ID. Missing a key means
    /// `.auto`, mirroring `GitRefFilterSettings.selection(forRepo:)`'s own
    /// default.
    var gitRefSelections: [String: GitRefSelection] = [:]
    var sidebarWidth: CGFloat = SidebarLayout.defaultWidth

    static let minSidebarWidth: CGFloat = SidebarLayout.minWidth
    static let maxSidebarWidth: CGFloat = SidebarLayout.maxWidth
    static let composeMinHeight: CGFloat = 60
    static let composeMaxHeight: CGFloat = 400

    var activeGroup: TabGroup? {
        groups.first { $0.id == activeGroupID }
    }

    var topLevelGroups: [TabGroup] {
        groups.filter { $0.parentGroupID == nil }
    }

    func childGroups(of parentID: UUID) -> [TabGroup] {
        groups.filter { $0.parentGroupID == parentID }
    }

    func parentGroup(of group: TabGroup) -> TabGroup? {
        group.parentGroupID.flatMap { pid in groups.first { $0.id == pid } }
    }

    func totalTabCount(in group: TabGroup) -> Int {
        group.tabs.count + childGroups(of: group.id).reduce(0) { $0 + $1.tabs.count }
    }

    func unreadNotificationCount(in group: TabGroup) -> Int {
        group.tabs.reduce(0) { $0 + $1.unreadNotifications }
            + childGroups(of: group.id).reduce(0) { total, child in
                total + child.tabs.reduce(0) { $0 + $1.unreadNotifications }
            }
    }

    var totalTabCount: Int {
        groups.reduce(0) { $0 + $1.tabs.count }
    }

    var navigableGroups: [TabGroup] {
        groups.filter { !$0.tabs.isEmpty }
    }

    func isGroupVisibleInSidebar(_ group: TabGroup) -> Bool {
        parentGroup(of: group)?.isCollapsed != true
    }

    func isGroupTabsExpandedInSidebar(_ group: TabGroup) -> Bool {
        !group.isCollapsed && isGroupVisibleInSidebar(group)
    }

    /// Clamps invalid parent references (self, orphan, cycle, depth > 1)
    /// to top-level and emits groups in contiguous pre-order: each
    /// top-level parent immediately followed by its children.
    static func canonicalizeGroups(_ raw: [TabGroup]) -> [TabGroup] {
        let rawParents: [UUID: UUID?] = Dictionary(
            raw.map { ($0.id, $0.parentGroupID) },
            uniquingKeysWith: { first, _ in first }
        )
        for group in raw {
            guard let pid = group.parentGroupID else { continue }
            guard pid != group.id,
                  let parentParent = rawParents[pid],
                  parentParent == nil else {
                group.parentGroupID = nil
                continue
            }
        }
        var result: [TabGroup] = []
        result.reserveCapacity(raw.count)
        let tops = raw.filter { $0.parentGroupID == nil }
        for parent in tops {
            result.append(parent)
            result.append(contentsOf: raw.filter { $0.parentGroupID == parent.id })
        }
        return result
    }

    init(
        id: UUID = UUID(),
        groups: [TabGroup] = [],
        activeGroupID: UUID? = nil,
        showSidebar: Bool = true,
        showCommandPalette: Bool = false,
        showComposeOverlay: Bool = false,
        sidebarWidth: CGFloat = SidebarLayout.defaultWidth
    ) {
        self.id = id
        self.groups = Self.canonicalizeGroups(groups)
        self.activeGroupID = activeGroupID
        self.showSidebar = showSidebar
        self.showCommandPalette = showCommandPalette
        self.showComposeOverlay = showComposeOverlay
        self.sidebarWidth = sidebarWidth

        if let aid = self.activeGroupID,
           let active = self.groups.first(where: { $0.id == aid }),
           active.tabs.isEmpty,
           let child = childGroups(of: aid).first(where: { !$0.tabs.isEmpty }) {
            self.activeGroupID = child.id
        }
    }

    convenience init(initialTab: Tab) {
        let group = TabGroup(name: "Group 1", tabs: [initialTab], activeTabID: initialTab.id)
        self.init(groups: [group], activeGroupID: group.id)
    }

    func addGroup(_ group: TabGroup) {
        if let pid = group.parentGroupID {
            if let parentIndex = groups.firstIndex(where: { $0.id == pid && $0.parentGroupID == nil }) {
                let lastChildIndex = groups.lastIndex(where: { $0.parentGroupID == pid }) ?? parentIndex
                groups.insert(group, at: lastChildIndex + 1)
            } else {
                group.parentGroupID = nil
                groups.append(group)
            }
        } else {
            groups.append(group)
        }
        if activeGroupID == nil || (activeGroup?.tabs.isEmpty == true && !group.tabs.isEmpty) {
            activeGroupID = group.id
        }
    }

    /// Computes the next default group name based on existing names.
    ///
    /// Extracts names strictly matching the pattern `"Group N"` (literal
    /// `"Group "` prefix followed by an integer) and returns `"Group (max + 1)"`.
    /// If no existing name matches, returns `"Group 1"`. Gaps are never filled.
    ///
    /// Loose matches such as `"Groupie 1"` (different prefix) or `"Group "`
    /// (prefix present but no integer suffix) are ignored.
    static func nextDefaultGroupName(existing: [String]) -> String {
        let prefix = "Group "
        let numbers: [Int] = existing.compactMap { name in
            guard name.hasPrefix(prefix) else { return nil }
            return Int(String(name.dropFirst(prefix.count)))
        }
        let next = (numbers.max() ?? 0) + 1
        return "Group \(next)"
    }

    @discardableResult
    func removeTab(id tabID: UUID, fromGroup groupID: UUID) -> TabRemoveResult {
        guard let groupIndex = groups.firstIndex(where: { $0.id == groupID }) else {
            return .windowShouldClose
        }

        let group = groups[groupIndex]
        group.removeTab(id: tabID)

        if let newActiveTab = group.activeTab {
            return .switchedTab(groupID: groupID, tabID: newActiveTab.id)
        }

        // Keep a parent container alive while it still has child groups.
        let children = childGroups(of: groupID)
        if !children.isEmpty {
            if activeGroupID == groupID {
                activeGroupID = children.first(where: { !$0.tabs.isEmpty })?.id
                    ?? navigableGroups.first?.id
            }
            if let ag = activeGroup, let tab = ag.activeTab {
                return .switchedGroup(groupID: ag.id, tabID: tab.id)
            }
            return .windowShouldClose
        }

        // Group is now empty (and has no children) -- remove it under
        // removeGroup's rule: the active group moves to a neighbour only if
        // the emptied group was active.
        return removeGroup(id: groupID)
    }

    @discardableResult
    func removeGroup(id: UUID) -> TabRemoveResult {
        guard var index = groups.firstIndex(where: { $0.id == id }) else {
            return .windowShouldClose
        }

        let removed = groups.remove(at: index)
        var needsActiveMigration = (activeGroupID == id)

        // Defensive: never leave orphaned children if a parent is removed directly.
        if removed.parentGroupID == nil {
            var cleaned: [TabGroup] = []
            cleaned.reserveCapacity(groups.count)
            for group in groups {
                if group.parentGroupID == id {
                    if !group.tabs.isEmpty {
                        group.parentGroupID = nil
                        cleaned.append(group)
                    } else if activeGroupID == group.id {
                        needsActiveMigration = true
                    }
                } else {
                    cleaned.append(group)
                }
            }
            groups = cleaned
        }

        // Cascade empty-parent cleanup when removing its last child.
        if let pid = removed.parentGroupID,
           let parentIndex = groups.firstIndex(where: { $0.id == pid }),
           groups[parentIndex].tabs.isEmpty,
           childGroups(of: pid).isEmpty {
            groups.remove(at: parentIndex)
            if parentIndex < index {
                index -= 1
            }
            if activeGroupID == pid {
                needsActiveMigration = true
            }
        }

        if groups.isEmpty {
            activeGroupID = nil
            return .windowShouldClose
        }

        if needsActiveMigration || activeGroup == nil || (activeGroup?.tabs.isEmpty == true && !navigableGroups.isEmpty) {
            let pivot = min(index, groups.count)
            let fallbackIndex = min(index, groups.count - 1)
            let newGroup = groups[pivot...].first(where: { !$0.tabs.isEmpty })
                ?? groups[..<pivot].last(where: { !$0.tabs.isEmpty })
                ?? groups[fallbackIndex]
            activeGroupID = newGroup.id

            if let tab = newGroup.activeTab {
                return .switchedGroup(groupID: newGroup.id, tabID: tab.id)
            }
            return .windowShouldClose
        }

        // Removed a non-active group -- return current state
        if let ag = activeGroup, let tab = ag.activeTab {
            return .switchedGroup(groupID: ag.id, tabID: tab.id)
        }
        return .windowShouldClose
    }

    // MARK: - Moving Groups and Tabs

    /// Moves `groupID` to `toIndex` among its siblings (top-level groups
    /// move with all their children as one block; child groups reorder
    /// within their parent).
    func moveGroup(id groupID: UUID, toSiblingIndex toIndex: Int) {
        guard let group = groups.first(where: { $0.id == groupID }) else { return }
        if let pid = group.parentGroupID {
            var siblings = childGroups(of: pid)
            guard let fromIndex = siblings.firstIndex(where: { $0.id == groupID }),
                  siblings.indices.contains(toIndex),
                  fromIndex != toIndex else { return }
            let moved = siblings.remove(at: fromIndex)
            siblings.insert(moved, at: toIndex)
            var rebuilt: [TabGroup] = []
            rebuilt.reserveCapacity(groups.count)
            for item in groups {
                if item.parentGroupID == pid { continue }
                rebuilt.append(item)
                if item.id == pid {
                    rebuilt.append(contentsOf: siblings)
                }
            }
            groups = rebuilt
        } else {
            var tops = topLevelGroups
            guard let fromIndex = tops.firstIndex(where: { $0.id == groupID }),
                  tops.indices.contains(toIndex),
                  fromIndex != toIndex else { return }
            let moved = tops.remove(at: fromIndex)
            tops.insert(moved, at: toIndex)
            groups = tops.flatMap { [$0] + childGroups(of: $0.id) }
        }
    }

    /// Moves the top-level group at `fromIndex` so it ends up at `toIndex`
    /// (its final position among top-level groups, carrying its children
    /// with it). A no-op if either index is out of range or they are equal.
    /// `activeGroupID` is ID-based, so the selection follows the group
    /// without being touched.
    func moveGroup(fromIndex: Int, toIndex: Int) {
        let tops = topLevelGroups
        guard fromIndex != toIndex,
              tops.indices.contains(fromIndex),
              tops.indices.contains(toIndex) else { return }

        moveGroup(id: tops[fromIndex].id, toSiblingIndex: toIndex)
    }

    /// Moves the tab `tabID` into the group `destGroupID` at `index`
    /// (clamped by `TabGroup.insertTab(_:at:)`). Returns `false`, changing
    /// nothing, if the tab or the destination is unknown or the tab is
    /// already in that group.
    ///
    /// The displayed tab (active tab of the active group) stays displayed:
    /// the destination becomes the active group with it selected. Any other
    /// tab moves without changing either group's selection. A source group
    /// left empty is removed (unless it still owns child groups); removing
    /// the last child of a 0-direct-tab parent cascades to remove that parent.
    @discardableResult
    func moveTab(id tabID: UUID, toGroup destGroupID: UUID, at index: Int) -> Bool {
        guard let (tab, source) = groups.tabAndGroup(tabID: tabID),
              let dest = groups.first(where: { $0.id == destGroupID }),
              source.id != dest.id else { return false }

        let wasDisplayed = source.id == activeGroupID && source.activeTabID == tabID
        source.removeTab(id: tabID)
        dest.insertTab(tab, at: index)
        if wasDisplayed {
            dest.activeTabID = tabID
            activeGroupID = dest.id
        }
        if source.tabs.isEmpty {
            let children = childGroups(of: source.id)
            if children.isEmpty {
                removeGroup(id: source.id)
            } else if activeGroupID == source.id {
                activeGroupID = children.first(where: { !$0.tabs.isEmpty })?.id ?? dest.id
            }
        }
        return true
    }

    // MARK: - Git Sections

    /// The Changes state of the section identified by `repoID`.
    /// `applyGitSections` keeps one entry per displayed section, so every
    /// section in `gitRepoSections` finds its own.
    func gitChanges(for repoID: String) -> GitRepoChanges {
        gitRepoChanges[repoID] ?? GitRepoChanges()
    }

    /// Installs `sections` as the displayed order. Repo IDs that survive
    /// keep their loaded data and expansion state, IDs that appear start at
    /// `.notLoaded`, and every trace of an ID that vanished is dropped,
    /// including the active selection when it pointed at that ID.
    func applyGitSections(_ sections: [GitRepoDescriptor]) {
        let liveIDs = Set(sections.map(\.id))

        var changes: [String: GitRepoChanges] = [:]
        changes.reserveCapacity(sections.count)
        for section in sections {
            changes[section.id] = gitRepoChanges[section.id] ?? GitRepoChanges()
        }

        gitRepoSections = sections
        gitRepoChanges = changes
        gitExpandedRepoIDs.formIntersection(liveIDs)
        gitRefSelections = gitRefSelections.filter { liveIDs.contains($0.key) }
        if let activeID = gitActiveRepoID, !liveIDs.contains(activeID) {
            gitActiveRepoID = nil
        }
    }

    // MARK: - Tab Navigation

    func nextTab() {
        guard let group = activeGroup,
              let currentID = group.activeTabID,
              let currentIndex = group.tabs.firstIndex(where: { $0.id == currentID }),
              group.tabs.count > 1 else { return }

        let nextIndex = (currentIndex + 1) % group.tabs.count
        group.activeTabID = group.tabs[nextIndex].id
    }

    func previousTab() {
        guard let group = activeGroup,
              let currentID = group.activeTabID,
              let currentIndex = group.tabs.firstIndex(where: { $0.id == currentID }),
              group.tabs.count > 1 else { return }

        let prevIndex = (currentIndex - 1 + group.tabs.count) % group.tabs.count
        group.activeTabID = group.tabs[prevIndex].id
    }

    func selectTab(at index: Int) {
        guard let group = activeGroup,
              index >= 0, index < group.tabs.count else { return }
        group.activeTabID = group.tabs[index].id
    }

    // MARK: - Group Navigation

    func nextGroup() {
        let nav = navigableGroups
        guard let currentID = activeGroupID,
              let currentIndex = nav.firstIndex(where: { $0.id == currentID }),
              nav.count > 1 else { return }

        let nextIndex = (currentIndex + 1) % nav.count
        activeGroupID = nav[nextIndex].id
    }

    func previousGroup() {
        let nav = navigableGroups
        guard let currentID = activeGroupID,
              let currentIndex = nav.firstIndex(where: { $0.id == currentID }),
              nav.count > 1 else { return }

        let prevIndex = (currentIndex - 1 + nav.count) % nav.count
        activeGroupID = nav[prevIndex].id
    }
}
