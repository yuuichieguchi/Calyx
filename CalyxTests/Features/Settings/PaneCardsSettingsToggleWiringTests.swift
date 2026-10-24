import XCTest
import AppKit
@testable import Calyx

@MainActor
final class PaneCardsSettingsToggleWiringTests: XCTestCase {

    private func appearancePaneView() throws -> NSView {
        let tabViewController = try XCTUnwrap(
            SettingsWindowController.shared.window?.contentViewController as? NSTabViewController
        )
        let appearanceIndex = try XCTUnwrap(SettingsPane.allCases.firstIndex(of: .appearance))
        return try XCTUnwrap(tabViewController.tabViewItems[appearanceIndex].viewController?.view)
    }

    private func findSwitch(identifier: String, in view: NSView) -> NSSwitch? {
        for subview in view.subviews {
            if let toggleSwitch = subview as? NSSwitch, toggleSwitch.accessibilityIdentifier() == identifier {
                return toggleSwitch
            }
            if let found = findSwitch(identifier: identifier, in: subview) {
                return found
            }
        }
        return nil
    }

    func test_paneCardsSwitch_existsWithTargetAndActionWired() throws {
        let toggleSwitch = try XCTUnwrap(
            findSwitch(identifier: AccessibilityID.Settings.paneCardsSwitch, in: try appearancePaneView())
        )
        XCTAssertTrue(toggleSwitch.target === SettingsWindowController.shared)
        XCTAssertEqual(toggleSwitch.action, Selector(("paneCardsDidChange:")))
    }

    func test_paneCardsRow_belongsToAppearance_rightAfterSmoothScrolling() throws {
        XCTAssertEqual(SettingsRow.paneCards.pane, .appearance)
        let allCases = SettingsRow.allCases
        let smoothScrollingIndex = try XCTUnwrap(allCases.firstIndex(of: .smoothScrolling))
        let paneCardsIndex = try XCTUnwrap(allCases.firstIndex(of: .paneCards))
        XCTAssertEqual(paneCardsIndex, smoothScrollingIndex + 1)
    }
}
