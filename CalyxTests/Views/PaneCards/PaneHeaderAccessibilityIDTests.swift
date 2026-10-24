import XCTest
@testable import Calyx

final class PaneHeaderAccessibilityIDTests: XCTestCase {

    func test_paneHeaderIdentifiers() {
        let id = UUID(uuidString: "00000000-0000-0000-0000-0000000000AB")!
        let base = "calyx.paneHeader.00000000-0000-0000-0000-0000000000AB"
        XCTAssertEqual(AccessibilityID.PaneHeader.container(id), base)
        XCTAssertEqual(AccessibilityID.PaneHeader.title(id), base + ".title")
        XCTAssertEqual(AccessibilityID.PaneHeader.splitRightButton(id), base + ".splitRightButton")
        XCTAssertEqual(AccessibilityID.PaneHeader.splitDownButton(id), base + ".splitDownButton")
        XCTAssertEqual(AccessibilityID.PaneHeader.zoomButton(id), base + ".zoomButton")
        XCTAssertEqual(AccessibilityID.PaneHeader.closeButton(id), base + ".closeButton")
    }

    func test_paneCardsSwitchIdentifier() {
        XCTAssertEqual(AccessibilityID.Settings.paneCardsSwitch, "calyx.settings.appearance.paneCardsSwitch")
    }
}
