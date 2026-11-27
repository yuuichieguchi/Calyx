import AppKit

struct PaneCardPalette: Equatable {
    let border: NSColor
    let fill: NSColor
    let title: NSColor
    let icon: NSColor

    static let initial = make(themeColor: ThemeColorPreset.original.color, terminalForeground: .white)

    static func make(themeColor: NSColor, terminalForeground: NSColor) -> PaneCardPalette {
        PaneCardPalette(
            border: GlassTheme.cardBorder(for: themeColor),
            fill: GlassTheme.cardFill(for: themeColor),
            title: terminalForeground.withAlphaComponent(0.85),
            icon: terminalForeground.withAlphaComponent(0.60)
        )
    }
}
