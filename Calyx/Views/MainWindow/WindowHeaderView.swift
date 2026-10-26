import SwiftUI

struct WindowHeaderView<TabStrip: View>: View {
    let showsChips: Bool
    let sidebarWidth: CGFloat
    @Binding var sidebarMode: SidebarMode
    let layout: WindowHeaderLayout
    let paneLayoutStyle: PaneLayoutStyle
    let isInteractive: Bool
    @ViewBuilder let tabStrip: () -> TabStrip

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var pillAlignment: Alignment {
        switch paneLayoutStyle {
        case .lines: return .center
        case .cards: return .top
        }
    }

    private var pillTopPadding: CGFloat {
        switch paneLayoutStyle {
        case .lines: return 0
        case .cards: return WindowHeaderLayout.pillTop
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            if showsChips {
                SidebarModeChipsView(sidebarMode: $sidebarMode)
                    .frame(height: WindowHeaderLayout.pillHeight)
                    .padding(.top, pillTopPadding)
                    .padding(.leading, layout.chipsLeading)
                    .padding(.trailing, WindowHeaderLayout.chipsTrailingInset(style: paneLayoutStyle))
                    .frame(width: sidebarWidth, height: WindowHeaderLayout.height, alignment: pillAlignment)
            }
            tabStrip()
                .frame(maxWidth: .infinity)
        }
        .frame(height: WindowHeaderLayout.height)
        .modifier(ChromeSchemeModifier(reduceTransparency: reduceTransparency))
        .allowsHitTesting(isInteractive)
    }
}

struct ChromeSchemeModifier: ViewModifier {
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
