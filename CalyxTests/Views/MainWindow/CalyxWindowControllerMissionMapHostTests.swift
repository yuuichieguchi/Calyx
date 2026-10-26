import AppKit
import SwiftUI
import XCTest
@testable import Calyx

@MainActor
final class CalyxWindowControllerMissionMapHostTests: XCTestCase {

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

    private func contentSubviews(of window: NSWindow) throws -> [NSView] {
        try XCTUnwrap(window.contentView).subviews
    }

    private func mainHostingIndex(in window: NSWindow) throws -> Int {
        let subviews = try contentSubviews(of: window)
        let indices = subviews.indices.filter { subviews[$0] is NSHostingView<MainContentView> }
        XCTAssertEqual(indices.count, 1)
        return try XCTUnwrap(indices.first)
    }

    private func isDescendant(_ view: NSView?, of ancestor: NSView) -> Bool {
        var current = view
        while let candidate = current {
            if candidate === ancestor { return true }
            current = candidate.superview
        }
        return false
    }

    func test_missionMapHostingView_isAbsentBeforeTheMapIsShown() {
        let (controller, _) = makeController()
        XCTAssertNil(controller.missionMapHostingView)
    }

    func test_showMissionMap_stacksMapHostingViewAboveTheMainHostingView() throws {
        let (controller, window) = makeController()
        controller.showMissionMap()
        let mapHost = try XCTUnwrap(controller.missionMapHostingView)
        let subviews = try contentSubviews(of: window)
        let mapIndex = try XCTUnwrap(subviews.firstIndex { $0 === mapHost })
        XCTAssertGreaterThan(mapIndex, try mainHostingIndex(in: window))
        XCTAssertFalse(mapHost.isHidden)
    }

    private func mainHostingView(in window: NSWindow) throws -> NSHostingView<MainContentView> {
        let subviews = try contentSubviews(of: window)
        return try XCTUnwrap(subviews[try mainHostingIndex(in: window)] as? NSHostingView<MainContentView>)
    }

    private func settleLayout(of window: NSWindow) {
        for _ in 0..<5 {
            window.contentView?.superview?.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date())
        }
    }

    private func recoveryBarHeight(for controller: CalyxWindowController) -> CGFloat {
        NSHostingView(rootView: RecoveryBarView(model: controller.recoveryBarModel)).fittingSize.height
    }

    private func expectedMapFrame(in window: NSWindow, barHeight: CGFloat) throws -> NSRect {
        let contentView = try XCTUnwrap(window.contentView)
        let topInset = try mainHostingView(in: window).safeAreaInsets.top
        let bounds = contentView.bounds
        let height = bounds.height - topInset - barHeight
        let originY = contentView.isFlipped ? bounds.minY + topInset + barHeight : bounds.minY
        return NSRect(x: bounds.minX, y: originY, width: bounds.width, height: height)
    }

    private func assertFrame(_ actual: NSRect, equals expected: NSRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.minX, expected.minX, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(actual.minY, expected.minY, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(actual.width, expected.width, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(actual.height, expected.height, accuracy: 0.5, file: file, line: line)
    }

    func test_showMissionMap_barHidden_mapHostingViewCoversContentBelowTheTitlebarSafeArea() throws {
        let (controller, window) = makeController()
        controller.recoveryBarModel.updateHasPreservedSessionSnapshot(false)
        controller.showMissionMap()
        settleLayout(of: window)
        let mapHost = try XCTUnwrap(controller.missionMapHostingView)
        XCTAssertGreaterThan(try mainHostingView(in: window).safeAreaInsets.top, 0)
        assertFrame(mapHost.frame, equals: try expectedMapFrame(in: window, barHeight: 0))
    }

    func test_showMissionMap_barShown_mapHostingViewEndsAtTheBottomOfTheRecoveryBar() throws {
        let (controller, window) = makeController()
        controller.recoveryBarModel.updateHasPreservedSessionSnapshot(true)
        settleLayout(of: window)
        controller.showMissionMap()
        settleLayout(of: window)
        let mapHost = try XCTUnwrap(controller.missionMapHostingView)
        let barHeight = recoveryBarHeight(for: controller)
        XCTAssertGreaterThan(barHeight, 0)
        assertFrame(mapHost.frame, equals: try expectedMapFrame(in: window, barHeight: barHeight))
    }

    func test_mapShown_thenBarShown_mapHostingViewShrinksBelowTheRecoveryBar() throws {
        let (controller, window) = makeController()
        controller.showMissionMap()
        settleLayout(of: window)
        controller.recoveryBarModel.updateHasPreservedSessionSnapshot(true)
        settleLayout(of: window)
        let mapHost = try XCTUnwrap(controller.missionMapHostingView)
        assertFrame(mapHost.frame, equals: try expectedMapFrame(in: window, barHeight: recoveryBarHeight(for: controller)))
    }

    func test_mapShown_thenBarDismissed_mapHostingViewGrowsBackToTheTitlebarSafeArea() throws {
        let (controller, window) = makeController()
        controller.recoveryBarModel.updateHasPreservedSessionSnapshot(true)
        settleLayout(of: window)
        controller.showMissionMap()
        settleLayout(of: window)
        controller.recoveryBarModel.dismiss()
        settleLayout(of: window)
        let mapHost = try XCTUnwrap(controller.missionMapHostingView)
        assertFrame(mapHost.frame, equals: try expectedMapFrame(in: window, barHeight: 0))
    }

    func test_mapShown_windowResize_mapHostingViewKeepsCoveringTheOverlayArea() throws {
        let (controller, window) = makeController()
        controller.recoveryBarModel.updateHasPreservedSessionSnapshot(true)
        controller.showMissionMap()
        settleLayout(of: window)
        window.setContentSize(NSSize(width: 1000, height: 700))
        settleLayout(of: window)
        let mapHost = try XCTUnwrap(controller.missionMapHostingView)
        assertFrame(mapHost.frame, equals: try expectedMapFrame(in: window, barHeight: recoveryBarHeight(for: controller)))
    }

    func test_showMissionMap_barShown_hitTestInsideTheRecoveryBarMissesTheMapHostingView() throws {
        let (controller, window) = makeController()
        controller.recoveryBarModel.updateHasPreservedSessionSnapshot(true)
        controller.showMissionMap()
        settleLayout(of: window)
        let contentView = try XCTUnwrap(window.contentView)
        let mapHost = try XCTUnwrap(controller.missionMapHostingView)
        let topInset = try mainHostingView(in: window).safeAreaInsets.top
        let barHeight = recoveryBarHeight(for: controller)
        let distanceFromTop = topInset + barHeight / 2
        let y = contentView.isFlipped ? distanceFromTop : contentView.bounds.maxY - distanceFromTop
        let pointInBar = NSPoint(x: contentView.bounds.midX, y: y)
        let hit = contentView.superview?.hitTest(contentView.convert(pointInBar, to: contentView.superview))
        XCTAssertNotNil(hit)
        XCTAssertFalse(isDescendant(hit, of: mapHost))
    }

    func test_showMissionMap_hitTestInsideTheTitlebarBandMissesTheMapHostingView() throws {
        let (controller, window) = makeController()
        controller.showMissionMap()
        settleLayout(of: window)
        let contentView = try XCTUnwrap(window.contentView)
        let mapHost = try XCTUnwrap(controller.missionMapHostingView)
        let topInset = try mainHostingView(in: window).safeAreaInsets.top
        let y = contentView.isFlipped ? topInset / 2 : contentView.bounds.maxY - topInset / 2
        let hit = contentView.hitTest(contentView.convert(NSPoint(x: contentView.bounds.midX, y: y), to: contentView.superview))
        XCTAssertFalse(isDescendant(hit, of: mapHost))
    }

    func test_dismissMissionMap_removesTheMapHostingView() throws {
        let (controller, window) = makeController()
        controller.showMissionMap()
        let mapHost = try XCTUnwrap(controller.missionMapHostingView)
        controller.dismissMissionMap(restoresFocus: false)
        let stillShown = try contentSubviews(of: window).contains { $0 === mapHost } && !mapHost.isHidden
        XCTAssertFalse(stillShown)
        let contentView = try XCTUnwrap(window.contentView)
        let hit = contentView.hitTest(NSPoint(x: contentView.bounds.midX, y: contentView.bounds.midY))
        XCTAssertFalse(isDescendant(hit, of: mapHost))
    }

    func test_recreateHostingView_whileMapShown_keepsMapHostingViewAboveTheNewMainHostingView() throws {
        let (controller, window) = makeController()
        controller.showMissionMap()
        controller.recreateHostingView()
        let mapHost = try XCTUnwrap(controller.missionMapHostingView)
        let subviews = try contentSubviews(of: window)
        let mapIndex = try XCTUnwrap(subviews.firstIndex { $0 === mapHost })
        XCTAssertGreaterThan(mapIndex, try mainHostingIndex(in: window))
        XCTAssertFalse(mapHost.isHidden)
    }

    func test_showMissionMap_hitTestAtContentCentreLandsInTheMapHostingView() throws {
        let (controller, window) = makeController()
        controller.showMissionMap()
        let contentView = try XCTUnwrap(window.contentView)
        contentView.layoutSubtreeIfNeeded()
        let mapHost = try XCTUnwrap(controller.missionMapHostingView)
        let centre = NSPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
        let hit = contentView.superview?.hitTest(contentView.convert(centre, to: contentView.superview))
        XCTAssertTrue(isDescendant(hit, of: mapHost))
    }

    func test_showMissionMap_mainHostingViewNoLongerHostsTheMap() throws {
        let (controller, window) = makeController()
        controller.showMissionMap()
        let subviews = try contentSubviews(of: window)
        let main = try XCTUnwrap(subviews[try mainHostingIndex(in: window)] as? NSHostingView<MainContentView>)
        main.layoutSubtreeIfNeeded()
        let centre = NSPoint(x: main.bounds.midX, y: main.bounds.midY)
        let mapHost = try XCTUnwrap(controller.missionMapHostingView)
        XCTAssertFalse(isDescendant(main.hitTest(main.convert(centre, to: main.superview)), of: mapHost))
    }
}
