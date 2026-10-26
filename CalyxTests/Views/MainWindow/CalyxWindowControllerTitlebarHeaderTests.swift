import AppKit
import SwiftUI
import XCTest
@testable import Calyx

@MainActor
final class CalyxWindowControllerTitlebarHeaderTests: XCTestCase {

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
        window.contentView?.superview?.layoutSubtreeIfNeeded()
        return (controller, window)
    }

    private func titlebarView(of window: NSWindow) throws -> NSView {
        let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
        return try XCTUnwrap(close.superview)
    }

    private func headerHostingView(of controller: CalyxWindowController) throws -> NSView {
        try XCTUnwrap(controller.headerHostingView)
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    private func mainHostingViews(in window: NSWindow) throws -> [NSHostingView<MainContentView>] {
        let contentView = try XCTUnwrap(window.contentView)
        return contentView.subviews.compactMap { $0 as? NSHostingView<MainContentView> }
    }

    private func hasEdgeConstraint(_ attribute: NSLayoutConstraint.Attribute, between header: NSView, and titlebar: NSView) -> Bool {
        let candidates = titlebar.constraints + header.constraints + (titlebar.superview?.constraints ?? [])
        return candidates.contains { constraint in
            guard constraint.isActive, constraint.relation == .equal, constraint.constant == 0, constraint.multiplier == 1 else { return false }
            let first = constraint.firstItem as AnyObject?
            let second = constraint.secondItem as AnyObject?
            let pairs = (first === header && second === titlebar) || (first === titlebar && second === header)
            return pairs && constraint.firstAttribute == attribute && constraint.secondAttribute == attribute
        }
    }

    private func headerViewCount(in titlebar: NSView, header: NSView) -> Int {
        titlebar.subviews.filter { type(of: $0) == type(of: header) }.count
    }

    func test_setup_installsHeaderHostingViewInTheTitlebarView() throws {
        let (controller, window) = makeController()
        let header = try headerHostingView(of: controller)
        XCTAssertTrue(header.superview === (try titlebarView(of: window)))
    }

    func test_headerHostingView_isNotInTheContentView() throws {
        let (controller, window) = makeController()
        let header = try headerHostingView(of: controller)
        let contentView = try XCTUnwrap(window.contentView)
        XCTAssertFalse(header.isDescendant(of: contentView))
    }

    func test_headerHostingView_usesAutoLayout() throws {
        let (controller, _) = makeController()
        XCTAssertFalse(try headerHostingView(of: controller).translatesAutoresizingMaskIntoConstraints)
    }

    func test_headerHostingView_isPinnedToAllTitlebarEdges() throws {
        let (controller, window) = makeController()
        let header = try headerHostingView(of: controller)
        let titlebar = try titlebarView(of: window)
        XCTAssertTrue(hasEdgeConstraint(.leading, between: header, and: titlebar))
        XCTAssertTrue(hasEdgeConstraint(.trailing, between: header, and: titlebar))
        XCTAssertTrue(hasEdgeConstraint(.top, between: header, and: titlebar))
        XCTAssertTrue(hasEdgeConstraint(.bottom, between: header, and: titlebar))
    }

    func test_headerHostingView_fillsTheFortyPointTitlebarBand() throws {
        let (controller, window) = makeController()
        let header = try headerHostingView(of: controller)
        let titlebar = try titlebarView(of: window)
        titlebar.layoutSubtreeIfNeeded()
        XCTAssertEqual(header.frame, titlebar.bounds)
        XCTAssertEqual(header.frame.height, 40, accuracy: 0.5)
        XCTAssertEqual(header.frame.width, window.frame.width, accuracy: 0.5)
    }

    func test_headerHostingView_isBelowTheTrafficLightsInZOrder() throws {
        let (controller, window) = makeController()
        let header = try headerHostingView(of: controller)
        let titlebar = try titlebarView(of: window)
        let headerIndex = try XCTUnwrap(titlebar.subviews.firstIndex { $0 === header })
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            let button = try XCTUnwrap(window.standardWindowButton(kind))
            let buttonIndex = try XCTUnwrap(titlebar.subviews.firstIndex { $0 === button })
            XCTAssertLessThan(headerIndex, buttonIndex)
        }
    }

    func test_setup_installsExactlyOneHeaderView() throws {
        let (controller, window) = makeController()
        let header = try headerHostingView(of: controller)
        XCTAssertEqual(headerViewCount(in: try titlebarView(of: window), header: header), 1)
    }

    func test_recreateHostingView_keepsExactlyOneHeaderViewInTheTitlebar() throws {
        let (controller, window) = makeController()
        controller.recreateHostingView()
        controller.recreateHostingView()
        let header = try headerHostingView(of: controller)
        let titlebar = try titlebarView(of: window)
        XCTAssertTrue(header.superview === titlebar)
        XCTAssertEqual(headerViewCount(in: titlebar, header: header), 1)
        XCTAssertTrue(hasEdgeConstraint(.leading, between: header, and: titlebar))
        XCTAssertTrue(hasEdgeConstraint(.bottom, between: header, and: titlebar))
    }

    func test_setup_mainHostingViewIsPlainAndKeepsTheSafeArea() throws {
        let (_, window) = makeController()
        let hostingViews = try mainHostingViews(in: window)
        XCTAssertEqual(hostingViews.count, 1)
        let hosting = try XCTUnwrap(hostingViews.first)
        XCTAssertTrue(type(of: hosting) == NSHostingView<MainContentView>.self)
        XCTAssertEqual(hosting.safeAreaRegions, .all)
    }

    func test_recreateHostingView_mainHostingViewIsPlainAndKeepsTheSafeArea() throws {
        let (controller, window) = makeController()
        let old = try XCTUnwrap(try mainHostingViews(in: window).first)
        controller.recreateHostingView()
        let hostingViews = try mainHostingViews(in: window)
        XCTAssertEqual(hostingViews.count, 1)
        let hosting = try XCTUnwrap(hostingViews.first)
        XCTAssertFalse(hosting === old)
        XCTAssertTrue(type(of: hosting) == NSHostingView<MainContentView>.self)
        XCTAssertEqual(hosting.safeAreaRegions, .all)
    }

    func test_mainHostingView_contentStartsBelowTheHeaderBand() throws {
        let (_, window) = makeController()
        let hosting = try XCTUnwrap(try mainHostingViews(in: window).first)
        hosting.layoutSubtreeIfNeeded()
        XCTAssertEqual(hosting.safeAreaInsets.top, 40, accuracy: 0.5)
    }

    func test_headerContainsTabClickContainers() throws {
        let (controller, _) = makeController()
        let header = try headerHostingView(of: controller)
        header.layoutSubtreeIfNeeded()
        XCTAssertFalse(descendants(of: header).compactMap { $0 as? ClickContainerNSView }.isEmpty)
    }

    func test_tabClickContainersInHeader_doNotMoveTheWindowAndAcceptFirstMouse() throws {
        let (controller, _) = makeController()
        let header = try headerHostingView(of: controller)
        header.layoutSubtreeIfNeeded()
        let containers = descendants(of: header).compactMap { $0 as? ClickContainerNSView }
        XCTAssertFalse(containers.isEmpty)
        for container in containers {
            XCTAssertFalse(container.mouseDownCanMoveWindow)
            XCTAssertTrue(container.acceptsFirstMouse(for: nil))
            let inner = try XCTUnwrap(container.hostingView)
            XCTAssertFalse(inner.mouseDownCanMoveWindow)
            XCTAssertTrue(inner.acceptsFirstMouse(for: nil))
        }
    }

    func test_clickContainer_doesNotMoveTheWindowAndAcceptsFirstMouse() {
        let container = ClickContainerNSView()
        XCTAssertFalse(container.mouseDownCanMoveWindow)
        XCTAssertTrue(container.acceptsFirstMouse(for: nil))
    }

    func test_headerHostingView_isHitTestableWhenMissionMapHidden() throws {
        let (controller, _) = makeController()
        let header = try headerHostingView(of: controller)
        let center = NSPoint(x: header.frame.midX, y: header.frame.midY)
        XCTAssertNotNil(header.hitTest(center))
    }

    func test_showMissionMap_makesHeaderNotHitTestable() throws {
        let (controller, _) = makeController()
        controller.showMissionMap()
        let header = try headerHostingView(of: controller)
        header.layoutSubtreeIfNeeded()
        let center = NSPoint(x: header.frame.midX, y: header.frame.midY)
        XCTAssertNil(header.hitTest(center))
    }

    func test_dismissMissionMap_restoresHeaderHitTesting() throws {
        let (controller, _) = makeController()
        controller.showMissionMap()
        controller.dismissMissionMap(restoresFocus: false)
        let header = try headerHostingView(of: controller)
        header.layoutSubtreeIfNeeded()
        let center = NSPoint(x: header.frame.midX, y: header.frame.midY)
        XCTAssertNotNil(header.hitTest(center))
    }
}
