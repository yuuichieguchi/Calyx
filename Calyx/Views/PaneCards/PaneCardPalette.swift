import AppKit

struct PaneCardPalette: Equatable {
    let border: NSColor
    let title: NSColor
    let icon: NSColor

    static let initial = make(terminalForeground: .white)

    static func make(terminalForeground: NSColor) -> PaneCardPalette {
        PaneCardPalette(
            border: terminalForeground.withAlphaComponent(0.18),
            title: terminalForeground.withAlphaComponent(0.85),
            icon: terminalForeground.withAlphaComponent(0.60)
        )
    }
}
