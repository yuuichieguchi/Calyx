// TabBarContentView.swift
// Calyx
//
// SwiftUI horizontal tab strip for the active tab group.

import SwiftUI

struct TabBarContentView: View {
    let tabs: [Tab]
    let activeTabID: UUID?
    var onTabSelected: ((UUID) -> Void)?
    var onNewTab: (() -> Void)?
    var onCloseTab: ((UUID) -> Void)?
    /// Promotes a preview diff tab to permanent (issue #51); reached by
    /// double-clicking a preview tab or its "Keep Open" menu item.
    var onKeepTabOpen: ((UUID) -> Void)?
    var onCloseOtherTabs: ((UUID) -> Void)?
    var onCloseTabsToTheRight: ((UUID) -> Void)?
    var onShowAllTabs: (() -> Void)?
    var onMoveTab: ((Int, Int) -> Void)?
    var onTabRenamed: (() -> Void)?
    var activeGroupID: UUID? = nil
    var paneLayoutStyle: PaneLayoutStyle = .lines

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var reorderState = TabReorderState()

    static let barHeight: CGFloat = 38
    static let horizontalInset: CGFloat = 4

    private var tabRowCenteringTopPadding: CGFloat {
        Self.rowCenteringTopPadding(style: paneLayoutStyle)
    }

    static func rowCenteringTopPadding(style: PaneLayoutStyle) -> CGFloat {
        switch style {
        case .lines:
            return 0
        case .cards:
            return (SidebarContentView.modeChipCenterY - barHeight / 2) * 2
        }
    }

    private var leadingInset: CGFloat {
        switch paneLayoutStyle {
        case .lines:
            return Self.horizontalInset
        case .cards:
            return PaneLayoutGeometry.outerInsets(sidebarVisible: false, tabBarVisible: true, style: paneLayoutStyle).left
        }
    }

    static let newTabButtonSize = CGSize(width: 22.5, height: 19)

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                            TabItemButton(
                                tab: tab,
                                paneLayoutStyle: paneLayoutStyle,
                                isActive: tab.id == activeTabID,
                                tabIndex: index,
                                tabCount: tabs.count,
                                onSelected: { onTabSelected?(tab.id) },
                                onClose: { onCloseTab?(tab.id) },
                                onKeepOpen: { onKeepTabOpen?(tab.id) },
                                onCloseOtherTabs: { onCloseOtherTabs?(tab.id) },
                                onCloseTabsToTheRight: { onCloseTabsToTheRight?(tab.id) },
                                onShowAllTabs: onShowAllTabs,
                                onTabRenamed: onTabRenamed,
                                onDragChanged: { translation in
                                    // Tab reorder: equivalent to the
                                    // former SwiftUI `DragGesture.onChanged`,
                                    // but driven by `ClickContainerNSView`
                                    // so no `PlatformGroupContainer`
                                    // compositing layer is created on top
                                    // of the tab.
                                    guard tabs.count > 1, onMoveTab != nil else { return }
                                    if reorderState.draggedTabID == nil {
                                        reorderState.draggedTabID = tab.id
                                        reorderState.draggedTabIndex = index
                                    }
                                    reorderState.dragOffset = translation.width
                                    if let frame = reorderState.tabFrames[tab.id] {
                                        let midpoint = frame.midX + translation.width
                                        reorderState.updateInsertionSlot(dragMidpoint: midpoint, axis: .horizontal)
                                    }
                                },
                                onDragEnded: {
                                    let moveFrom = reorderState.draggedTabIndex
                                    let moveTo = moveFrom.flatMap { reorderState.destinationIndex(fromIndex: $0, tabCount: tabs.count) }
                                    withAnimation(.easeOut(duration: 0.15)) {
                                        reorderState.reset()
                                    }
                                    if let from = moveFrom, let to = moveTo {
                                        onMoveTab?(from, to)
                                    }
                                }
                            )
                            .id(tab.id)
                            .background(
                                GeometryReader { geo in
                                    Color.clear.preference(
                                        key: TabFramePreferenceKey.self,
                                        value: [tab.id: geo.frame(in: .named("tabBarScroll"))]
                                    )
                                }
                            )
                            .offset(x: reorderState.draggedTabID == tab.id ? reorderState.dragOffset : 0)
                            .zIndex(reorderState.draggedTabID == tab.id ? 1 : 0)
                            .scaleEffect(reorderState.draggedTabID == tab.id ? 1.03 : 1.0)
                            .shadow(color: .black.opacity(reorderState.draggedTabID == tab.id ? 0.15 : 0), radius: 8)
                            // NOTE: `.gesture(tabDragGesture(...))` was
                            // removed here. SwiftUI's gesture machinery
                            // synthesizes a `PlatformGroupContainer`
                            // ancestor whose `mouseDown` is a no-op, and
                            // that layer was intercepting clicks before
                            // they could reach `ClickContainerNSView`.
                            // Drag tracking is now handled inside
                            // `ClickContainerNSView` via `mouseDragged`
                            // / `mouseUp`, see `onDragChanged` /
                            // `onDragEnded` above.
                            .accessibilityValue(AccessibilityID.TabBar.tabAtIndex(index))
                        }
                    }
                    .overlay {
                        if let slot = reorderState.insertionSlot,
                           reorderState.draggedTabID != nil {
                            insertionIndicator(slot: slot)
                        }
                    }
                }
                .coordinateSpace(name: "tabBarScroll")
                .onAppear {
                    scrollToActiveTab(proxy: proxy, animated: false)
                }
                .onChange(of: activeTabID) { _, _ in
                    scrollToActiveTab(proxy: proxy, animated: true)
                }
                .onChange(of: tabs.map(\.id)) { _, _ in
                    reorderState.reset()
                    scrollToActiveTab(proxy: proxy, animated: false)
                }
                .background(TabBarWheelBridge(onDoubleClickEmptyArea: onNewTab))
                .onPreferenceChange(TabFramePreferenceKey.self) { frames in
                    reorderState.tabFrames = frames
                }
            }
            .padding(.top, tabRowCenteringTopPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)

            Spacer(minLength: 40)
                .frame(height: 38)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { onNewTab?() }

            Button(action: { onNewTab?() }) {
                Image(systemName: "plus")
                    .font(.caption)
            }
            .modifier(GlassButtonModifier(reduceTransparency: reduceTransparency))
            .frame(width: Self.newTabButtonSize.width, height: Self.newTabButtonSize.height)
            .padding(.top, tabRowCenteringTopPadding)
            .padding(.horizontal, 8)
            .accessibilityIdentifier(AccessibilityID.TabBar.newTabButton)
        }
        .padding(.leading, leadingInset)
        .padding(.trailing, Self.horizontalInset)
        .frame(height: Self.barHeight)
        .contentShape(Rectangle())
        .modifier(TabBarBackgroundModifier(reduceTransparency: reduceTransparency))
        .clipped(antialiased: false)
        // Make the strip a real container element. On a bare stack the
        // identifier below is propagated to every child, and on macOS 27 it
        // overrides the children's own identifiers (the "+" button surfaced
        // as `calyx.tabBar` instead of `calyx.tabBar.newTabButton`).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.TabBar.container)
    }

    // MARK: - Insertion Indicator

    private func insertionIndicator(slot: Int) -> some View {
        GeometryReader { geo in
            let sortedFrames = reorderState.tabFrames.values.sorted { $0.minX < $1.minX }
            let xPos: CGFloat = {
                if slot == 0 {
                    return sortedFrames.first?.minX ?? 0
                } else if slot >= sortedFrames.count {
                    return sortedFrames.last?.maxX ?? geo.size.width
                } else {
                    let prev = sortedFrames[slot - 1]
                    let next = sortedFrames[slot]
                    return (prev.maxX + next.minX) / 2
                }
            }()
            RoundedRectangle(cornerRadius: 1)
                .fill(Color.accentColor.opacity(0.8))
                .frame(width: 2, height: 24)
                .position(x: xPos, y: geo.size.height / 2)
        }
        .allowsHitTesting(false)
    }

    // MARK: - Scroll Helpers

    private func scrollToActiveTab(proxy: ScrollViewProxy, animated: Bool) {
        guard let activeTabID else { return }
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo(activeTabID, anchor: .center)
                }
            } else {
                proxy.scrollTo(activeTabID, anchor: .center)
            }
        }
    }
}

private struct TabBarWheelBridge: NSViewRepresentable {
    var onDoubleClickEmptyArea: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(onDoubleClickEmptyArea: onDoubleClickEmptyArea)
    }

    func makeNSView(context: Context) -> WheelBridgeView {
        let view = WheelBridgeView()
        view.onDoubleClickEmptyArea = { context.coordinator.onDoubleClickEmptyArea?() }
        return view
    }

    func updateNSView(_ nsView: WheelBridgeView, context: Context) {
        context.coordinator.onDoubleClickEmptyArea = onDoubleClickEmptyArea
        nsView.onDoubleClickEmptyArea = { context.coordinator.onDoubleClickEmptyArea?() }
    }

    final class Coordinator {
        var onDoubleClickEmptyArea: (() -> Void)?

        init(onDoubleClickEmptyArea: (() -> Void)?) {
            self.onDoubleClickEmptyArea = onDoubleClickEmptyArea
        }
    }
}

@MainActor
private final class WheelBridgeView: NSView {
    nonisolated(unsafe) private var eventMonitor: Any?
    var onDoubleClickEmptyArea: (() -> Void)?

    deinit {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installMonitorIfNeeded()
        } else {
            removeMonitor()
        }
    }

    private func removeMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    private func installMonitorIfNeeded() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event: event)
        }
    }

    private func handle(event: NSEvent) -> NSEvent? {
        guard event.window === self.window else { return event }
        switch event.type {
        case .scrollWheel:
            return handleScrollWheel(event)
        case .leftMouseDown:
            return handleDoubleClick(event)
        default:
            return event
        }
    }

    // Unaffected by the macOS 27 empty-strip hit-test change documented
    // below on `handleDoubleClick`: `targetScrollView(for:)` only needs
    // `enclosingScrollView` on whatever view is hit, and that resolves
    // correctly to the tab strip's `NSScrollView` (height <= 48) on macOS
    // 27 as well -- confirmed via the same diagnostic pass, the failure
    // there was specific to the `NSClipView`/`NSScroller`/scroll-view-
    // itself class check that only `handleDoubleClick` performed.
    private func handleScrollWheel(_ event: NSEvent) -> NSEvent? {
        guard abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else { return event }
        guard let scrollView = targetScrollView(for: event) else { return event }
        guard let documentView = scrollView.documentView else { return event }

        let viewportWidth = scrollView.contentView.bounds.width
        let maxX = max(0, documentView.bounds.width - viewportWidth)
        guard maxX > 0 else { return event }

        let delta = event.scrollingDeltaY
        var newX = scrollView.contentView.bounds.origin.x - delta
        newX = min(max(0, newX), maxX)

        var origin = scrollView.contentView.bounds.origin
        origin.x = newX
        scrollView.contentView.setBoundsOrigin(origin)
        scrollView.reflectScrolledClipView(scrollView.contentView)

        return nil
    }

    // Empty-strip detection (macOS 27 finding):
    // Previously this recognized "empty area" by requiring the hit-tested
    // view to be `NSClipView`, `NSScroller`, or the `NSScrollView` itself
    // -- the AppKit views a double-click on empty scroll content used to
    // land on. On macOS 27 that hit-test instead lands on SwiftUI's own
    // private compositing view (observed: `SwiftUI.PlatformGroupContainer`,
    // nested inside `SwiftUI.HostingScrollView`/`HostingClipView`), which is
    // none of those three AppKit classes, so the old check always failed
    // and the double-click was silently swallowed with the window not
    // zooming either (confirming no other monitor consumed it).
    //
    // Rather than special-case a SwiftUI-private class name that can
    // change again on a future OS, "empty area" is now decided
    // structurally:
    // 1. The click point falls inside this bridge view's own bounds. The
    //    bridge is installed as `.background(...)` of the tab strip's
    //    `ScrollView`, so it is always laid out with that scroll view's
    //    exact frame -- checking the bridge's own bounds is equivalent to
    //    checking "inside the tab strip", independent of which AppKit/
    //    SwiftUI class backs the scroll view internally.
    // 2. No view on the path from the hit view up to the window's content
    //    view is an interactive control that should own the click
    //    instead: a tab's `ClickContainerNSView` (handles its own
    //    single/double click, see `TabClickRecognizer.swift`), an
    //    `NSControl` (covers `NSButton` and `NSTextField`, including the
    //    rename field's `InlineEditorTextField`), or an `NSTextView` (that
    //    field's editor).
    private func handleDoubleClick(_ event: NSEvent) -> NSEvent? {
        guard event.clickCount == 2 else { return event }
        guard let window, let contentView = window.contentView else { return event }

        let locationInSelf = convert(event.locationInWindow, from: nil)
        guard bounds.contains(locationInSelf) else { return event }

        let locationInContent = contentView.convert(event.locationInWindow, from: nil)
        guard let hitView = contentView.hitTest(locationInContent) else { return event }
        guard !hasInteractiveAncestor(startingAt: hitView) else { return event }

        onDoubleClickEmptyArea?()
        return nil
    }

    private func hasInteractiveAncestor(startingAt hitView: NSView) -> Bool {
        var current: NSView? = hitView
        while let view = current {
            if view is ClickContainerNSView || view is NSControl || view is NSTextView {
                return true
            }
            current = view.superview
        }
        return false
    }

    private func targetScrollView(for event: NSEvent) -> NSScrollView? {
        guard let window, let contentView = window.contentView else { return nil }
        let locationInContent = contentView.convert(event.locationInWindow, from: nil)
        guard let hitView = contentView.hitTest(locationInContent) else { return nil }
        guard let scrollView = hitView.enclosingScrollView else { return nil }
        // Only intercept the compact horizontal tab strip scroller (not sidebar/main content).
        guard scrollView.contentView.bounds.height <= 48 else { return nil }
        return scrollView
    }
}

private struct GlassButtonModifier: ViewModifier {
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.buttonStyle(.plain)
        } else {
            content.buttonStyle(.glass)
        }
    }
}

private struct TabBarBackgroundModifier: ViewModifier {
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

private struct TabItemButton: View {
    let tab: Tab
    var paneLayoutStyle: PaneLayoutStyle = .lines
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
    @State private var isHovering = false
    @State private var isEditing = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let visibleTitle = tab.displayTitle
        let closeIsActive = (isHovering || isActive) && !isEditing

        // AppKit-native click container. The hosting NSView owns the
        // SwiftUI tab content as a subview, so `mouseDown(with:)` fires
        // *before* SwiftUI's `.contentShape` claims the hit. This
        // eliminates the ~500 ms `NSEvent.doubleClickInterval` wait that
        // a SwiftUI `onTapGesture` + `TapGesture(count: 2)` combination
        // would force.
        //
        // CLOSE BUTTON (geometry-only, no SwiftUI Button):
        // The close button is rendered as a visual-only
        // `Image(systemName: "xmark")` inside the HStack. Click hit
        // detection happens entirely in `ClickContainerNSView.mouseDown`
        // by computing a 16x16 right-aligned rect inset 14pt from the
        // trailing edge and matching it against the press location.
        // When `closeButtonEnabled` is true and the press lands inside
        // that rect, `onClose` fires directly. This avoids the unstable
        // SwiftUI `Button` dispatch path (`PlatformGroupContainer`) that
        // previously ate roughly half of the close-click events.
        TabClickContainer(
            isEnabled: !isEditing,
            onSingleClick: {
                onSelected?()
            },
            onDoubleClick: {
                // A preview diff tab's double-click means "keep it", as
                // in VS Code; every other tab keeps inline rename.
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
            contextMenu: {
                TabContextMenu.make(
                    tabIndex: tabIndex,
                    tabCount: tabCount,
                    actions: .init(
                        close: { onClose?() },
                        closeOthers: { onCloseOtherTabs?() },
                        closeToTheRight: { onCloseTabsToTheRight?() },
                        showAllTabs: { onShowAllTabs?() },
                        rename: {
                            isEditing = true
                        },
                        keepOpen: tab.isPreview ? { onKeepOpen?() } : nil
                    )
                )
            }
        ) {
            HStack(spacing: 6) {
                if isEditing {
                    InlineTextField(
                        initialText: visibleTitle.isEmpty ? fallbackTitle : visibleTitle,
                        accessibilityID: AccessibilityID.TabBar.tabNameTextField(tab.id),
                        fontSize: 12.5,
                        fontWeight: isActive ? .semibold : .medium,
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
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(visibleTitle.isEmpty ? fallbackTitle : visibleTitle)
                        .lineLimit(1)
                        // SF Rounded has no italic face, so a preview tab uses SF Pro (.default) for the italic to render.
                        .font(.system(size: 12.5, weight: isActive ? .semibold : .medium, design: tab.isPreview ? .default : .rounded))
                        // Italic marks the reusable preview diff tab.
                        .italic(tab.isPreview)
                        .tracking(0.18)
                        .foregroundStyle(isActive ? .primary : .secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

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
                    .accessibilityIdentifier(AccessibilityID.TabBar.tabCloseButton(tab.id))
            }
            .padding(.horizontal, 14)
            .modifier(TabPillHeightModifier(style: paneLayoutStyle))
            .frame(minWidth: 72, maxWidth: 180)
            .contentShape(Rectangle())
            .modifier(TabChromeModifier(
                isActive: isActive,
                cornerRadius: 8,
                reduceTransparency: reduceTransparency
            ))
        }
        .onHover { isHovering = $0 }
        // GHOSTTY_ACTION_PROMPT_TITLE (`CalyxWindowController
        // .processPromptTitle`) routing: only open THIS host's editor.
        // Checking `host` is not optional -- `TabRowItemView` in the
        // sidebar renders the SAME `tab` and carries its own, separate
        // `isEditing`; if both views opened on every `renameRequest`
        // change, the two `InlineTextField`s' independent `NSEvent`
        // click-outside monitors would each try to commit on their own,
        // and the SECOND one to commit would clobber the first with its
        // own (stale) text -- see `TabRenameHost`'s own doc comment.
        // Re-requesting the SAME host while already editing (`isEditing
        // == true`) is a harmless idempotent reassignment: the
        // `InlineTextField`'s `NSViewRepresentable` identity does not
        // change, so the existing editor just stays open rather than
        // being torn down and rebuilt.
        .onChange(of: tab.renameRequest) { _, newValue in
            if newValue?.host == .tabBar {
                isEditing = true
            }
        }
        // The tab body is hosted inside an `NSHostingView` (via
        // `TabClickContainer`), whose AppKit subtree owns the
        // accessibility children. Without an explicit container element a
        // bare `.accessibilityIdentifier` here is dropped and never
        // surfaces to XCUITest, so `calyx.tabBar.tab.<UUID>` vanishes from
        // the tree entirely. `.accessibilityElement(children: .contain)`
        // creates the container element that carries the identifier and
        // label, matching the sidebar's `TabRowItemView`. (Note: XCUITest
        // exposes a container element's identifier and label but NOT its
        // `AXValue`, so the `.accessibilityValue` index below does not
        // surface; tests that need a tab's ordinal position read it from
        // on-screen geometry instead of that value.)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.TabBar.tab(tab.id))
        .accessibilityLabel(visibleTitle.isEmpty ? fallbackTitle : visibleTitle)
    }

    private var fallbackTitle: String {
        if case .browser(let url) = tab.content {
            return url.host() ?? url.absoluteString
        }
        return "Terminal"
    }
}

private struct TabPillHeightModifier: ViewModifier {
    let style: PaneLayoutStyle

    func body(content: Content) -> some View {
        switch style {
        case .lines:
            content.padding(.vertical, 4)
        case .cards:
            content.frame(height: SidebarContentView.modeChipHeight)
        }
    }
}
