import AppKit
import XCTest
@testable import Calyx

@MainActor
final class CalyxWindowHeaderChromeTests: XCTestCase {

    private func makeWindow() -> CalyxWindow {
        let window = CalyxWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentView?.superview?.layoutSubtreeIfNeeded()
        return window
    }

    func test_toolbar_isTheFixedCalyxHeaderToolbar() throws {
        let window = makeWindow()
        let toolbar = try XCTUnwrap(window.toolbar)
        XCTAssertEqual(toolbar.identifier, "CalyxWindowHeader")
        XCTAssertFalse(toolbar.allowsUserCustomization)
        XCTAssertFalse(toolbar.allowsDisplayModeCustomization)
        XCTAssertFalse(toolbar.autosavesConfiguration)
    }

    func test_toolbarStyleAndSeparator() {
        let window = makeWindow()
        XCTAssertEqual(window.toolbarStyle, .unifiedCompact)
        XCTAssertEqual(window.titlebarSeparatorStyle, .none)
    }

    func test_titlebarHeight_isTheHeaderHeight() {
        let window = makeWindow()
        XCTAssertEqual(window.frame.height - window.contentLayoutRect.height, WindowHeaderLayout.height, accuracy: 0.5)
        XCTAssertEqual(window.frame.height - window.contentLayoutRect.height, 40, accuracy: 0.5)
    }

    func test_zoomButton_isVerticallyCenteredInTheHeader() throws {
        let window = makeWindow()
        let zoom = try XCTUnwrap(window.standardWindowButton(.zoomButton))
        let rectInWindow = zoom.convert(zoom.bounds, to: nil)
        let midYFromTop = window.frame.height - rectInWindow.midY
        XCTAssertEqual(midYFromTop, 20, accuracy: 0.5)
    }

    func test_toggleToolbarShown_keepsToolbarVisible() throws {
        let window = makeWindow()
        window.toggleToolbarShown(nil)
        XCTAssertEqual(window.toolbar?.isVisible, true)
        window.toggleToolbarShown(nil)
        XCTAssertEqual(window.toolbar?.isVisible, true)
    }

    func test_validateMenuItem_disablesToolbarItems() {
        let window = makeWindow()
        let toggle = NSMenuItem(title: "Hide Toolbar", action: #selector(NSWindow.toggleToolbarShown(_:)), keyEquivalent: "")
        let customize = NSMenuItem(title: "Customize Toolbar", action: #selector(NSWindow.runToolbarCustomizationPalette(_:)), keyEquivalent: "")
        XCTAssertFalse(window.validateMenuItem(toggle))
        XCTAssertFalse(window.validateMenuItem(customize))
    }
}
