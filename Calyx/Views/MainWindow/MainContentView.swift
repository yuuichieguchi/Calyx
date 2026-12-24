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
    var recoveryBarModel: RecoveryBarModel?

    @Binding var sidebarMode: SidebarMode
    var gitSidebarState = GitSidebarViewState()

    var onTabSelected: ((UUID) -> Void)?
    var onGroupSelected: ((UUID) -> Void)?
    var onNewTab: (() -> Void)?
    var onNewGroup: (() -> Void)?
    var onNewSubgroup: ((UUID) -> Void)?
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
    var onRecoveryBarHeightChange: ((CGFloat) -> Void)?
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

    private var isRecoveryBarVisible: Bool {
        recoveryBarModel?.showRecoveryBar ?? false
    }

    private var cardTopFollowsHeaderPills: Bool { !isRecoveryBarVisible }

    private var contentCard: ContentCardModifier {
        ContentCardModifier(
            insets: PaneLayoutGeometry.contentCardInsets(
                cardTopFollowsHeaderPills: cardTopFollowsHeaderPills,
                style: paneLayoutStyle
            ),
            cornerRadius: paneLayoutStyle.cornerRadius,
            palette: PaneCardPalette.make(themeColor: themeColor, terminalForeground: ghosttyProvider.ghosttyForeground)
        )
    }

    var body: some View {
        mainContent
            .safeAreaInset(edge: .top, spacing: 0) {
                if let recoveryBarModel, recoveryBarModel.showRecoveryBar {
                    RecoveryBarView(model: recoveryBarModel)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                            onRecoveryBarHeightChange?(height)
                        }
                }
            }
    }

    private var mainContent: some View {
        let activeGroup = windowSession.activeGroup
        let activeTabID = activeGroup?.activeTabID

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
                            onNewSubgroup: onNewSubgroup,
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
                            paneCardPalette: PaneCardPalette.make(themeColor: themeColor, terminalForeground: ghosttyProvider.ghosttyForeground),
                            cardTopFollowsHeaderPills: cardTopFollowsHeaderPills,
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
                                .modifier(contentCard)
                                .accessibilityElement(children: .contain)
                                .accessibilityIdentifier(AccessibilityID.Diff.container)
                            } else if let browserController = activeBrowserController {
                                BrowserContainerView(controller: browserController)
                                    .modifier(contentCard)
                            } else {
                                VStack(spacing: 0) {
                                    TerminalContainerView(
                                        splitContainerView: splitContainerView,
                                        reduceTransparency: reduceTransparency,
                                        glassOpacity: glassOpacity,
                                        contentInsets: PaneLayoutGeometry.outerInsets(
                                            cardTopFollowsHeaderPills: cardTopFollowsHeaderPills,
                                            style: paneLayoutStyle
                                        ),
                                        palette: PaneCardPalette.make(themeColor: themeColor, terminalForeground: ghosttyProvider.ghosttyForeground),
                                        paneLayoutStyle: paneLayoutStyle,
                                        configuredHorizontalPadding: ghosttyProvider.configuredHorizontalPadding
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
            }
        }
        .background {
            Group {
                if reduceTransparency {
                    Color(nsColor: GlassTheme.reducedTransparencyFill(for: themeColor))
                } else {
                    Color.clear
                        .modifier(GlassInactiveTintModifier(themeColor: themeColor, glassOpacity: glassOpacity))
                        .glassEffect(GlassTheme.sheetGlass, in: .rect)
                        .modifier(GlassThemeTintModifier(themeColor: themeColor, glassOpacity: glassOpacity))
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .modifier(GlassAtmosphereBackground(themeColor: themeColor, glassOpacity: glassOpacity, reduceTransparency: reduceTransparency, specularStroke: true))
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
    var configuredHorizontalPadding: HorizontalPadding = .zero

    func makeNSView(context: Context) -> NSView {
        TerminalGlassHostView(
            splitContainerView: splitContainerView,
            reduceTransparency: reduceTransparency,
            glassOpacity: glassOpacity,
            contentInsets: contentInsets,
            palette: palette,
            paneLayoutStyle: paneLayoutStyle,
            configuredHorizontalPadding: configuredHorizontalPadding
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
            paneLayoutStyle: paneLayoutStyle,
            configuredHorizontalPadding: configuredHorizontalPadding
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
        paneLayoutStyle: PaneLayoutStyle,
        configuredHorizontalPadding: HorizontalPadding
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
            paneLayoutStyle: paneLayoutStyle,
            configuredHorizontalPadding: configuredHorizontalPadding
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
        paneLayoutStyle: PaneLayoutStyle,
        configuredHorizontalPadding: HorizontalPadding
    ) {
        splitContainerView.apply(style: paneLayoutStyle, contentInsets: contentInsets)
        splitContainerView.palette = palette
        splitContainerView.configuredHorizontalPadding = configuredHorizontalPadding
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
                paths.withLock { $0.append((i, url.path)) }
            }
        }

        group.notify(queue: .main) {
            let orderedPaths = paths.withLock { $0 }.sorted { $0.0 < $1.0 }.map(\.1)
            let joined = TerminalDropDelegate.insertionText(forPaths: orderedPaths)
            if !joined.isEmpty {
                surfaceController.sendText(joined)
            }
        }
        return true
    }
}

extension TerminalDropDelegate {
    nonisolated static func insertionText(forPaths paths: [String]) -> String {
        paths.map(ShellPathQuoting.quote).joined(separator: " ")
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
                .background {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color(nsColor: palette.fill))
                        .allowsHitTesting(false)
                }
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
