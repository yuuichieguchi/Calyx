import AppKit
import XCTest
@testable import Calyx

@MainActor
final class TabBarWheelBridgeTitlebarTests: XCTestCase {

    private func makeController(tabCount: Int) -> (CalyxWindowController, CalyxWindow) {
        let tabs = (0..<tabCount).map { Tab(title: "Shell \($0)") }
        let group = TabGroup(name: "Default", tabs: tabs, activeTabID: tabs[0].id)
        let session = WindowSession(groups: [group], activeGroupID: group.id)
        let window = CalyxWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        let controller = CalyxWindowController(window: window, windowSession: session, restoring: true)
        window.setFrameOrigin(.zero)
        window.contentView?.superview?.layoutSubtreeIfNeeded()
        return (controller, window)
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    private func verticalScrollEvent(deltaY: Int32, atScreenPoint point: NSPoint) throws -> NSEvent {
        let cgEvent = try XCTUnwrap(CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 2,
            wheel1: deltaY,
            wheel2: 0,
            wheel3: 0
        ))
        let screenHeight = NSScreen.screens.first?.frame.height ?? 0
        cgEvent.location = CGPoint(x: point.x, y: screenHeight - point.y)
        return try XCTUnwrap(NSEvent(cgEvent: cgEvent))
    }

    func test_verticalWheelOverTitlebarTabStrip_scrollsTheTabStripHorizontally() throws {
        let (controller, window) = makeController(tabCount: 30)
        let header = try XCTUnwrap(controller.headerHostingView)
        header.layoutSubtreeIfNeeded()

        let headerViews = descendants(of: header)
        let scrollView = try XCTUnwrap(headerViews.compactMap { $0 as? NSScrollView }.first)
        let documentView = try XCTUnwrap(scrollView.documentView)
        scrollView.contentView.setBoundsOrigin(.zero)
        XCTAssertGreaterThan(documentView.bounds.width, scrollView.contentView.bounds.width)

        let bridge = try XCTUnwrap(headerViews.compactMap { $0 as? WheelBridgeView }.first)

        let centerInWindow = scrollView.convert(
            NSPoint(x: scrollView.bounds.midX, y: scrollView.bounds.midY),
            to: nil
        )
        let centerOnScreen = window.convertPoint(toScreen: centerInWindow)
        let event = try verticalScrollEvent(deltaY: -20, atScreenPoint: centerOnScreen)
        XCTAssertGreaterThan(abs(event.scrollingDeltaY), abs(event.scrollingDeltaX))

        let result = bridge.handleScrollWheel(event)

        XCTAssertNil(result)
        XCTAssertGreaterThan(scrollView.contentView.bounds.origin.x, 0)
    }
}
