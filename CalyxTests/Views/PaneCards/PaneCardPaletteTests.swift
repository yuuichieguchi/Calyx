import AppKit
import XCTest
@testable import Calyx

final class PaneCardPaletteTests: XCTestCase {

    func test_make_isDeterministic() {
        XCTAssertEqual(
            PaneCardPalette.make(themeColor: .black, terminalForeground: .white),
            PaneCardPalette.make(themeColor: .black, terminalForeground: .white)
        )
    }

    func test_make_borderDerivesFromThemeColor() {
        let navy = NSColor(hue: 0.62, saturation: 0.8, brightness: 0.12, alpha: 1)
        let palette = PaneCardPalette.make(themeColor: navy, terminalForeground: .white)
        XCTAssertEqual(palette.border, GlassTheme.cardBorder(for: navy))
    }

    func test_make_borderIgnoresTerminalForeground() {
        let light = PaneCardPalette.make(themeColor: .black, terminalForeground: .white)
        let dark = PaneCardPalette.make(themeColor: .black, terminalForeground: .black)
        XCTAssertEqual(light.border, dark.border)
    }

    func test_make_borderFollowsThemeColor() {
        let dark = PaneCardPalette.make(themeColor: .black, terminalForeground: .white)
        let light = PaneCardPalette.make(themeColor: .white, terminalForeground: .white)
        XCTAssertNotEqual(dark.border, light.border)
    }

    func test_make_titleAndIconFollowTheForeground() {
        let palette = PaneCardPalette.make(themeColor: .black, terminalForeground: .systemRed)
        XCTAssertEqual(palette.title, NSColor.systemRed.withAlphaComponent(0.85))
        XCTAssertEqual(palette.icon, NSColor.systemRed.withAlphaComponent(0.60))
    }

    func test_initial_usesOriginalPresetAndWhiteForeground() {
        XCTAssertEqual(
            PaneCardPalette.initial,
            PaneCardPalette.make(themeColor: ThemeColorPreset.original.color, terminalForeground: .white)
        )
    }

    func test_make_fillDerivesFromThemeColor() {
        let navy = NSColor(hue: 0.62, saturation: 0.8, brightness: 0.12, alpha: 1)
        let palette = PaneCardPalette.make(themeColor: navy, terminalForeground: .white)
        XCTAssertEqual(palette.fill, GlassTheme.cardFill(for: navy))
    }

    func test_equality_includesFill() {
        let border = GlassTheme.cardBorder(for: .black)
        let first = PaneCardPalette(border: border, fill: GlassTheme.cardFill(for: .black), title: .white, icon: .white)
        let second = PaneCardPalette(border: border, fill: GlassTheme.cardFill(for: .white), title: .white, icon: .white)
        XCTAssertNotEqual(first, second)
    }
}
