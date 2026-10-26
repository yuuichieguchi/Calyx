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
}
