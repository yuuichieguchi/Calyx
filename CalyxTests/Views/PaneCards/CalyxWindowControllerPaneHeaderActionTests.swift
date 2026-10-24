import XCTest
import AppKit
@testable import Calyx

@MainActor
final class CalyxWindowControllerPaneHeaderActionTests: XCTestCase {

    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "com.calyx.tests.CalyxWindowControllerPaneHeaderActionTests-\(UUID().uuidString)"
        PaneAppearanceSettings._testUseSuite(named: suiteName)
    }

    override func tearDown() {
        PaneAppearanceSettings._testTeardownSuite(named: suiteName)
        super.tearDown()
    }

    private struct Fixture {
        let controller: CalyxWindowController
        let tab: Tab
        let firstID: UUID
        let secondID: UUID
    }

    private func makeFixture() -> Fixture {
        let registry = SurfaceRegistry()
        let firstID = UUID()
        let secondID = UUID()
        registry._testInsert(view: SurfaceView(frame: .zero), id: firstID)
        registry._testInsert(view: SurfaceView(frame: .zero), id: secondID)
        let (splitTree, _) = SplitTree(leafID: firstID).insert(at: firstID, direction: .horizontal, newID: secondID)
        let tab = Tab(splitTree: splitTree, registry: registry)
        let group = TabGroup(name: "Default", tabs: [tab], activeTabID: tab.id)
        let session = WindowSession(groups: [group], activeGroupID: group.id)
        let window = CalyxWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        let controller = CalyxWindowController(window: window, windowSession: session, restoring: true)
        return Fixture(controller: controller, tab: tab, firstID: firstID, secondID: secondID)
    }

    func test_toggleZoom_zoomsThenUnzooms() {
        let fixture = makeFixture()

        fixture.controller.handlePaneHeaderAction(.toggleZoom, leafID: fixture.secondID)
        XCTAssertEqual(fixture.tab.splitTree.zoomedLeafID, fixture.secondID)

        fixture.controller.handlePaneHeaderAction(.toggleZoom, leafID: fixture.secondID)
        XCTAssertNil(fixture.tab.splitTree.zoomedLeafID)
    }

    func test_unknownLeaf_isANoOp() {
        let fixture = makeFixture()
        let before = fixture.tab.splitTree

        for action in [PaneHeaderAction.toggleZoom, .splitRight, .splitDown, .close] {
            fixture.controller.handlePaneHeaderAction(action, leafID: UUID())
        }

        XCTAssertEqual(fixture.tab.splitTree, before)
    }

    func test_closeAndSplit_withoutGhosttyController_doNotCrashOrChangeTheTree() {
        let fixture = makeFixture()
        let before = fixture.tab.splitTree

        fixture.controller.handlePaneHeaderAction(.close, leafID: fixture.firstID)
        fixture.controller.handlePaneHeaderAction(.splitRight, leafID: fixture.firstID)
        fixture.controller.handlePaneHeaderAction(.splitDown, leafID: fixture.secondID)

        XCTAssertEqual(fixture.tab.splitTree, before)
    }

    func test_containerHeaderCallback_reachesTheController() throws {
        let fixture = makeFixture()
        let container = try XCTUnwrap(fixture.controller.splitContainer)
        let callback = try XCTUnwrap(container.onPaneHeaderAction)

        callback(fixture.firstID, .toggleZoom)

        XCTAssertEqual(fixture.tab.splitTree.zoomedLeafID, fixture.firstID)
    }

    func test_containerStyle_followsSettingAtConstructionAndOnChange() throws {
        assertStandardDefaultsUntouched(key: PaneAppearanceSettings.paneCardsKey) { _ in
            PaneAppearanceSettings.paneCardsEnabled = false
            let fixture = makeFixture()
            let container = fixture.controller.splitContainer
            XCTAssertEqual(container?.style, .lines)

            PaneAppearanceSettings.paneCardsEnabled = true
            XCTAssertEqual(fixture.controller.splitContainer?.style, .cards)

            PaneAppearanceSettings.paneCardsEnabled = false
            XCTAssertEqual(fixture.controller.splitContainer?.style, .lines)
        }
    }

    func test_containerStyle_defaultsToCards() {
        assertStandardDefaultsUntouched(key: PaneAppearanceSettings.paneCardsKey) { _ in
            let fixture = makeFixture()
            XCTAssertEqual(fixture.controller.splitContainer?.style, .cards)
        }
    }
}
