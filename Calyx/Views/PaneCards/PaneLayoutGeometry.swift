import AppKit

enum PaneLayoutStyle: Sendable, Equatable {
    case lines
    case cards

    var separatorThickness: CGFloat {
        switch self {
        case .lines: return 1
        case .cards: return PaneGap.visible
        }
    }

    var cornerRadius: CGFloat {
        switch self {
        case .lines: return 0
        case .cards: return 12
        }
    }

    var headerHeight: CGFloat {
        switch self {
        case .lines: return 0
        case .cards: return 28
        }
    }

    var drawsSeparatorLine: Bool { self == .lines }
    var snapsToPoints: Bool { self == .cards }
    var showsHeader: Bool { self == .cards }
}

enum PaneGap {
    static let visible: CGFloat = 12
}

struct PaneSplitRects: Equatable {
    let first: CGRect
    let separator: CGRect
    let second: CGRect
}

struct PaneCardInterior: Equatable {
    let header: CGRect?
    let terminal: CGRect
}

enum PaneLayoutGeometry {

    static let minPaneSize: CGFloat = 50

    static func outerInsets(cardTopFollowsHeaderPills: Bool, style: PaneLayoutStyle) -> NSEdgeInsets {
        switch style {
        case .lines:
            return NSEdgeInsetsZero
        case .cards:
            let gap = PaneGap.visible
            return NSEdgeInsets(
                top: cardsTopInset(cardTopFollowsHeaderPills: cardTopFollowsHeaderPills),
                left: gap,
                bottom: gap,
                right: gap
            )
        }
    }

    static func contentCardInsets(cardTopFollowsHeaderPills: Bool, style: PaneLayoutStyle) -> NSEdgeInsets? {
        switch style {
        case .lines:
            return nil
        case .cards:
            return outerInsets(cardTopFollowsHeaderPills: cardTopFollowsHeaderPills, style: style)
        }
    }

    static func sidebarCardInsets(cardTopFollowsHeaderPills: Bool, style: PaneLayoutStyle) -> NSEdgeInsets? {
        switch style {
        case .lines:
            return nil
        case .cards:
            let gap = PaneGap.visible
            return NSEdgeInsets(
                top: cardsTopInset(cardTopFollowsHeaderPills: cardTopFollowsHeaderPills),
                left: gap,
                bottom: gap,
                right: 0
            )
        }
    }

    private static func cardsTopInset(cardTopFollowsHeaderPills: Bool) -> CGFloat {
        guard cardTopFollowsHeaderPills else { return PaneGap.visible }
        return WindowHeaderLayout.pillBottom + WindowHeaderLayout.pillTop - WindowHeaderLayout.height
    }

    static func contentRect(bounds: CGRect, insets: NSEdgeInsets) -> CGRect {
        CGRect(
            x: bounds.minX + insets.left,
            y: bounds.minY + insets.top,
            width: max(0, bounds.width - insets.left - insets.right),
            height: max(0, bounds.height - insets.top - insets.bottom)
        )
    }

    static func splitRects(in rect: CGRect, ratio: Double, direction: SplitDirection, style: PaneLayoutStyle) -> PaneSplitRects {
        let thickness = style.separatorThickness
        switch direction {
        case .horizontal:
            let firstExtent = firstExtent(start: rect.minX, length: rect.width, ratio: ratio, style: style)
            let first = CGRect(x: rect.minX, y: rect.minY, width: firstExtent, height: rect.height)
            let separator = CGRect(x: first.maxX, y: rect.minY, width: thickness, height: rect.height)
            let second = CGRect(
                x: separator.maxX, y: rect.minY,
                width: max(rect.maxX - separator.maxX, minPaneSize), height: rect.height
            )
            return PaneSplitRects(first: first, separator: separator, second: second)
        case .vertical:
            let firstExtent = firstExtent(start: rect.minY, length: rect.height, ratio: ratio, style: style)
            let first = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: firstExtent)
            let separator = CGRect(x: rect.minX, y: first.maxY, width: rect.width, height: thickness)
            let second = CGRect(
                x: rect.minX, y: separator.maxY,
                width: rect.width, height: max(rect.maxY - separator.maxY, minPaneSize)
            )
            return PaneSplitRects(first: first, separator: separator, second: second)
        }
    }

    private static func firstExtent(start: CGFloat, length: CGFloat, ratio: Double, style: PaneLayoutStyle) -> CGFloat {
        let unsnapped = length * ratio - style.separatorThickness / 2
        let extent = style.snapsToPoints ? (start + unsnapped).rounded() - start : unsnapped
        return max(extent, minPaneSize)
    }

    static func dividerHitFrame(separator: CGRect, direction: SplitDirection) -> CGRect {
        let expansion = MCPAppDockLayout.dividerHitExpansion
        switch direction {
        case .horizontal:
            return separator.insetBy(dx: -expansion, dy: 0)
        case .vertical:
            return separator.insetBy(dx: 0, dy: -expansion)
        }
    }

    static func cardInterior(size: CGSize, style: PaneLayoutStyle) -> PaneCardInterior {
        let headerHeight = style.headerHeight
        guard style.showsHeader, size.height > headerHeight else {
            return PaneCardInterior(header: nil, terminal: CGRect(origin: .zero, size: size))
        }
        return PaneCardInterior(
            header: CGRect(x: 0, y: 0, width: size.width, height: headerHeight),
            terminal: CGRect(x: 0, y: headerHeight, width: size.width, height: size.height - headerHeight)
        )
    }

    static func singleTerminalSize(
        containerBounds: CGRect,
        insets: NSEdgeInsets,
        style: PaneLayoutStyle,
        configuredHorizontalPadding: HorizontalPadding = .zero,
        ghosttyHorizontalPadding: HorizontalPadding = .zero
    ) -> NSSize? {
        guard containerBounds.width > 0, containerBounds.height > 0 else { return nil }
        let rect = contentRect(bounds: containerBounds, insets: insets)
        let size = cardInterior(size: rect.size, style: style).terminal.size
        guard size.width > 0, size.height > 0 else { return nil }
        let padding = AdaptiveHorizontalPadding.appKitInsets(
            configured: configuredHorizontalPadding,
            ghosttyBaked: ghosttyHorizontalPadding,
            paneWidth: size.width,
            tabWidth: rect.width
        )
        return NSSize(
            width: max(min(size.width, 1), size.width - padding.total),
            height: size.height
        )
    }

    static func leafTerminalSizes(
        for tree: SplitTree,
        containerBounds: CGRect,
        insets: NSEdgeInsets,
        style: PaneLayoutStyle,
        configuredHorizontalPadding: HorizontalPadding = .zero,
        ghosttyHorizontalPadding: HorizontalPadding = .zero
    ) -> [UUID: NSSize] {
        guard containerBounds.width > 0, containerBounds.height > 0,
              let root = tree.root else { return [:] }
        let rect = contentRect(bounds: containerBounds, insets: insets)
        var result: [UUID: NSSize] = [:]
        collectLeafTerminalSizes(
            node: root,
            in: rect,
            tabWidth: rect.width,
            style: style,
            configuredHorizontalPadding: configuredHorizontalPadding,
            ghosttyHorizontalPadding: ghosttyHorizontalPadding,
            into: &result
        )
        return result
    }

    static func splitNewLeafTerminalSize(
        splitting targetLeafID: UUID,
        in tree: SplitTree,
        direction: SplitDirection,
        containerBounds: CGRect,
        insets: NSEdgeInsets,
        style: PaneLayoutStyle,
        configuredHorizontalPadding: HorizontalPadding = .zero,
        ghosttyHorizontalPadding: HorizontalPadding = .zero
    ) -> NSSize? {
        guard tree.allLeafIDs().contains(targetLeafID) else { return nil }
        let placeholderID = UUID()
        let (previewTree, _) = tree.insert(at: targetLeafID, direction: direction, newID: placeholderID)
        return leafTerminalSizes(
            for: previewTree,
            containerBounds: containerBounds,
            insets: insets,
            style: style,
            configuredHorizontalPadding: configuredHorizontalPadding,
            ghosttyHorizontalPadding: ghosttyHorizontalPadding
        )[placeholderID]
    }

    private static func collectLeafTerminalSizes(
        node: SplitNode,
        in rect: CGRect,
        tabWidth: CGFloat,
        style: PaneLayoutStyle,
        configuredHorizontalPadding: HorizontalPadding,
        ghosttyHorizontalPadding: HorizontalPadding,
        into result: inout [UUID: NSSize]
    ) {
        switch node {
        case .leaf(let id):
            let size = cardInterior(size: rect.size, style: style).terminal.size
            if size.width > 0, size.height > 0 {
                let padding = AdaptiveHorizontalPadding.appKitInsets(
                    configured: configuredHorizontalPadding,
                    ghosttyBaked: ghosttyHorizontalPadding,
                    paneWidth: size.width,
                    tabWidth: tabWidth
                )
                result[id] = NSSize(
                    width: max(min(size.width, 1), size.width - padding.total),
                    height: size.height
                )
            }
        case .split(let data):
            let rects = splitRects(in: rect, ratio: data.ratio, direction: data.direction, style: style)
            collectLeafTerminalSizes(
                node: data.first,
                in: rects.first,
                tabWidth: tabWidth,
                style: style,
                configuredHorizontalPadding: configuredHorizontalPadding,
                ghosttyHorizontalPadding: ghosttyHorizontalPadding,
                into: &result
            )
            collectLeafTerminalSizes(
                node: data.second,
                in: rects.second,
                tabWidth: tabWidth,
                style: style,
                configuredHorizontalPadding: configuredHorizontalPadding,
                ghosttyHorizontalPadding: ghosttyHorizontalPadding,
                into: &result
            )
        }
    }
}
