// SidebarContentView.swift
// Calyx
//
// SwiftUI sidebar showing tab groups and their tabs.

import SwiftUI
import AppKit

struct SidebarContentView: View {
    let groups: [TabGroup]
    let activeGroupID: UUID?
    let activeTabID: UUID?
    @Binding var sidebarMode: SidebarMode
    var gitSidebarState = GitSidebarViewState()
    var onGroupSelected: ((UUID) -> Void)?
    var onTabSelected: ((UUID) -> Void)?
    var onNewGroup: (() -> Void)?
    var onCloseTab: ((UUID) -> Void)?
    /// Promotes a preview diff tab to permanent (issue #51).
    var onKeepTabOpen: ((UUID) -> Void)?
    var onCloseOtherTabs: ((UUID) -> Void)?
    var onCloseTabsToTheRight: ((UUID) -> Void)?
    var onShowAllTabs: (() -> Void)?
    var onGroupRenamed: (() -> Void)?
    var onTabRenamed: (() -> Void)?
    var onCollapseToggled: (() -> Void)?
    var onCloseAllTabsInGroup: ((UUID) -> Void)?
    var onCloseOtherGroups: ((UUID) -> Void)?
    var onCloseGroupsBelow: ((UUID) -> Void)?
    var onGroupColorChanged: (() -> Void)?
    var paneLayoutStyle: PaneLayoutStyle = .lines
    var paneCardPalette: PaneCardPalette = .initial
    var onWorkingFileSelected: ((String, GitFileEntry) -> Void)?
    var onCommitFileSelected: ((String, CommitFileEntry) -> Void)?
    /// Double-click in the Changes list: open the diff as a permanent tab.
    var onWorkingFileOpenPinned: ((String, GitFileEntry) -> Void)?
    var onCommitFileOpenPinned: ((String, CommitFileEntry) -> Void)?
    var onRefreshGitStatus: (() -> Void)?
    var onLoadMoreCommits: ((String) -> Void)?
    var onExpandCommit: ((String, String) -> Void)?
    var onToggleGitRepoSection: ((String) -> Void)?
    var onNewWorktreeTask: (() -> Void)?
    /// `repoID` is the task worktree's root path.
    var onMergeWorktreeTask: ((String) -> Void)?
    var onDiscardWorktreeTask: ((String) -> Void)?
    var onRetryGitRepoSection: ((String) -> Void)?
    var onSelectRefFilter: ((String, GitRefSelection) -> Void)?
    var onMoveTab: ((UUID, Int, Int) -> Void)?
    var onMoveTabToGroup: ((UUID, UUID, Int) -> Void)?
    var onMoveGroup: ((UUID, Int) -> Void)?
    var paneTitle: (UUID) -> String?
    var paneCwd: (UUID) -> String?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.controlActiveState) private var controlActiveState
    @Namespace private var togglePillNS
    @State private var dragState = SidebarDragState()

    /// The order and membership a drag's frozen layout depends on.
    private struct GroupStructure: Equatable {
        let id: UUID
        let tabIDs: [UUID]
        let isCollapsed: Bool
    }

    private var groupStructure: [GroupStructure] {
        groups.map { GroupStructure(id: $0.id, tabIDs: $0.tabs.map(\.id), isCollapsed: $0.isCollapsed) }
    }

    private func currentLayout() -> SidebarLayoutSnapshot? {
        SidebarLayoutSnapshot(
            groups: groups,
            tabFrames: dragState.measuredTabFrames,
            headerFrames: dragState.measuredHeaderFrames
        )
    }

    @ViewBuilder
    private var togglePill: some View {
        if reduceTransparency {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.gray.opacity(0.18))
        } else {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                }
        }
    }

    static let trailingContentInset: CGFloat = 12
    static let modeChipFontSize: CGFloat = 12
    static let modeChipVerticalPadding: CGFloat = 6
    static let modeRowTopPadding: CGFloat = 8

    static var modeChipHeight: CGFloat {
        let font = NSFont.systemFont(ofSize: modeChipFontSize, weight: .medium)
        return ceil(font.ascender - font.descender + font.leading) + modeChipVerticalPadding * 2
    }

    static var modeChipCenterY: CGFloat { modeRowTopPadding + modeChipHeight / 2 }
    private static let linesContentTopPadding: CGFloat = 10
    private static let cardsChangesTopPadding: CGFloat = 1

    private var modeRowInsets: (leading: CGFloat, trailing: CGFloat) {
        guard let card = PaneLayoutGeometry.sidebarCardInsets(style: paneLayoutStyle) else {
            return (Self.trailingContentInset, Self.trailingContentInset)
        }
        return (card.left, card.right)
    }

    private var changesTopPadding: CGFloat {
        switch paneLayoutStyle {
        case .lines:
            return Self.linesContentTopPadding
        case .cards:
            return Self.cardsChangesTopPadding
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        sidebarMode = .tabs
                    }
                } label: {
                    Text("Tabs")
                        .font(.system(size: Self.modeChipFontSize, weight: .medium, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 8)
                        .padding(.vertical, Self.modeChipVerticalPadding)
                        .background {
                            if sidebarMode == .tabs {
                                Color.clear
                                    .overlay { togglePill }
                                    .matchedGeometryEffect(id: "togglePill", in: togglePillNS)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Tabs")
                .accessibilityAddTraits(sidebarMode == .tabs ? [.isSelected] : [])

                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        sidebarMode = .changes
                    }
                } label: {
                    Text("Changes")
                        .font(.system(size: Self.modeChipFontSize, weight: .medium, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 8)
                        .padding(.vertical, Self.modeChipVerticalPadding)
                        .background {
                            if sidebarMode == .changes {
                                Color.clear
                                    .overlay { togglePill }
                                    .matchedGeometryEffect(id: "togglePill", in: togglePillNS)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Changes")
                .accessibilityAddTraits(sidebarMode == .changes ? [.isSelected] : [])

                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        sidebarMode = .agents
                    }
                } label: {
                    Text("Agents")
                        .font(.system(size: Self.modeChipFontSize, weight: .medium, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 8)
                        .padding(.vertical, Self.modeChipVerticalPadding)
                        .background {
                            if sidebarMode == .agents {
                                Color.clear
                                    .overlay { togglePill }
                                    .matchedGeometryEffect(id: "togglePill", in: togglePillNS)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Agents")
                .accessibilityAddTraits(sidebarMode == .agents ? [.isSelected] : [])
                .accessibilityIdentifier(AccessibilityID.Sidebar.agentModeButton)
            }
            .padding(.leading, modeRowInsets.leading)
            .padding(.trailing, modeRowInsets.trailing)
            .padding(.top, Self.modeRowTopPadding)
            .opacity(GlassTheme.isInactiveWindowChrome(controlActiveState) ? 0.5 : 1.0)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Sidebar mode")
            .accessibilityValue({
                switch sidebarMode {
                case .tabs: return "Tabs"
                case .changes: return "Changes"
                case .agents: return "Agents"
                }
            }())
            .accessibilityIdentifier(AccessibilityID.Git.modeToggle)
            .modifier(SidebarModeRowFrameModifier(style: paneLayoutStyle))

            VStack(spacing: 0) {
                switch sidebarMode {
                case .tabs:
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(groups.enumerated()), id: \.element.id) { groupIndex, group in
                                GroupSectionView(
                                    group: group,
                                    isActiveGroup: group.id == activeGroupID,
                                    activeTabID: activeTabID,
                                    reduceTransparency: reduceTransparency,
                                    groupIndex: groupIndex,
                                    groupCount: groups.count,
                                    onGroupSelected: onGroupSelected,
                                    onTabSelected: onTabSelected,
                                    onCloseTab: onCloseTab,
                                    onKeepTabOpen: onKeepTabOpen,
                                    onCloseOtherTabs: onCloseOtherTabs,
                                    onCloseTabsToTheRight: onCloseTabsToTheRight,
                                    onShowAllTabs: onShowAllTabs,
                                    onGroupRenamed: onGroupRenamed,
                                    onTabRenamed: onTabRenamed,
                                    onCollapseToggled: onCollapseToggled,
                                    onCloseAllTabsInGroup: onCloseAllTabsInGroup,
                                    onCloseOtherGroups: onCloseOtherGroups,
                                    onCloseGroupsBelow: onCloseGroupsBelow,
                                    onGroupColorChanged: onGroupColorChanged,
                                    onMoveTab: onMoveTab,
                                    onMoveTabToGroup: onMoveTabToGroup,
                                    onMoveGroup: onMoveGroup,
                                    dragState: dragState,
                                    currentLayout: currentLayout
                                )
                                .modifier(SidebarGroupDragLiftModifier(
                                    dragState: dragState,
                                    groupID: group.id,
                                    tabIDs: group.tabs.map(\.id)
                                ))
                            }
                        }
                        .coordinateSpace(.named(SidebarDragState.coordinateSpaceName))
                        .onPreferenceChange(SidebarTabFramePreferenceKey.self) { frames in
                            dragState.measuredTabFrames = frames
                        }
                        .onPreferenceChange(SidebarGroupHeaderFramePreferenceKey.self) { frames in
                            dragState.measuredHeaderFrames = frames
                        }
                        .overlay(alignment: .topLeading) {
                            SidebarDropIndicatorView(dragState: dragState)
                                .allowsHitTesting(false)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                    }
                    .padding(.top, 10)
                    .onChange(of: groupStructure) { _, _ in
                        dragState.reset()
                    }

                    Rectangle()
                        .fill(Color.white.opacity(reduceTransparency ? 0.14 : 0.10))
                        .frame(height: 1)
                        .padding(.horizontal, 8)

                    Button(action: { onNewGroup?() }) {
                        Label("New Group", systemImage: "folder.badge.plus")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                    }
                    .modifier(GlassButtonModifier(reduceTransparency: reduceTransparency))
                    .padding(.horizontal, Self.trailingContentInset)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier(AccessibilityID.Sidebar.newGroupButton)

                case .changes:
                    GitChangesView(
                        state: gitSidebarState,
                        onWorkingFileSelected: onWorkingFileSelected,
                        onCommitFileSelected: onCommitFileSelected,
                        onWorkingFileOpenPinned: onWorkingFileOpenPinned,
                        onCommitFileOpenPinned: onCommitFileOpenPinned,
                        onRefresh: onRefreshGitStatus,
                        onLoadMore: onLoadMoreCommits,
                        onExpandCommit: onExpandCommit,
                        onToggleRepoSection: onToggleGitRepoSection,
                        onNewWorktreeTask: onNewWorktreeTask,
                        onMergeWorktreeTask: onMergeWorktreeTask,
                        onDiscardWorktreeTask: onDiscardWorktreeTask,
                        onRetryRepoSection: onRetryGitRepoSection,
                        onSelectRefFilter: onSelectRefFilter
                    )
                    .padding(.top, changesTopPadding)

                case .agents:
                    AgentStatusView(paneTitle: paneTitle, paneCwd: paneCwd)
                        .padding(.top, 10)
                }
            }
            .modifier(SidebarCardModifier(style: paneLayoutStyle, palette: paneCardPalette))
        }
        .frame(minWidth: SidebarLayout.minWidth)
        .modifier(SidebarBackgroundModifier(reduceTransparency: reduceTransparency))
        .accessibilityIdentifier(AccessibilityID.Sidebar.container)
    }
}

private struct SidebarModeRowFrameModifier: ViewModifier {
    let style: PaneLayoutStyle

    func body(content: Content) -> some View {
        switch style {
        case .lines:
            content
        case .cards:
            content.frame(height: PaneLayoutGeometry.sidebarModeRowHeight, alignment: .top)
        }
    }
}

private struct SidebarCardModifier: ViewModifier {
    let style: PaneLayoutStyle
    let palette: PaneCardPalette

    func body(content: Content) -> some View {
        if let insets = PaneLayoutGeometry.sidebarCardInsets(style: style) {
            content
                .clipShape(RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                        .strokeBorder(Color(nsColor: palette.border), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .padding(EdgeInsets(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right))
        } else {
            content
        }
    }
}

private struct GlassButtonModifier: ViewModifier {
    let reduceTransparency: Bool
    @Environment(\.controlActiveState) private var controlActiveState

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.buttonStyle(.plain)
        } else {
            content
                .buttonStyle(.plain)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.black.opacity(0.2))
                )
                .opacity(GlassTheme.isInactiveWindowChrome(controlActiveState) ? 0.5 : 1.0)
        }
    }
}

private struct SidebarBackgroundModifier: ViewModifier {
    let reduceTransparency: Bool
    @AppStorage("terminalGlassOpacity") private var glassOpacity = 0.7
    @AppStorage("themeColorPreset") private var themePreset = "original"
    @AppStorage("themeColorCustomHex") private var customHex = "#050D1C"
    @State private var ghosttyProvider = GhosttyThemeProvider.shared

    private var themeColor: NSColor {
        ThemeColorPreset.resolve(
            preset: themePreset,
            customHex: customHex,
            ghosttyBackground: ghosttyProvider.ghosttyBackground
        )
    }

    private var chromeScheme: ColorScheme {
        let tint = reduceTransparency ? GlassTheme.reducedTransparencyFill(for: themeColor) : GlassTheme.chromeTint(for: themeColor, glassOpacity: glassOpacity)
        return ColorLuminance.prefersDarkText(for: tint) ? .light : .dark
    }

    func body(content: Content) -> some View {
        content
            .environment(\.colorScheme, chromeScheme)
            .foregroundStyle(themePreset == "ghostty"
                ? AnyShapeStyle(Color(nsColor: ghosttyProvider.ghosttyForeground))
                : AnyShapeStyle(.primary))
    }
}

private struct GroupSectionView: View {
    let group: TabGroup
    let isActiveGroup: Bool
    let activeTabID: UUID?
    let reduceTransparency: Bool
    let groupIndex: Int
    let groupCount: Int
    var onGroupSelected: ((UUID) -> Void)?
    var onTabSelected: ((UUID) -> Void)?
    var onCloseTab: ((UUID) -> Void)?
    /// Promotes a preview diff tab to permanent (issue #51).
    var onKeepTabOpen: ((UUID) -> Void)?
    var onCloseOtherTabs: ((UUID) -> Void)?
    var onCloseTabsToTheRight: ((UUID) -> Void)?
    var onShowAllTabs: (() -> Void)?
    var onGroupRenamed: (() -> Void)?
    var onTabRenamed: (() -> Void)?
    var onCollapseToggled: (() -> Void)?
    var onCloseAllTabsInGroup: ((UUID) -> Void)?
    var onCloseOtherGroups: ((UUID) -> Void)?
    var onCloseGroupsBelow: ((UUID) -> Void)?
    var onGroupColorChanged: (() -> Void)?
    var onMoveTab: ((UUID, Int, Int) -> Void)?
    var onMoveTabToGroup: ((UUID, UUID, Int) -> Void)?
    var onMoveGroup: ((UUID, Int) -> Void)?
    let dragState: SidebarDragState
    let currentLayout: () -> SidebarLayoutSnapshot?

    @State private var isEditing = false
    @State private var isHoveringHeader = false

    /// Whether a row can be dropped elsewhere in this group: there is
    /// another slot and the move is wired.
    private var canDropTabWithinGroup: Bool {
        group.tabs.count > 1 && onMoveTab != nil
    }

    /// Whether a row can be dropped into another group: one exists and the
    /// move is wired.
    private var canDropTabAcrossGroups: Bool {
        groupCount > 1 && onMoveTabToGroup != nil
    }

    /// A row can be dragged when either route is open. The drag state is
    /// handed the same two flags, so it never resolves a target on a route
    /// that would then do nothing on drop.
    private var canDragTab: Bool {
        canDropTabWithinGroup || canDropTabAcrossGroups
    }

    private var canDragGroup: Bool {
        groupCount > 1 && onMoveGroup != nil
    }

    /// Ends the drag and performs its move. The model is mutated only here,
    /// never mid-drag: a moved row's NSView would be re-created under
    /// another `ForEach`, losing AppKit's mouse capture so the mouseUp
    /// that ends the drag would never arrive.
    private func endDrag() {
        let outcome = withAnimation(.easeOut(duration: 0.15)) {
            dragState.endDrag()
        }
        switch outcome {
        case .moveTabWithinGroup(let groupID, let fromIndex, let toIndex):
            onMoveTab?(groupID, fromIndex, toIndex)
        case .moveTabToGroup(let tabID, let groupID, let index):
            onMoveTabToGroup?(tabID, groupID, index)
        case .moveGroup(let groupID, let toIndex):
            onMoveGroup?(groupID, toIndex)
        case nil:
            break
        }
    }

    /// Resets a drag whose row or header left the window before its mouseUp
    /// (see "Cancel path" in `TabClickRecognizer.swift`). Nothing is moved;
    /// the dragged view springs back as at the end of a drag.
    private func cancelDrag() {
        withAnimation(.easeOut(duration: 0.15)) {
            dragState.reset()
        }
    }

    private func toggleCollapse() {
        withAnimation(.easeInOut(duration: 0.15)) {
            group.isCollapsed.toggle()
        }
        onCollapseToggled?()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Group header. One `TabClickContainer` hosts both the editing
            // and non-editing content (mirroring `TabRowItemView` below),
            // so the header's context menu, accessibility identity and
            // hover tracking stay live while renaming, not just while
            // idle. A right-click outside the live editor is committed
            // first through `InlineTextField`'s own click monitor
            // (installed 0.3s after the editor opens), and the group menu
            // then opens on the already-committed header. In the brief
            // window before that monitor exists, the menu opens over the
            // live editor instead: Rename is then a no-op (`isEditing` is
            // already true), matching the tab-row precedent in
            // `TabClickRecognizer.swift`'s header comment.
            //
            // Both trailing glyphs (close-all, collapse chevron) are
            // visual-only images, hit-tested by this `TabClickContainer`
            // in AppKit via `trailingActions`, not by SwiftUI Buttons: a
            // plain click on the chevron toggles collapse, a plain click
            // on the close-all glyph (while hovering) closes the group,
            // and a Ctrl+click or right-click on either opens the group
            // menu instead of running the glyph's action. Each glyph also
            // carries an accessibility action that mirrors its trailing
            // rect's action, so VoiceOver can activate it directly.
            TabClickContainer(
                isEnabled: !isEditing,
                onSingleClick: { onGroupSelected?(group.id) },
                onDoubleClick: { isEditing = true },
                trailingActions: isEditing ? [] : [
                    TrailingAction(insetFromTrailing: 34, size: 20, isEnabled: isHoveringHeader) {
                        onCloseAllTabsInGroup?(group.id)
                    },
                    TrailingAction(insetFromTrailing: 14, size: 20, isEnabled: true) {
                        toggleCollapse()
                    },
                ],
                onDragChanged: { translation in
                    guard canDragGroup else { return }
                    dragState.updateGroupDrag(
                        groupID: group.id,
                        translation: translation.height,
                        currentLayout: currentLayout
                    )
                },
                onDragEnded: { endDrag() },
                onDragCancelled: { cancelDrag() },
                contextMenu: {
                    GroupContextMenu.make(
                        groupIndex: groupIndex,
                        groupCount: groupCount,
                        currentColor: group.color,
                        actions: .init(
                            close: { onCloseAllTabsInGroup?(group.id) },
                            closeOthers: { onCloseOtherGroups?(group.id) },
                            closeBelow: { onCloseGroupsBelow?(group.id) },
                            rename: { isEditing = true },
                            setColor: { color in
                                guard group.color != color else { return }
                                group.color = color
                                onGroupColorChanged?()
                            }
                        )
                    )
                }
            ) {
                HStack(spacing: 0) {
                    // Left: group name area (visual content only; click
                    // handled by surrounding TabClickContainer)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(subduedDotColor(group.color.nsColor))
                            .frame(width: 6, height: 6)
                            .opacity(isActiveGroup ? 1.0 : 0.5)
                        if isEditing {
                            InlineTextField(
                                initialText: group.name,
                                accessibilityID: AccessibilityID.Sidebar.groupNameTextField(group.id),
                                fontSize: 12,
                                fontWeight: .semibold,
                                onCommit: { text in
                                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !trimmed.isEmpty {
                                        group.name = trimmed
                                    }
                                    isEditing = false
                                    onGroupRenamed?()
                                },
                                onCancel: {
                                    isEditing = false
                                }
                            )
                            Spacer()
                        } else {
                            Text(group.name)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .tracking(0.4)
                                .lineLimit(1)
                            Spacer()
                            Text("\(group.tabs.count)")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())

                    if !isEditing {
                        // Visual-only close-all icon (shown on hover). No
                        // `Button`, no `.onTapGesture`. Hit detection is
                        // done in `ClickContainerNSView.mouseDown` against
                        // the same 20x20 rect inset 34pt from the trailing
                        // edge.
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .opacity(isHoveringHeader ? 1 : 0)
                            .frame(width: 20, height: 20)
                            .closeButtonHoverHighlight(size: 20, isVisible: isHoveringHeader, hoverOpacity: 0.08)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier(AccessibilityID.Sidebar.groupCloseAllButton(group.id))
                            .accessibilityLabel("Close Group")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { onCloseAllTabsInGroup?(group.id) }

                        // Visual-only collapse chevron. Hit detection is
                        // done in `ClickContainerNSView.mouseDown` against
                        // the same 20x20 rect inset 14pt from the trailing
                        // edge.
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(group.isCollapsed ? .zero : .degrees(90))
                            .frame(width: 20, height: 20)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier(AccessibilityID.Sidebar.groupCollapseButton(group.id))
                            .accessibilityLabel(group.isCollapsed ? "Expand Group" : "Collapse Group")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { toggleCollapse() }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .modifier(GroupHeaderBackgroundModifier(
                    isActiveGroup: isActiveGroup,
                    reduceTransparency: reduceTransparency
                ))
            }
            .background(
                GeometryReader { geo in
                    Color.clear.preference(
                        key: SidebarGroupHeaderFramePreferenceKey.self,
                        value: [group.id: geo.frame(in: .named(SidebarDragState.coordinateSpaceName))]
                    )
                }
            )
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AccessibilityID.Sidebar.group(group.id))
            // The group-name `Text` lives inside the header's
            // `TabClickContainer` `NSHostingView` and is otherwise
            // invisible to XCUITest / assistive tech (the `.contain`
            // container does not surface hosted children). Carry the
            // name explicitly so the group announces itself and
            // name-based lookups (e.g. after a rename) resolve it.
            .accessibilityLabel(group.name)
            .onAssumeInsideHover($isHoveringHeader)

            // Tabs in this group (only show if not collapsed)
            if !group.isCollapsed {
                VStack(spacing: 0) {
                    ForEach(Array(group.tabs.enumerated()), id: \.element.id) { index, tab in
                        TabRowItemView(
                            tab: tab,
                            isActive: tab.id == activeTabID && isActiveGroup,
                            tabIndex: index,
                            tabCount: group.tabs.count,
                            onSelected: { onTabSelected?(tab.id) },
                            onClose: { onCloseTab?(tab.id) },
                            onKeepOpen: { onKeepTabOpen?(tab.id) },
                            onCloseOtherTabs: { onCloseOtherTabs?(tab.id) },
                            onCloseTabsToTheRight: { onCloseTabsToTheRight?(tab.id) },
                            onShowAllTabs: onShowAllTabs,
                            onTabRenamed: onTabRenamed,
                            onDragChanged: { translation in
                                // Tab drag: equivalent to the former
                                // SwiftUI `DragGesture.onChanged`, but
                                // driven by `ClickContainerNSView` so no
                                // `PlatformGroupContainer` compositing
                                // layer is created on top of the row.
                                guard canDragTab else { return }
                                dragState.updateTabDrag(
                                    tabID: tab.id,
                                    translation: translation.height,
                                    allowsWithinGroup: canDropTabWithinGroup,
                                    allowsCrossGroup: canDropTabAcrossGroups,
                                    currentLayout: currentLayout
                                )
                            },
                            onDragEnded: { endDrag() },
                            onDragCancelled: { cancelDrag() }
                        )
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(
                                    key: SidebarTabFramePreferenceKey.self,
                                    value: [tab.id: geo.frame(in: .named(SidebarDragState.coordinateSpaceName))]
                                )
                            }
                        )
                        .offset(y: dragState.item == .tab(tab.id) ? dragState.dragOffset : 0)
                        .zIndex(dragState.item == .tab(tab.id) ? 1 : 0)
                        .scaleEffect(dragState.item == .tab(tab.id) ? 1.03 : 1.0)
                        .shadow(color: .black.opacity(dragState.item == .tab(tab.id) ? 0.15 : 0), radius: 8)
                        // NOTE: `.gesture(tabDragGesture(...))` was removed
                        // here. Drag tracking now happens inside
                        // `ClickContainerNSView` via `mouseDragged` /
                        // `mouseUp` to avoid a `PlatformGroupContainer`
                        // compositing layer that would intercept clicks.
                        .accessibilityValue(AccessibilityID.Sidebar.tabAtIndex(group.id, index))
                    }
                }
            }
        }
        .padding(.bottom, 4)
    }

    private func subduedDotColor(_ nsColor: NSColor) -> Color {
        let converted = nsColor.usingColorSpace(.sRGB) ?? nsColor
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        converted.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Color(hue: Double(h), saturation: Double(s * 0.7), brightness: Double(b * 0.9), opacity: Double(a))
    }
}

/// Applies a group section's drag offset and z-order. Reading the drag
/// state here (not in `SidebarContentView.body`) scopes the per-tick
/// invalidation to this modifier. The modifiers are always applied with
/// conditional values, never conditionally, so the section (and the
/// `TabClickContainer`s inside it) keeps its identity mid-drag.
private struct SidebarGroupDragLiftModifier: ViewModifier {
    let dragState: SidebarDragState
    let groupID: UUID
    let tabIDs: [UUID]

    /// Whether this group is, or contains, the item being dragged.
    private var isDraggingInGroup: Bool {
        switch dragState.item {
        case .group(let id): id == groupID
        case .tab(let id): tabIDs.contains(id)
        case nil: false
        }
    }

    func body(content: Content) -> some View {
        content
            .offset(y: dragState.item == .group(groupID) ? dragState.dragOffset : 0)
            // Lifts the dragged group, or the group of the dragged row,
            // above its siblings so the moving view is not drawn under a
            // later group.
            .zIndex(isDraggingInGroup ? 1 : 0)
    }
}

/// Draws a `SidebarDropIndicator` at its content-space frame.
/// Reads `dropIndicator` in its own body so a drag tick re-renders only
/// the indicator, not the sidebar that hosts it.
private struct SidebarDropIndicatorView: View {
    let dragState: SidebarDragState

    var body: some View {
        switch dragState.dropIndicator {
        case .line(let frame):
            RoundedRectangle(cornerRadius: 1)
                .fill(Color.accentColor.opacity(0.8))
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
        case .header(let frame):
            // Same shape as `GroupHeaderBackgroundModifier`'s background.
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.8), lineWidth: 2)
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
        case nil:
            EmptyView()
        }
    }
}

private struct GroupHeaderBackgroundModifier: ViewModifier {
    let isActiveGroup: Bool
    let reduceTransparency: Bool
    @Environment(\.controlActiveState) private var controlActiveState

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.gray.opacity(isActiveGroup ? 0.18 : 0.05))
            )
        } else if isActiveGroup {
            content
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .opacity(GlassTheme.isInactiveWindowChrome(controlActiveState) ? 0.5 : 1.0)
        } else {
            content
                .opacity(GlassTheme.isInactiveWindowChrome(controlActiveState) ? 0.5 : 1.0)
        }
    }
}

private struct TabRowItemView: View {
    let tab: Tab
    let isActive: Bool
    let tabIndex: Int
    let tabCount: Int
    var onSelected: (() -> Void)?
    var onClose: (() -> Void)?
    var onKeepOpen: (() -> Void)?
    var onCloseOtherTabs: (() -> Void)?
    var onCloseTabsToTheRight: (() -> Void)?
    var onShowAllTabs: (() -> Void)?
    var onTabRenamed: (() -> Void)?
    var onDragChanged: ((CGSize) -> Void)?
    var onDragEnded: (() -> Void)?
    var onDragCancelled: (() -> Void)?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isEditing = false
    @State private var isHovering = false

    private var tabIcon: String {
        switch tab.content {
        case .terminal: "terminal"
        case .browser: "globe"
        case .diff: "doc.text"
        }
    }

    private var visibleTitle: String {
        tab.displayTitle
    }

    var body: some View {
        let displayText = visibleTitle.isEmpty ? fallbackTitle : visibleTitle
        let closeIsActive = (isHovering || isActive) && !isEditing

        // CLOSE BUTTON (geometry-only, no SwiftUI Button):
        // The close button is rendered as a visual-only
        // `Image(systemName: "xmark")` inside the HStack. Click hit
        // detection happens entirely in `ClickContainerNSView.mouseDown`
        // by computing a 16x16 right-aligned rect inset 14pt from the
        // trailing edge and matching it against the press location.
        // When `closeButtonEnabled` is true and the press lands inside
        // that rect, `onClose` fires directly. See the matching comment
        // in `TabItemButton` for the full rationale.
        TabClickContainer(
            isEnabled: !isEditing,
            onSingleClick: {
                onSelected?()
            },
            onDoubleClick: {
                // A preview diff tab's double-click means "keep it" (see
                // `TabItemButton`); every other tab keeps inline rename.
                if tab.isPreview {
                    onKeepOpen?()
                } else {
                    isEditing = true
                }
            },
            onClose: {
                onClose?()
            },
            closeButtonEnabled: closeIsActive,
            closeButtonInsetFromTrailing: 14,
            closeButtonSize: 16,
            onDragChanged: { translation in
                onDragChanged?(translation)
            },
            onDragEnded: {
                onDragEnded?()
            },
            onDragCancelled: {
                onDragCancelled?()
            },
            contextMenu: {
                TabContextMenu.make(
                    tabIndex: tabIndex,
                    tabCount: tabCount,
                    actions: .init(
                        close: { onClose?() },
                        closeOthers: { onCloseOtherTabs?() },
                        closeToTheRight: { onCloseTabsToTheRight?() },
                        showAllTabs: { onShowAllTabs?() },
                        rename: { isEditing = true },
                        keepOpen: tab.isPreview ? { onKeepOpen?() } : nil
                    )
                )
            }
        ) {
            HStack(spacing: 4) {
                Image(systemName: tabIcon)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if isEditing {
                    InlineTextField(
                        initialText: displayText,
                        accessibilityID: AccessibilityID.Sidebar.tabNameTextField(tab.id),
                        fontSize: 12.5,
                        fontWeight: .semibold,
                        onCommit: { text in
                            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            tab.titleOverride = trimmed.isEmpty ? nil : trimmed
                            isEditing = false
                            tab.renameRequest = nil
                            onTabRenamed?()
                        },
                        onCancel: {
                            isEditing = false
                            tab.renameRequest = nil
                        }
                    )
                } else {
                    Text(displayText)
                        .lineLimit(1)
                        // SF Rounded has no italic face, so a preview tab uses SF Pro (.default) for the italic to render.
                        .font(.system(size: 12.5, weight: isActive ? .semibold : .medium, design: tab.isPreview ? .default : .rounded))
                        // Italic marks the reusable preview diff tab.
                        .italic(tab.isPreview)
                }
                Spacer()
                MCPAppActivityDot(tabID: tab.id)
                if tab.unreadNotifications > 0 {
                    UnreadCountBadge(count: tab.unreadNotifications)
                }
                // Visual-only close icon. No `.onTapGesture`, no
                // `Button`. Hit detection is done in
                // `ClickContainerNSView.mouseDown` against the same
                // 16x16 rect inset 14pt from the trailing edge.
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(isActive ? .secondary : .tertiary)
                    .frame(width: 16, height: 16)
                    .opacity(closeIsActive ? 1 : 0)
                    .closeButtonHoverHighlight(size: 16, isVisible: closeIsActive)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier(AccessibilityID.Sidebar.tabCloseButton(tab.id))
            }
            .contentShape(Rectangle())
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(height: 31)
            .modifier(TabChromeModifier(
                isActive: isActive,
                cornerRadius: 12,
                reduceTransparency: reduceTransparency
            ))
        }
        .onAssumeInsideHover($isHovering)
        // See `TabItemButton`'s identical `.onChange`
        // (TabBarContentView.swift) for the full double-open-hazard
        // rationale -- this is its sidebar mirror image, gated on
        // `.sidebar` instead of `.tabBar`.
        .onChange(of: tab.renameRequest) { _, newValue in
            if newValue?.host == .sidebar {
                isEditing = true
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.Sidebar.tab(tab.id))
        // The title `Text` lives inside the `TabClickContainer`'s
        // `NSHostingView`, whose subtree the `.contain` container does not
        // surface to XCUITest / assistive tech. Carry the name explicitly on
        // the container so the row announces its title (and so name-based
        // lookups resolve it), matching `TabItemButton` in the tab bar.
        .accessibilityLabel(displayText)
    }

    private var fallbackTitle: String {
        if case .browser(let url) = tab.content {
            return url.host() ?? url.absoluteString
        }
        return "Terminal"
    }
}

extension TabContent {
    var isTerminal: Bool {
        if case .terminal = self { return true }
        return false
    }

    var isDiff: Bool {
        if case .diff = self { return true }
        return false
    }
}
