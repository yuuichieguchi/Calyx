import AppKit

struct WindowHeaderLayout: Equatable, Sendable {

    static let height: CGFloat = 40
    static let fallbackTrafficLightsTrailingX: CGFloat = 72
    static let edgeSpacing: CGFloat = 12
    static let pillFontSize: CGFloat = 12
    static let pillVerticalPadding: CGFloat = 6

    static var pillHeight: CGFloat {
        let font = NSFont.systemFont(ofSize: pillFontSize, weight: .medium)
        return ceil(font.ascender - font.descender + font.leading) + pillVerticalPadding * 2
    }

    static var pillTop: CGFloat { ((height - pillHeight) / 2).rounded(.up) }
    static var pillBottom: CGFloat { pillTop + pillHeight }

    let leadingClearance: CGFloat
    let isFullScreen: Bool

    init(trafficLightsTrailingX: CGFloat?, isFullScreen: Bool) {
        self.isFullScreen = isFullScreen
        if let trafficLightsTrailingX, trafficLightsTrailingX > 0 {
            leadingClearance = trafficLightsTrailingX
        } else {
            leadingClearance = Self.fallbackTrafficLightsTrailingX
        }
    }

    var chipsLeading: CGFloat { leadingClearance + Self.edgeSpacing }

    static func chipsTrailingInset(style: PaneLayoutStyle) -> CGFloat {
        switch style {
        case .cards: return 0
        case .lines: return edgeSpacing
        }
    }

    func tabStripLeadingInset(sidebarVisible: Bool, style: PaneLayoutStyle) -> CGFloat {
        if !sidebarVisible {
            return leadingClearance + Self.edgeSpacing
        }
        switch style {
        case .cards: return PaneGap.visible
        case .lines: return TabBarContentView.horizontalInset
        }
    }
}
