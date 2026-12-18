// SplitContainerView.swift
// Calyx
//
// NSView that recursively renders a SplitTree using SurfaceRegistry lookups.

import AppKit
import os

private let logger = Logger(subsystem: "com.calyx.terminal", category: "SplitContainerView")

@MainActor
class SplitContainerView: NSView {

    /// Cache key that uniquely identifies one divider in the current layout.
    ///
    /// `.split` identifies a split node by the leftmost leaves of BOTH
    /// children plus direction, because in a binary tree two distinct splits
    /// cannot share both children's leftmost leaves AND direction. This
    /// avoids the Bug A collision in trees like `V(H(A, C), B)` where the
    /// outer V and the inner H would otherwise both compute
    /// `firstLeafID(first) == A` and clobber each other in a UUID-only cache.
    ///
    /// `.dock` is the divider between a leaf's terminal and its MCP Apps dock.
    private enum DividerKey: Hashable {
        case split(firstChildFirstLeafID: UUID, secondChildFirstLeafID: UUID, direction: SplitDirection)
        case dock(leafID: UUID)
    }

    private var registry: SurfaceRegistry
    private var currentTree: SplitTree = SplitTree()
    private var cards: [UUID: PaneCardView] = [:]
    private var activeLeafID: UUID?
    private var dividerCache: [DividerKey: SplitDividerView] = [:]
    private var dividersUsedThisPass: Set<DividerKey> = []
    var onTargetRatioChange: ((
        _ firstChildFirstLeafID: UUID,
        _ secondChildFirstLeafID: UUID,
        _ targetRatio: Double,
        _ direction: SplitDirection,
        _ splitRect: CGRect
    ) -> Void)?
    private var docks: [UUID: NSView] = [:]
    private var parkedDocks: [UUID: NSView] = [:]
    private var fullscreenLeafID: UUID?
    private var dockWidths: [UUID: CGFloat] = [:]
    var onDeferredLayoutComplete: (() -> Void)?
    var onActiveLeafChange: ((UUID) -> Void)?
    var onPaneHeaderAction: ((UUID, PaneHeaderAction) -> Void)?

    var style: PaneLayoutStyle {
        get { appearanceStyle }
        set { apply(style: newValue, contentInsets: appearanceInsets) }
    }

    var contentInsets: NSEdgeInsets {
        get { appearanceInsets }
        set { apply(style: appearanceStyle, contentInsets: newValue) }
    }

    private var appearanceStyle: PaneLayoutStyle
    private var appearanceInsets = NSEdgeInsetsZero

    var palette: PaneCardPalette = .initial {
        didSet {
            guard oldValue != palette else { return }
            for card in cards.values {
                card.palette = palette
            }
        }
    }

    var configuredHorizontalPadding: HorizontalPadding = .zero {
        didSet {
            guard oldValue != configuredHorizontalPadding else { return }
            relayoutInPlace()
        }
    }

    init(registry: SurfaceRegistry, style: PaneLayoutStyle = .lines) {
        self.registry = registry
        self.appearanceStyle = style
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }

    // MARK: - Update

    func updateRegistry(_ registry: SurfaceRegistry) {
        guard self.registry !== registry else { return }
        self.registry = registry
        currentTree = SplitTree()
        cards.removeAll()
        dividerCache.removeAll()
        dividersUsedThisPass.removeAll()
        subviews.forEach { $0.removeFromSuperview() }
        activeLeafID = nil
        needsLayout = true
    }

    func updateLayout(tree: SplitTree) {
        let oldTree = currentTree
        currentTree = tree

        guard oldTree != tree else { return }

        guard bounds.width > 0 && bounds.height > 0 else { return }

        guard tree.root != nil else {
            dividersUsedThisPass.removeAll()
            subviews.forEach { $0.removeFromSuperview() }
            cards.removeAll()
            dividerCache.removeAll()
            parkedDocks.merge(docks) { _, new in new }
            docks.removeAll()
            activeLeafID = nil
            applyActivePane()
            return
        }

        applyLayout()

        if activeLeafID == nil || cards[activeLeafID!] == nil {
            activeLeafID = tree.focusedLeafID
            if let id = activeLeafID {
                onActiveLeafChange?(id)
            }
        }
        applyActivePane()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        guard bounds.width > 0 && bounds.height > 0 else { return }
        guard currentTree.root != nil else { return }
        applyLayout()
        applyActivePane()
    }

    override func layout() {
        super.layout()
        guard bounds.width > 0 && bounds.height > 0 else { return }
        guard currentTree.root != nil else { return }

        if subviews.isEmpty || subviews.allSatisfy({ !($0 is SplitDividerView) }) {
            applyLayout()
            applyActivePane()
            let callback = onDeferredLayoutComplete
            onDeferredLayoutComplete = nil
            callback?()
        }
    }

    private func applyLayout() {
        guard let root = currentTree.root else { return }

        let contentRect = PaneLayoutGeometry.contentRect(bounds: bounds, insets: contentInsets)
        dividersUsedThisPass.removeAll()
        restoreParkedDocks()
        if let fullscreenID = fullscreenLeafID, currentTree.allLeafIDs().contains(fullscreenID) {
            for (_, card) in cards {
                card.isHidden = true
            }
            for (id, dock) in docks {
                dock.isHidden = id != fullscreenID
                if id == fullscreenID {
                    dock.frame = bounds
                    if dock.superview !== self { addSubview(dock) }
                }
            }
        } else if let zoomID = currentTree.effectiveZoomedLeafID {
            layoutNode(.leaf(id: zoomID), in: contentRect, tabWidth: contentRect.width)
            for (id, card) in cards {
                card.isHidden = (id != zoomID)
            }
            for (id, dock) in docks where id != zoomID {
                dock.isHidden = true
            }
        } else {
            layoutNode(root, in: contentRect, tabWidth: contentRect.width)
            for (_, card) in cards {
                card.isHidden = false
            }
        }
        removeOrphanedSurfaces()
        parkDocksOutsideTree()
        reapUnusedDividers()
        applyZoomState()
    }

    func apply(style newStyle: PaneLayoutStyle, contentInsets newInsets: NSEdgeInsets) {
        let styleChanged = newStyle != appearanceStyle
        let insetsChanged = !NSEdgeInsetsEqual(newInsets, appearanceInsets)
        guard styleChanged || insetsChanged else { return }
        appearanceStyle = newStyle
        appearanceInsets = newInsets
        if styleChanged {
            for card in cards.values {
                card.style = newStyle
            }
        }
        relayoutInPlace()
    }

    private func relayoutInPlace() {
        guard bounds.width > 0 && bounds.height > 0, currentTree.root != nil else { return }
        applyLayout()
        applyActivePane()
    }

    private func applyZoomState() {
        let allowsZoom = currentTree.allLeafIDs().count > 1
        let zoomedID = currentTree.effectiveZoomedLeafID
        for (id, card) in cards {
            card.allowsZoom = allowsZoom
            card.isZoomed = id == zoomedID
        }
    }

    private func applyCardLayout(_ frame: CGRect, card: PaneCardView, tabWidth: CGFloat) {
        let padding = AdaptiveHorizontalPadding.appKitInsets(
            configured: configuredHorizontalPadding,
            ghosttyBaked: card.scrollWrapper.surfaceView.ghosttyHorizontalPadding,
            paneWidth: frame.width,
            tabWidth: tabWidth
        )
        let sizeWillChange = card.frame.size != frame.size
        let paddingChanged = card.scrollWrapper.updateHorizontalPaddingWithoutLayout(padding)
        if card.frame != frame {
            card.frame = frame
        }
        if paddingChanged, !sizeWillChange {
            card.scrollWrapper.synchronizeLayoutNow()
        }
    }

    private func layoutDockedLeaf(_ leafID: UUID, card: PaneCardView, dock: NSView, in rect: CGRect, tabWidth: CGFloat) {
        let dockWidth = dockWidths[leafID] ?? MCPAppDockLayout.defaultDockWidth(leafWidth: rect.width)
        let split = MCPAppDockLayout.split(leafRect: rect, dockWidth: dockWidth)
        applyCardLayout(split.terminalRect, card: card, tabWidth: tabWidth)
        dock.frame = split.dockRect
        dock.isHidden = false
        if card.superview !== self {
            addSubview(card)
        }
        if dock.superview !== self {
            addSubview(dock, positioned: .above, relativeTo: card)
        }
        let divider = placeDividerView(
            key: .dock(leafID: leafID), direction: .horizontal, frame: split.dividerRect, containingRect: rect, showsLine: true
        )
        divider.onTargetRatioChange = { [weak self] ratio in
            guard let self else { return }
            let requested = MCPAppDockLayout.dockWidth(forDividerRatio: ratio, leafWidth: rect.width)
            self.dockWidths[leafID] = MCPAppDockLayout.clampedDockWidth(requested, leafWidth: rect.width)
            self.dockPreferredWidthDidChange()
        }
    }

    /// Puts parked docks back when their leaf is in the tree again.
    private func restoreParkedDocks() {
        let leafIDs = Set(currentTree.allLeafIDs())
        for (id, dock) in parkedDocks where leafIDs.contains(id) {
            docks[id] = dock
            parkedDocks.removeValue(forKey: id)
        }
    }

    /// Detaches (but keeps) the docks of leaves that left the tree.
    private func parkDocksOutsideTree() {
        let leafIDs = Set(currentTree.allLeafIDs())
        for (id, dock) in docks where !leafIDs.contains(id) {
            dock.removeFromSuperview()
            parkedDocks[id] = dock
            docks.removeValue(forKey: id)
        }
    }

    private func relayoutForDocks() {
        relayoutInPlace()
    }

    private func applyActivePane() {
        applyActiveDimming()
        let active = currentTree.effectiveZoomedLeafID ?? activeLeafID
        for (id, card) in cards {
            card.isActive = id == active
        }
    }

    private func applyActiveDimming() {
        let inactiveAlpha: CGFloat = 0.75
        let surfaces = cards.mapValues(\.scrollWrapper.surfaceView)

        if surfaces.count <= 1 {
            for (_, surface) in surfaces where surface.alphaValue != 1.0 {
                surface.alphaValue = 1.0
            }
            return
        }

        let effectiveActive = currentTree.effectiveZoomedLeafID ?? activeLeafID

        guard let active = effectiveActive, surfaces[active] != nil else {
            for (_, surface) in surfaces where surface.alphaValue != 1.0 {
                surface.alphaValue = 1.0
            }
            return
        }

        for (id, surface) in surfaces {
            let desired: CGFloat = (id == active) ? 1.0 : inactiveAlpha
            if surface.alphaValue != desired {
                surface.alphaValue = desired
            }
        }
    }

    private func layoutNode(_ node: SplitNode, in rect: CGRect, tabWidth: CGFloat) {
        switch node {
        case .leaf(let id):
            guard let surfaceView = registry.view(for: id) else { return }
            let card = cards[id] ?? makeCard(leafID: id, surfaceView: surfaceView)
            surfaceView.focusHost = self
            if !card.autoresizingMask.isEmpty {
                card.autoresizingMask = []
            }
            if let dock = docks[id] {
                layoutDockedLeaf(id, card: card, dock: dock, in: rect, tabWidth: tabWidth)
            } else {
                applyCardLayout(rect, card: card, tabWidth: tabWidth)
                if card.superview !== self {
                    addSubview(card)
                }
            }

        case .split(let data):
            let rects = PaneLayoutGeometry.splitRects(in: rect, ratio: data.ratio, direction: data.direction, style: style)
            layoutNode(data.first, in: rects.first, tabWidth: tabWidth)
            placeDivider(direction: data.direction, frame: rects.separator, splitData: data, splitRect: rect)
            layoutNode(data.second, in: rects.second, tabWidth: tabWidth)
        }
    }

    private func makeCard(leafID: UUID, surfaceView: SurfaceView) -> PaneCardView {
        let card = PaneCardView(
            leafID: leafID,
            scrollWrapper: SurfaceScrollView(surfaceView: surfaceView),
            style: style,
            palette: palette
        )
        card.onHeaderAction = { [weak self] action in
            self?.onPaneHeaderAction?(leafID, action)
        }
        card.track(PaneTitleTracker(
            surfaceView: surfaceView,
            initialTitle: SurfacePropertyStore.shared.title(for: leafID),
            initialCwd: SurfacePropertyStore.shared.cwd(for: leafID),
            home: NSHomeDirectory(),
            notificationCenter: .default
        ))
        cards[leafID] = card
        return card
    }

    private func placeDivider(
        direction: SplitDirection,
        frame: CGRect,
        splitData: SplitData,
        splitRect: CGRect
    ) {
        guard let firstChildID = SplitTree.firstLeafID(of: splitData.first),
              let secondChildID = SplitTree.firstLeafID(of: splitData.second) else { return }

        let divider = placeDividerView(
            key: .split(firstChildFirstLeafID: firstChildID, secondChildFirstLeafID: secondChildID, direction: direction),
            direction: direction,
            frame: frame,
            containingRect: splitRect,
            showsLine: style.drawsSeparatorLine
        )

        divider.onTargetRatioChange = { [weak self] targetRatio in
            guard let self else { return }
            self.onTargetRatioChange?(firstChildID, secondChildID, targetRatio, direction, splitRect)
        }
    }

    private func placeDividerView(
        key: DividerKey,
        direction: SplitDirection,
        frame: CGRect,
        containingRect: CGRect,
        showsLine: Bool
    ) -> SplitDividerView {
        let hitFrame = PaneLayoutGeometry.dividerHitFrame(separator: frame, direction: direction)

        let divider: SplitDividerView
        if let existing = dividerCache[key] {
            divider = existing
            divider.showsLine = showsLine
            divider.frame = hitFrame
            if divider.superview !== self {
                addSubview(divider)
            }
        } else {
            divider = SplitDividerView(direction: direction, showsLine: showsLine)
            divider.frame = hitFrame
            dividerCache[key] = divider
            addSubview(divider)
        }

        divider.containingRect = containingRect

        dividersUsedThisPass.insert(key)
        return divider
    }

    private func reapUnusedDividers() {
        for key in Array(dividerCache.keys) where !dividersUsedThisPass.contains(key) {
            dividerCache[key]?.removeFromSuperview()
            dividerCache.removeValue(forKey: key)
        }
        dividersUsedThisPass.removeAll()
    }

    private func removeOrphanedSurfaces() {
        let treeIDs = Set(currentTree.allLeafIDs())
        for subview in subviews {
            if let card = subview as? PaneCardView {
                let id = registry.id(for: card.scrollWrapper.surfaceView)
                if id == nil || !treeIDs.contains(id!) {
                    card.removeFromSuperview()
                    cards.removeValue(forKey: card.leafID)
                }
            } else if let surface = subview as? SurfaceView {
                let id = registry.id(for: surface)
                if id == nil || !treeIDs.contains(id!) {
                    subview.removeFromSuperview()
                }
            }
        }
        for id in cards.keys where !treeIDs.contains(id) {
            cards[id]?.removeFromSuperview()
            cards.removeValue(forKey: id)
        }
    }
}

// MARK: - SurfaceFocusHost

extension SplitContainerView: SurfaceFocusHost {
    func surfaceDidBecomeActive(_ surfaceView: SurfaceView) {
        guard let id = registry.id(for: surfaceView) else { return }
        guard activeLeafID != id else { return }
        activeLeafID = id
        applyActivePane()
        onActiveLeafChange?(id)
    }
}

// MARK: - MCP Apps dock placement

extension SplitContainerView {
    /// Shows `dockView` to the right of the leaf's terminal. Attaching the
    /// same view again is harmless; a different view replaces the leaf's
    /// dock and starts at the default width.
    func attachDock(_ dockView: NSView, toLeaf leafID: UUID) {
        if let existing = docks[leafID] ?? parkedDocks[leafID], existing !== dockView {
            existing.removeFromSuperview()
            dockWidths.removeValue(forKey: leafID)
        }
        parkedDocks.removeValue(forKey: leafID)
        docks[leafID] = dockView
        relayoutForDocks()
    }

    /// The leaf's attached dock. Nil while the leaf is out of the tree.
    func dockView(forLeaf leafID: UUID) -> NSView? {
        docks[leafID]
    }

    /// Fullscreen hides the terminal wrappers without zeroing their frames
    /// and gives the leaf's dock the whole container.
    func setFullscreen(_ isFullscreen: Bool, forLeaf leafID: UUID) {
        if isFullscreen {
            fullscreenLeafID = leafID
        } else if fullscreenLeafID == leafID {
            fullscreenLeafID = nil
        }
        relayoutForDocks()
    }

    /// Removes the leaf's dock for good (the view it showed was closed).
    func detachDock(fromLeaf leafID: UUID) {
        docks.removeValue(forKey: leafID)?.removeFromSuperview()
        parkedDocks.removeValue(forKey: leafID)
        dockWidths.removeValue(forKey: leafID)
        if fullscreenLeafID == leafID { fullscreenLeafID = nil }
        relayoutForDocks()
    }

    /// A leaf's dock width changed (a dock divider drag): lays the docks
    /// out again.
    func dockPreferredWidthDidChange() {
        relayoutForDocks()
    }
}
