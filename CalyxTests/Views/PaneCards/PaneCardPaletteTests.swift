import AppKit
import XCTest
@testable import Calyx

final class PaneCardPaletteTests: XCTestCase {

    func test_make_isDeterministic() {
        XCTAssertEqual(
            PaneCardPalette.make(terminalForeground: .white),
            PaneCardPalette.make(terminalForeground: .white)
        )
    }

    func test_make_followsTheForeground() {
        let light = PaneCardPalette.make(terminalForeground: .white)
        let dark = PaneCardPalette.make(terminalForeground: .black)
        XCTAssertNotEqual(light, dark)
        XCTAssertNotEqual(light.border, dark.border)
        XCTAssertNotEqual(light.title, dark.title)
        XCTAssertNotEqual(light.icon, dark.icon)
    }
}
