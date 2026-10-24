// MainContentView.swift
// Calyx
//
// SwiftUI root view composing sidebar, tab bar, and terminal content.

import SwiftUI
import AppKit
import UniformTypeIdentifiers
import os

struct MainContentView: View {
    @Bindable var windowSession: WindowSession
    let commandRegistry: CommandRegistry?
    let splitContainerView: SplitContainerView
    let paneLayoutStyle: PaneLayoutStyle
    var activeBrowserController: BrowserTabController?
    var activeDiffState: DiffLoadState?
    var activeDiffSource: DiffSource?
    var activeDiffReviewStore: DiffReviewStore?
    var activeDiffRevealState: DiffRevealState?
    /// Chrome-style in-app recovery bar (RecoveryBarModel.swift), shown
    /// above the tab bar/pane content as the first child of `body`'s own
    /// top-level `VStack`. `nil` (no existing caller besides
    /// CalyxWindowController) simply shows no bar, same as
    /// `hasPreservedSessionSnapshot == false`.
    var recoveryBarModel: RecoveryBarModel?

    @Binding var sidebarMode: SidebarMode
    var gitSidebarState = GitSidebarViewState()

    var onTabSelected: ((UUID) -> Void)?
    var onGroupSelected: ((UUID) -> Void)?
    var onNewTab: (() -> Void)?
    var onNewGroup: (() -> Void)?
    var onCloseTab: ((UUID) -> Void)?
    /// Promotes a preview diff tab to permanent (issue #51): tab-bar /
    /// sidebar double-click on a preview tab, or its "Keep Open" item.
    var onKeepTabOpen: ((UUID) -> Void)?
    var onCloseOtherTabs: ((UUID) -> Void)?
    var onCloseTabsToTheRight: ((UUID) -> Void)?
    var onShowAllTabs: (() -> Void)?
    var onGroupRenamed: (() -> Void)?
    var onTabRenamed: (() -> Void)?
    var onToggleSidebar: (() -> Void)?
    var onDismissCommandPalette: (() -> Void)?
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
    var onSidebarWidthChanged: ((CGFloat) -> Void)?
    var onCollapseToggled: (() -> Void)?
    var onCloseAllTabsInGroup: ((UUID) -> Void)?
    var onCloseOtherGroups: ((UUID) -> Void)?
    var onCloseGroupsBelow: ((UUID) -> Void)?
    var onGroupColorChanged: (() -> Void)?
    var onMoveTab: ((UUID, Int, Int) -> Void)?  // (groupID, fromIndex, toIndex)
    var onMoveTabToGroup: ((UUID, UUID, Int) -> Void)?  // (tabID, destGroupID, index)
    var onMoveGroup: ((UUID, Int) -> Void)?  // (groupID, toIndex)
    var paneTitle: (UUID) -> String?
    var paneCwd: (UUID) -> String?
    var onSidebarDragCommitted: (() -> Void)?
    var onSubmitReview: (() -> Void)?
    var onDiscardReview: (() -> Void)?
    var onSubmitAllReviews: (() -> Void)?
    var onDiscardAllReviews: (() -> Void)?
    /// Toolbar Previous / Next Change buttons.
    var onGoToChange: ((DiffChangeNavigator.Direction) -> Void)?
    var onComposeOverlaySend: ((String) -> Bool)?
    var onDismissComposeOverlay: (() -> Void)?
    var onComposeOverlayEscapePressed: (() -> Void)?
    let missionMapGitPoller: MissionMapGitPoller
    let missionMapSelection: MissionMapSelection
    /// This window's panes for Mission Map, in window order.
    let missionMapPanes: () -> [CockpitPaneInfo]
    /// This window's persisted Mission Map card offsets. A closure read in
    /// `body`, so SwiftUI observes the tabs' offsets and re-renders the
    /// map when a committed drag lands on a tab.
    let missionMapCardOffsets: () -> [UUID: CGSize]
    /// UNIT TEST ONLY: see `MissionMapView.fixtureOverride`. `nil` in the app.
    let missionMapFixtureOverride: MissionMapFixture?
    var onMissionMapFocusSurface: ((UUID) -> Void)?
    var onMissionMapSelectCard: ((UUID) -> Void)?
    /// A click on the map's tap-catcher (space the map leaves unhandled):
    /// clears the selection; never closes the map.
    var onMissionMapBackgroundClick: (() -> Void)?
    var onMissionMapEscape: (() -> Void)?
    var onMissionMapSelectableIDsChange: ((MissionMapSelectableIDs) -> Void)?
    var onMissionMapAllow: ((UUID) -> Void)?
    var onMissionMapOpenApproval: ((UUID) -> Void)?
    /// Merge / Discard of a Mission Map card's worktree task, given its
    /// worktree root.
    var onMissionMapMergeWorktreeTask: ((String) -> Void)?
    var onMissionMapDiscardWorktreeTask: ((String) -> Void)?
    var onMissionMapKeyCatcherReady: ((NSView) -> Void)?
    var onMissionMapPopoverPlacementChange: ((MissionMapPopoverPlacementInfo?) -> Void)?
    var onMissionMapCardOffsetChange: ((UUID, CGSize) -> Void)?
    var totalReviewCommentCount: Int = 0
    var reviewFileCount: Int = 0

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("terminalGlassOpacity") private var glassOpacity = 0.7
    @AppStorage("themeColorPreset") private var themePreset = "original"
    @AppStorage("themeColorCustomHex") private var customHex = "#050D1C"
    @ObservedObject private var secureInput = SecureInput.shared
    @State private var ghosttyProvider = GhosttyThemeProvider.shared

    private var themeColor: NSColor {
        ThemeColorPreset.resolve(
            preset: themePreset,
            customHex: customHex,
            ghosttyBackground: ghosttyProvider.ghosttyBackground
        )
    }

    // `mainContent` is applied here exactly once, unconditionally, as the
    // base of `.safeAreaInset` -- NOT branched inside an `if`/`else` (the
    // previous `VStack(spacing: 0) { conditional bar; mainContent }`
    // shape). Two reasons:
    //
    // 1. Root-shape invariant: `mainContent`'s own `GlassEffectContainer`
    //    chain must stay the SwiftUI root, because the single root glass
    //    sheet (`mainContent`'s own `.background` with
    //    `.ignoresSafeArea()`, further down in this file) only covers the
    //    titlebar and the RecoveryBar's own safe-area-inset strip when
    //    nothing ordinary sits above it in the tree. An `if`/`else`
    //    `VStack(spacing: 0) { conditional bar; mainContent }` shape puts
    //    an unstyled, non-safe-area-ignoring `VStack` at the root instead,
    //    which would clip that coverage and break the transparent/glass
    //    titlebar even with the bar hidden. `mainContent.safeAreaInset(...)`
    //    keeps `mainContent` itself as the root chain when the inset
    //    content is empty, preserving the sheet's coverage exactly.
    // 2. `mainContent` hosts `SplitContainerView` (real ghostty terminal
    //    `NSView`s via `TerminalContainerView`'s `NSViewRepresentable`). An
    //    `if { VStack { bar; mainContent } } else { mainContent }` shape
    //    puts `mainContent` at two different static positions in the view
    //    tree -- SwiftUI's `_ConditionalContent` tears down and rebuilds
    //    whichever branch was active every time the branch flips, which
    //    would destroy and recreate the live terminal surfaces every time
    //    Restore/Dismiss hides the bar. `.safeAreaInset` applies to
    //    `mainContent` unconditionally; only the inset's own (small,
    //    disposable) content is conditional, so `mainContent` never moves
    //    across a branch boundary and its terminal state survives.
    private func contentCard(tabBarVisible: Bool) -> ContentCardModifier {
        ContentCardModifier(
            insets: PaneLayoutGeometry.contentCardInsets(
                sidebarVisible: windowSession.showSidebar,
                tabBarVisible: tabBarVisible,
                style: paneLayoutStyle
            ),
            cornerRadius: paneLayoutStyle.cornerRadius,
            palette: PaneCardPalette.make(terminalForeground: ghosttyProvider.ghosttyForeground)
        )
    }

    var body: some View {
        mainContent
            .safeAreaInset(edge: .top, spacing: 0) {
                if let recoveryBarModel, recoveryBarModel.showRecoveryBar {
                    RecoveryBarView(model: recoveryBarModel)
                }
            }
    }

    private var mainContent: some View {
        let activeGroup = windowSession.activeGroup
        let activeTabs = activeGroup?.tabs ?? []
        let activeTabID = activeGroup?.activeTabID

        // The `HStack` stays unconditional inside the `ZStack` (never in
        // an `if`), for the same reason `body` applies `mainContent`
        // unconditionally: it hosts the live terminal surfaces. Only the
        // Mission Map overlay above it is conditional.
        return GlassEffectContainer {
            ZStack {
                HStack(spacing: 0) {
                    if windowSession.showSidebar {
                        SidebarContentView(
                            groups: windowSession.groups,
                            activeGroupID: windowSession.activeGroupID,
                            activeTabID: activeTabID,
                            sidebarMode: $sidebarMode,
                            gitSidebarState: gitSidebarState,
                            onGroupSelected: onGroupSelected,
                            onTabSelected: onTabSelected,
                            onNewGroup: onNewGroup,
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
                            paneLayoutStyle: paneLayoutStyle,
                            paneCardPalette: PaneCardPalette.make(terminalForeground: ghosttyProvider.ghosttyForeground),
                            onWorkingFileSelected: onWorkingFileSelected,
                            onCommitFileSelected: onCommitFileSelected,
                            onWorkingFileOpenPinned: onWorkingFileOpenPinned,
                            onCommitFileOpenPinned: onCommitFileOpenPinned,
                            onRefreshGitStatus: onRefreshGitStatus,
                            onLoadMoreCommits: onLoadMoreCommits,
                            onExpandCommit: onExpandCommit,
                            onToggleGitRepoSection: onToggleGitRepoSection,
                            onNewWorktreeTask: onNewWorktreeTask,
                            onMergeWorktreeTask: onMergeWorktreeTask,
                            onDiscardWorktreeTask: onDiscardWorktreeTask,
                            onRetryGitRepoSection: onRetryGitRepoSection,
                            onSelectRefFilter: onSelectRefFilter,
                            onMoveTab: onMoveTab,
                            onMoveTabToGroup: onMoveTabToGroup,
                            onMoveGroup: onMoveGroup,
                            paneTitle: paneTitle,
                            paneCwd: paneCwd
                        )
                        .frame(width: windowSession.sidebarWidth)
                        .overlay(alignment: .trailing) {
                            SidebarResizeHandle(
                                currentWidth: windowSession.sidebarWidth,
                                onWidthChanged: { onSidebarWidthChanged?($0) },
                                onDragCommitted: { onSidebarDragCommitted?() }
                            )
                            .offset(x: 0)
                            .zIndex(1)
                        }
                    }

                    ZStack {
                        VStack(spacing: 0) {
                            if !activeTabs.isEmpty {
                                TabBarContentView(
                                    tabs: activeTabs,
                                    activeTabID: activeTabID,
                                    onTabSelected: onTabSelected,
                                    onNewTab: onNewTab,
                                    onCloseTab: onCloseTab,
                            onKeepTabOpen: onKeepTabOpen,
                                    onCloseOtherTabs: onCloseOtherTabs,
                                    onCloseTabsToTheRight: onCloseTabsToTheRight,
                                    onShowAllTabs: onShowAllTabs,
                                    onMoveTab: activeGroup != nil
                                        ? { from, to in onMoveTab?(activeGroup!.id, from, to) }
                                        : nil,
                                    onTabRenamed: onTabRenamed,
                                    activeGroupID: activeGroup?.id,
                                    paneLayoutStyle: paneLayoutStyle
                                )
                            }

                            if let diffSource = activeDiffSource, let diffState = activeDiffState {
                                VStack(spacing: 0) {
                                    DiffToolbarView(
                                        source: diffSource,
                                        reviewStore: activeDiffReviewStore,
                                        onSubmitReview: onSubmitReview,
                                        onDiscardReview: onDiscardReview,
                                        totalReviewCommentCount: totalReviewCommentCount,
                                        reviewFileCount: reviewFileCount,
                                        onSubmitAllReviews: onSubmitAllReviews,
                                        onDiscardAllReviews: onDiscardAllReviews,
                                        changeCount: diffState.changeCount,
                                        onGoToChange: onGoToChange
                                    )
                                    switch diffState {
                                    case .loading:
                                        VStack {
                                            Spacer()
                                            ProgressView("Loading diff...")
                                            Spacer()
                                        }
                                    case .success(let diff):
                                        DiffGlassContentView(
                                            diff: diff,
                                            reduceTransparency: reduceTransparency,
                                            glassOpacity: glassOpacity,
                                            reviewStore: activeDiffReviewStore,
                                            revealState: activeDiffRevealState
                                        )
                                    case .error(let message):
                                        VStack(spacing: 12) {
                                            Spacer()
                                            Image(systemName: "exclamationmark.triangle")
                                                .font(.largeTitle)
                                                .foregroundStyle(.secondary)
                                            Text(message)
                                                .foregroundStyle(.secondary)
                                            Spacer()
                                        }
                                    }
                                }
                                .modifier(contentCard(tabBarVisible: !activeTabs.isEmpty))
                                .accessibilityElement(children: .contain)
                                .accessibilityIdentifier(AccessibilityID.Diff.container)
                            } else if let browserController = activeBrowserController {
                                BrowserContainerView(controller: browserController)
                                    .modifier(contentCard(tabBarVisible: !activeTabs.isEmpty))
                            } else {
                                VStack(spacing: 0) {
                                    TerminalContainerView(
                                        splitContainerView: splitContainerView,
                                        reduceTransparency: reduceTransparency,
                                        glassOpacity: glassOpacity,
                                        contentInsets: PaneLayoutGeometry.outerInsets(
                                            sidebarVisible: windowSession.showSidebar,
                                            tabBarVisible: !activeTabs.isEmpty,
                                            style: paneLayoutStyle
                                        ),
                                        palette: PaneCardPalette.make(terminalForeground: ghosttyProvider.ghosttyForeground),
                                        paneLayoutStyle: paneLayoutStyle
                                    )
                                    .onDrop(of: [.fileURL], delegate: TerminalDropDelegate(splitContainerView: splitContainerView))
                                    .layoutPriority(1)
                                    .overlay(alignment: .topTrailing) {
                                        if secureInput.enabled {
                                            SecureInputOverlay()
                                        }
                                    }

                                    if windowSession.showComposeOverlay {
                                        VStack(spacing: 0) {
                                            ComposeResizeHandle(
                                                currentHeight: windowSession.composeOverlayHeight,
                                                onHeightChanged: { windowSession.composeOverlayHeight = $0 }
                                            )

                                            ComposeOverlayContainerView(
                                                text: $windowSession.composeOverlayText,
                                                onSend: onComposeOverlaySend,
                                                onDismiss: onDismissComposeOverlay,
                                                onEscapePressed: onComposeOverlayEscapePressed
                                            )
                                            .frame(height: windowSession.composeOverlayHeight)
                                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                                                    .allowsHitTesting(false)
                                            }
                                            .padding(.horizontal, 12)
                                            .padding(.bottom, 12)
                                        }
                                    }
                                }
                            }
                        }

                        if windowSession.showCommandPalette, let commandRegistry {
                            Color.black.opacity(0.01)
                                .onTapGesture { onDismissCommandPalette?() }

                            VStack {
                                CommandPaletteContainerView(
                                    registry: commandRegistry,
                                    onDismiss: onDismissCommandPalette
                                )
                                .frame(width: 500, height: 340)
                                .glassEffect(.regular, in: .rect(cornerRadius: 12))

                                Spacer()
                            }
                            .padding(.top, 40)
                        }
                    }
                }

                // The fade is scoped to this inner container so it only
                // animates the map's insertion/removal, not layout changes
                // in the `HStack` (compose overlay, command palette,
                // terminal) that land in the same update.
                ZStack {
                    if windowSession.showMissionMap {
                        missionMapOverlay
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: windowSession.showMissionMap)
            }
        }
        .background {
            Group {
                if reduceTransparency {
                    Color(nsColor: GlassTheme.reducedTransparencyFill(for: themeColor))
                } else {
                    Color.clear
                        .modifier(GlassInactiveTintModifier(themeColor: themeColor, glassOpacity: glassOpacity))
                        .glassEffect(.clear.tint(Color(nsColor: GlassTheme.chromeTint(for: themeColor, glassOpacity: glassOpacity))), in: .rect)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .modifier(GlassAtmosphereBackground(themeColor: themeColor, glassOpacity: glassOpacity, reduceTransparency: reduceTransparency, specularStroke: true))
    }
}

extension MainContentView {
    /// Mission Map over the whole content area (sidebar included). The
    /// near-transparent layer underneath catches clicks the map itself
    /// leaves unhandled, so they do not reach the content below, and
    /// clears the selection with them (like a click on empty map space).
    fileprivate var missionMapOverlay: some View {
        ZStack {
            Color.black.opacity(0.01)
                .onTapGesture { onMissionMapBackgroundClick?() }

            MissionMapView(
                panes: missionMapPanes,
                gitPoller: missionMapGitPoller,
                selection: missionMapSelection,
                cardOffsets: missionMapCardOffsets(),
                onCardOffsetChange: { surfaceID, offset in onMissionMapCardOffsetChange?(surfaceID, offset) },
                onFocusSurface: onMissionMapFocusSurface,
                onSelectCard: onMissionMapSelectCard,
                onEscape: onMissionMapEscape,
                onSelectableIDsChange: onMissionMapSelectableIDsChange,
                onAllow: onMissionMapAllow,
                onOpenApproval: onMissionMapOpenApproval,
                onMergeWorktreeTask: onMissionMapMergeWorktreeTask,
                onDiscardWorktreeTask: onMissionMapDiscardWorktreeTask,
                onKeyCatcherReady: onMissionMapKeyCatcherReady,
                onPopoverPlacementChange: onMissionMapPopoverPlacementChange,
                fixtureOverride: missionMapFixtureOverride
            )
        }
    }
}

struct DiffGlassContentView: NSViewRepresentable {
    let diff: FileDiff
    let reduceTransparency: Bool
    let glassOpacity: Double
    var reviewStore: DiffReviewStore?
    var revealState: DiffRevealState?

    func makeNSView(context: Context) -> DiffGlassHostView {
        let host = DiffGlassHostView(
            reduceTransparency: reduceTransparency,
            glassOpacity: glassOpacity
        )
        host.diffView.reviewStore = reviewStore
        host.diffView.revealState = revealState
        host.diffView.display(diff: diff)
        host.updateAccessibilityLabel(for: diff)
        return host
    }

    func updateNSView(_ nsView: DiffGlassHostView, context: Context) {
        nsView.configureAppearance(
            reduceTransparency: reduceTransparency,
            glassOpacity: glassOpacity
        )
        nsView.diffView.reviewStore = reviewStore
        nsView.diffView.revealState = revealState
        if nsView.diffView.currentDiff != diff {
            nsView.diffView.display(diff: diff)
            nsView.updateAccessibilityLabel(for: diff)
        } else {
            // Diff unchanged but comments may have changed (submit/discard)
            nsView.diffView.redisplayWithComments()
        }
    }
}

@MainActor
final class DiffGlassHostView: NSView {
    let diffView = DiffView(frame: .zero)

    init(reduceTransparency: Bool, glassOpacity: Double) {
        super.init(frame: .zero)
        setupViews()
        configureAppearance(reduceTransparency: reduceTransparency, glassOpacity: glassOpacity)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        // SwiftUI's .accessibilityIdentifier on the representable is dropped
        // because a plain NSView is ignored by accessibility; expose the host
        // itself as a group element so the diff content is addressable.
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier(AccessibilityID.Diff.content)
        setAccessibilityLabel("Diff")

        diffView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(diffView)
        NSLayoutConstraint.activate([
            diffView.leadingAnchor.constraint(equalTo: leadingAnchor),
            diffView.trailingAnchor.constraint(equalTo: trailingAnchor),
            diffView.topAnchor.constraint(equalTo: topAnchor),
            diffView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    /// Names the group after the displayed file so VoiceOver does not
    /// announce a bare "group".
    func updateAccessibilityLabel(for diff: FileDiff) {
        setAccessibilityLabel(diff.path.isEmpty ? "Diff" : "Diff of \(diff.path)")
    }

    /// Leaving a window: its controller must not keep routing change
    /// navigation to this (now detached) diff view.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow !== window, let controller = window?.windowController as? CalyxWindowController,
           controller.activeDiffView === diffView {
            controller.activeDiffView = nil
        }
    }

    /// Registers the diff view with the window's controller, which routes
    /// the change navigation commands and toolbar buttons to it.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let controller = window?.windowController as? CalyxWindowController {
            controller.activeDiffView = diffView
        }
    }

    func configureAppearance(reduceTransparency: Bool, glassOpacity: Double) {
        if reduceTransparency {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
    }
}

struct TerminalContainerView: NSViewRepresentable {
    let splitContainerView: SplitContainerView
    let reduceTransparency: Bool
    let glassOpacity: Double
    var contentInsets: NSEdgeInsets = NSEdgeInsetsZero
    var palette: PaneCardPalette = .initial
    var paneLayoutStyle: PaneLayoutStyle = .lines

    func makeNSView(context: Context) -> NSView {
        TerminalGlassHostView(
            splitContainerView: splitContainerView,
            reduceTransparency: reduceTransparency,
            glassOpacity: glassOpacity,
            contentInsets: contentInsets,
            palette: palette,
            paneLayoutStyle: paneLayoutStyle
        )
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let host = nsView as? TerminalGlassHostView else { return }
        host.update(
            splitContainerView: splitContainerView,
            reduceTransparency: reduceTransparency,
            glassOpacity: glassOpacity,
            contentInsets: contentInsets,
            palette: palette,
            paneLayoutStyle: paneLayoutStyle
        )
    }
}

@MainActor
private final class TerminalGlassHostView: NSView {

    init(
        splitContainerView: SplitContainerView,
        reduceTransparency: Bool,
        glassOpacity: Double,
        contentInsets: NSEdgeInsets,
        palette: PaneCardPalette,
        paneLayoutStyle: PaneLayoutStyle
    ) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        update(
            splitContainerView: splitContainerView,
            reduceTransparency: reduceTransparency,
            glassOpacity: glassOpacity,
            contentInsets: contentInsets,
            palette: palette,
            paneLayoutStyle: paneLayoutStyle
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(
        splitContainerView: SplitContainerView,
        reduceTransparency: Bool,
        glassOpacity: Double,
        contentInsets: NSEdgeInsets,
        palette: PaneCardPalette,
        paneLayoutStyle: PaneLayoutStyle
    ) {
        splitContainerView.apply(style: paneLayoutStyle, contentInsets: contentInsets)
        splitContainerView.palette = palette
        if splitContainerView.superview !== self {
            splitContainerView.removeFromSuperview()
            splitContainerView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(splitContainerView)
            NSLayoutConstraint.activate([
                splitContainerView.leadingAnchor.constraint(equalTo: leadingAnchor),
                splitContainerView.trailingAnchor.constraint(equalTo: trailingAnchor),
                splitContainerView.topAnchor.constraint(equalTo: topAnchor),
                splitContainerView.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
    }
}

// MARK: - Drag and Drop

@MainActor
struct TerminalDropDelegate: DropDelegate {
    let splitContainerView: SplitContainerView

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.fileURL])
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let window = splitContainerView.window,
              let surfaceView = window.firstResponder as? SurfaceView,
              let surfaceController = surfaceView.surfaceController else {
            return false
        }

        let providers = info.itemProviders(for: [.fileURL])
        guard !providers.isEmpty else { return false }

        let group = DispatchGroup()
        let paths = OSAllocatedUnfairLock<[(Int, String)]>(initialState: [])

        for (i, provider) in providers.enumerated() {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                defer { group.leave() }
                guard let data = data as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                let escaped = ShellEscape.escape(url.path)
                paths.withLock { $0.append((i, escaped)) }
            }
        }

        group.notify(queue: .main) {
            let joined = paths.withLock { $0 }.sorted { $0.0 < $1.0 }.map(\.1).joined(separator: " ")
            if !joined.isEmpty {
                surfaceController.sendText(joined)
            }
        }
        return true
    }
}

private struct ContentCardModifier: ViewModifier {
    let insets: NSEdgeInsets?
    let cornerRadius: CGFloat
    let palette: PaneCardPalette

    func body(content: Content) -> some View {
        if let insets {
            content
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color(nsColor: palette.border), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .padding(EdgeInsets(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right))
        } else {
            content
        }
    }
}
