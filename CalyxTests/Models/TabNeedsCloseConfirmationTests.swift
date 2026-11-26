import XCTest
import AppKit
@testable import Calyx

@MainActor
final class TabNeedsCloseConfirmationTests: XCTestCase {

    private func makeTwoPaneTab() -> (tab: Tab, first: UUID, second: UUID) {
        let registry = SurfaceRegistry()
        let first = UUID()
        let second = UUID()
        registry._testInsert(view: SurfaceView(frame: .zero), id: first)
        registry._testInsert(view: SurfaceView(frame: .zero), id: second)
        let root = SplitNode.split(SplitData(
            direction: .horizontal, ratio: 0.5, first: .leaf(id: first), second: .leaf(id: second)
        ))
        let tab = Tab(splitTree: SplitTree(root: root, focusedLeafID: first), registry: registry)
        return (tab, first, second)
    }

    func test_registry_needsConfirmQuit_defaultsToFalse() {
        let fixture = makeTwoPaneTab()
        XCTAssertFalse(fixture.tab.registry.needsConfirmQuit(fixture.first))
    }

    func test_registry_needsConfirmQuit_reflectsTestOverride() {
        let fixture = makeTwoPaneTab()
        fixture.tab.registry._testSetNeedsConfirmQuit(fixture.second, true)

        XCTAssertFalse(fixture.tab.registry.needsConfirmQuit(fixture.first))
        XCTAssertTrue(fixture.tab.registry.needsConfirmQuit(fixture.second))
    }

    func test_registry_needsConfirmQuit_unknownID_isFalse() {
        XCTAssertFalse(SurfaceRegistry().needsConfirmQuit(UUID()))
    }

    func test_registry_isBeingDestroyed_falseUntilMarked() {
        let fixture = makeTwoPaneTab()
        XCTAssertFalse(fixture.tab.registry.isBeingDestroyed(fixture.first))

        fixture.tab.registry._testMarkBeingDestroyed(fixture.first)

        XCTAssertTrue(fixture.tab.registry.isBeingDestroyed(fixture.first))
        XCTAssertFalse(fixture.tab.registry.isBeingDestroyed(fixture.second))
    }

    func test_tab_needsCloseConfirmation_falseWhenNoSurfaceRunning() {
        XCTAssertFalse(makeTwoPaneTab().tab.needsCloseConfirmation)
    }

    func test_tab_needsCloseConfirmation_trueWhenAnySurfaceRunning() {
        let fixture = makeTwoPaneTab()
        fixture.tab.registry._testSetNeedsConfirmQuit(fixture.second, true)
        XCTAssertTrue(fixture.tab.needsCloseConfirmation)
    }

    func test_tab_needsCloseConfirmation_falseForEmptyTab() {
        XCTAssertFalse(Tab(title: "Empty").needsCloseConfirmation)
    }
}
