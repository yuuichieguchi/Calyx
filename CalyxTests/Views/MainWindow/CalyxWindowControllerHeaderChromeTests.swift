import AppKit
import SwiftUI
import XCTest
@testable import Calyx

@MainActor
final class CalyxWindowControllerHeaderChromeTests: XCTestCase {

    private func makeController() -> (CalyxWindowController, CalyxWindow) {
        let tab = Tab(title: "Shell")
        let group = TabGroup(name: "Default", tabs: [tab], activeTabID: tab.id)
        let session = WindowSession(groups: [group], activeGroupID: group.id)
        let window = CalyxWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        let controller = CalyxWindowController(window: window, windowSession: session, restoring: true)
        return (controller, window)
    }

    private func notification(_ name: Notification.Name) -> Notification {
        Notification(name: name)
    }

    func test_fullScreenPresentationOptions_autoHideMenuBar_keepToolbarVisible() {
        let (controller, window) = makeController()
        let options = controller.window(window, willUseFullScreenPresentationOptions: [])
        XCTAssertTrue(options.contains(.fullScreen))
        XCTAssertTrue(options.contains(.autoHideMenuBar))
        XCTAssertFalse(options.contains(.autoHideToolbar))
    }

    func test_chromeState_startsWindowed() {
        let (controller, _) = makeController()
        XCTAssertFalse(controller.windowChromeState.isFullScreen)
    }

    func test_willEnterFullScreen_setsFullScreenAndKeepsClearingTheTrafficLights() throws {
        let (controller, _) = makeController()
        controller.windowWillEnterFullScreen(notification(NSWindow.willEnterFullScreenNotification))
        XCTAssertTrue(controller.windowChromeState.isFullScreen)
        let measured = try XCTUnwrap(controller.windowChromeState.trafficLightsTrailingX)
        XCTAssertGreaterThan(measured, 0)
        XCTAssertEqual(controller.windowChromeState.headerLayout.leadingClearance, measured)
    }

    func test_willExitFullScreen_clearsFullScreen() {
        let (controller, _) = makeController()
        controller.windowWillEnterFullScreen(notification(NSWindow.willEnterFullScreenNotification))
        controller.windowWillExitFullScreen(notification(NSWindow.willExitFullScreenNotification))
        XCTAssertFalse(controller.windowChromeState.isFullScreen)
        XCTAssertGreaterThan(controller.windowChromeState.headerLayout.leadingClearance, 0)
    }

    func test_didFailToEnterFullScreen_revertsToWindowed() {
        let (controller, window) = makeController()
        controller.windowWillEnterFullScreen(notification(NSWindow.willEnterFullScreenNotification))
        controller.windowDidFailToEnterFullScreen(window)
        XCTAssertFalse(controller.windowChromeState.isFullScreen)
    }

    func test_didFailToExitFullScreen_revertsToFullScreen() {
        let (controller, window) = makeController()
        controller.windowWillEnterFullScreen(notification(NSWindow.willEnterFullScreenNotification))
        controller.windowWillExitFullScreen(notification(NSWindow.willExitFullScreenNotification))
        controller.windowDidFailToExitFullScreen(window)
        XCTAssertTrue(controller.windowChromeState.isFullScreen)
    }
}
