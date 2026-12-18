import AppKit
import XCTest
@testable import Calyx

@MainActor
final class SplitContainerViewDockTests: XCTestCase {
    private static let standardBounds = NSRect(x: 0, y: 0, width: 800, height: 600)

    private struct Fixture {
        let registry: SurfaceRegistry
        let container: SplitContainerView
    }

    private func makeFixture() -> Fixture {
        let registry = SurfaceRegistry()
        let container = SplitContainerView(registry: registry)
        container.frame = Self.standardBounds
        container.layoutSubtreeIfNeeded()
        return Fixture(registry: registry, container: container)
    }

    @discardableResult
    private func registerLeaf(_ id: UUID, in registry: SurfaceRegistry) -> SurfaceView {
        let view = SurfaceView(frame: .zero)
        registry._testInsert(view: view, id: id)
        return view
    }

    private func singleLeafTree(_ id: UUID) -> SplitTree {
        SplitTree(root: .leaf(id: id), focusedLeafID: id, zoomedLeafID: nil)
    }

    private func twoLeafTree(first: UUID, second: UUID, zoomed: UUID?) -> SplitTree {
        let root = SplitNode.split(SplitData(
            direction: .horizontal, ratio: 0.5, first: .leaf(id: first), second: .leaf(id: second)
        ))
        return SplitTree(root: root, focusedLeafID: first, zoomedLeafID: zoomed)
    }

    func test_attachDock_installsDockViewAsSubview() {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))

        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafID)

        XCTAssertTrue(dock.isDescendant(of: fixture.container))
        XCTAssertEqual(fixture.container.dockView(forLeaf: leafID), dock)
    }

    func test_dockReattached_afterUpdateRegistry_survivesTabSwitch() {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafID)

        let newRegistry = SurfaceRegistry()
        let newView = SurfaceView(frame: .zero)
        newRegistry._testInsert(view: newView, id: leafID)
        fixture.container.updateRegistry(newRegistry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))

        XCTAssertEqual(fixture.container.dockView(forLeaf: leafID), dock,
            "the same dock NSView instance must still be attached to its leaf after a tab switch")
        XCTAssertTrue(dock.isDescendant(of: fixture.container))
    }

    func test_dockHidden_whenAnotherLeafIsZoomed() {
        let fixture = makeFixture()
        let leafA = UUID()
        let leafB = UUID()
        registerLeaf(leafA, in: fixture.registry)
        registerLeaf(leafB, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: nil))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafA)

        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: leafB))

        XCTAssertTrue(dock.isHidden, "leaf A's dock must hide while leaf B is zoomed")
        XCTAssertEqual(fixture.container.dockView(forLeaf: leafA), dock, "the dock must not be destroyed, only hidden")
    }

    func test_dockVisible_whenItsOwnLeafIsZoomed() {
        let fixture = makeFixture()
        let leafA = UUID()
        let leafB = UUID()
        registerLeaf(leafA, in: fixture.registry)
        registerLeaf(leafB, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: nil))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafA)

        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: leafA))

        XCTAssertFalse(dock.isHidden)
    }

    func test_dockReaped_notDestroyed_whenLeafLeavesTree() {
        let fixture = makeFixture()
        let leafA = UUID()
        let leafB = UUID()
        registerLeaf(leafA, in: fixture.registry)
        registerLeaf(leafB, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: nil))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafA)

        fixture.container.updateLayout(tree: singleLeafTree(leafB))

        XCTAssertNil(fixture.container.dockView(forLeaf: leafA))
        XCTAssertFalse(dock.isDescendant(of: fixture.container), "a reaped dock must be detached from the view hierarchy")

        registerLeaf(leafA, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: nil))
        fixture.container.attachDock(dock, toLeaf: leafA)

        XCTAssertEqual(fixture.container.dockView(forLeaf: leafA), dock)
        XCTAssertTrue(dock.isDescendant(of: fixture.container))
    }

    func test_fullscreen_hidesTerminalWrapper_withoutZeroingItsFrame() {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))
        let cardBefore = fixture.registry.view(for: leafID).flatMap { view -> PaneCardView? in
            fixture.container.subviews.compactMap { $0 as? PaneCardView }.first { $0.scrollWrapper.surfaceView === view }
        }
        let frameBefore = cardBefore?.frame ?? .zero
        XCTAssertNotEqual(frameBefore, .zero, "precondition: the wrapper has a real, non-zero frame before fullscreen")

        fixture.container.setFullscreen(true, forLeaf: leafID)

        let cardAfter = fixture.registry.view(for: leafID).flatMap { view -> PaneCardView? in
            fixture.container.subviews.compactMap { $0 as? PaneCardView }.first { $0.scrollWrapper.surfaceView === view }
        }
        XCTAssertTrue(cardAfter?.isHidden ?? false, "entering fullscreen must hide the terminal wrapper")
        XCTAssertEqual(cardAfter?.frame, frameBefore, "fullscreen must hide the wrapper WITHOUT zeroing its frame")
    }

    func test_exitingFullscreen_unhidesTerminalWrapper() {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))
        fixture.container.setFullscreen(true, forLeaf: leafID)

        fixture.container.setFullscreen(false, forLeaf: leafID)

        let card = fixture.registry.view(for: leafID).flatMap { view -> PaneCardView? in
            fixture.container.subviews.compactMap { $0 as? PaneCardView }.first { $0.scrollWrapper.surfaceView === view }
        }
        XCTAssertFalse(card?.isHidden ?? true)
    }

    func test_fullscreen_isKept_whenTheLeafLeavesTheTreeAndReturns() {
        let fixture = makeFixture()
        let leafA = UUID()
        let leafB = UUID()
        registerLeaf(leafA, in: fixture.registry)
        registerLeaf(leafB, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: nil))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafA)
        fixture.container.setFullscreen(true, forLeaf: leafA)

        fixture.container.updateLayout(tree: singleLeafTree(leafB))
        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: nil))

        XCTAssertEqual(fixture.container.dockView(forLeaf: leafA), dock)
        XCTAssertFalse(dock.isHidden)
        XCTAssertEqual(dock.frame, fixture.container.bounds, "the returning leaf's dock still covers the container")
        let cards = fixture.container.subviews.compactMap { $0 as? PaneCardView }
        XCTAssertFalse(cards.isEmpty)
        XCTAssertTrue(cards.allSatisfy(\.isHidden), "the terminals stay hidden while the view is fullscreen")
    }

    private func card(for leafID: UUID, in fixture: Fixture) -> PaneCardView? {
        let view = fixture.registry.view(for: leafID)
        return fixture.container.subviews.compactMap { $0 as? PaneCardView }.first { $0.scrollWrapper.surfaceView === view }
    }

    private func dockDividers(in fixture: Fixture, card: NSView, dock: NSView) -> [SplitDividerView] {
        fixture.container.subviews.compactMap { $0 as? SplitDividerView }.filter {
            !$0.isHidden && $0.frame.minX <= card.frame.maxX && $0.frame.maxX >= dock.frame.minX
                && $0.frame.minY == dock.frame.minY && $0.frame.height == dock.frame.height
        }
    }

    private func dockDivider(in fixture: Fixture, leafID: UUID) throws -> SplitDividerView {
        let card = try XCTUnwrap(card(for: leafID, in: fixture))
        let dock = try XCTUnwrap(fixture.container.dockView(forLeaf: leafID))
        return try XCTUnwrap(dockDividers(in: fixture, card: card, dock: dock).first, "a divider sits between the terminal and the dock")
    }

    func test_dock_sitsRightOfTheTerminal_atTheDefault40PercentWidth() throws {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))
        let dock = NSView()

        fixture.container.attachDock(dock, toLeaf: leafID)

        let card = try XCTUnwrap(card(for: leafID, in: fixture))
        XCTAssertEqual(dock.frame, CGRect(x: 480, y: 0, width: 320, height: 600), "40% of 800 on the right, full height")
        XCTAssertEqual(card.frame, CGRect(x: 0, y: 0, width: 479, height: 600), "the terminal keeps the left side")
    }

    func test_dockDivider_isASplitDividerBetweenTheTerminalAndTheDock() throws {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))
        fixture.container.attachDock(NSView(), toLeaf: leafID)

        let divider = try dockDivider(in: fixture, leafID: leafID)

        XCTAssertEqual(divider.direction, .horizontal, "the same left-right divider the side-by-side panes use")
        XCTAssertTrue(divider.frame.contains(NSPoint(x: 479.5, y: 300)), "the divider covers the 1pt gap")
        let subviews = fixture.container.subviews
        let dividerIndex = try XCTUnwrap(subviews.firstIndex(of: divider))
        let cardIndex = try XCTUnwrap(subviews.firstIndex { $0 === self.card(for: leafID, in: fixture) })
        let dockIndex = try XCTUnwrap(subviews.firstIndex { $0 === fixture.container.dockView(forLeaf: leafID) })
        XCTAssertGreaterThan(dividerIndex, cardIndex, "the divider's hit area is above the terminal")
        XCTAssertGreaterThan(dividerIndex, dockIndex, "the divider's hit area is above the dock")
    }

    func test_noDockDivider_withoutADock() {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))

        XCTAssertTrue(fixture.container.subviews.compactMap { $0 as? SplitDividerView }.isEmpty)
    }

    func test_dockInASideBySideSplit_staysInsideItsLeaf() throws {
        let fixture = makeFixture()
        let leafA = UUID()
        let leafB = UUID()
        registerLeaf(leafA, in: fixture.registry)
        registerLeaf(leafB, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: nil))
        let dock = NSView()

        fixture.container.attachDock(dock, toLeaf: leafA)

        let cardA = try XCTUnwrap(card(for: leafA, in: fixture))
        let cardB = try XCTUnwrap(card(for: leafB, in: fixture))
        XCTAssertEqual(cardA.frame.minX, 0)
        XCTAssertEqual(dock.frame.width, 399.5 * 0.4, accuracy: 0.01, "40% of leaf A's 399.5pt")
        XCTAssertEqual(dock.frame.maxX, 399.5, accuracy: 0.01, "the dock ends where leaf A ends")
        XCTAssertEqual(cardB.frame.minX, 400.5, accuracy: 0.01, "leaf B is untouched")
    }

    func test_draggingTheDockDivider_setsTheDockWidth() throws {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafID)

        try dockDivider(in: fixture, leafID: leafID)._testSimulateDrag(toSuperviewPoint: NSPoint(x: 600, y: 300))

        let card = try XCTUnwrap(card(for: leafID, in: fixture))
        XCTAssertEqual(dock.frame, CGRect(x: 600, y: 0, width: 200, height: 600), "the dock's left edge follows the cursor")
        XCTAssertEqual(card.frame, CGRect(x: 0, y: 0, width: 599, height: 600))
    }

    func test_draggingTheDockDivider_isHonoredUntilTheTerminalKeepsTenPercent() throws {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafID)
        let divider = try dockDivider(in: fixture, leafID: leafID)

        divider._testSimulateDrag(toSuperviewPoint: NSPoint(x: 81, y: 300))
        XCTAssertEqual(dock.frame.minX, 81, accuracy: 0.01)
        XCTAssertEqual(dock.frame.width, 719, accuracy: 0.01, "the terminal keeps exactly 0.1 * 800")

        divider._testSimulateDrag(toSuperviewPoint: NSPoint(x: 20, y: 300))
        XCTAssertEqual(dock.frame.width, 719, accuracy: 0.01, "a drag past the limit stops there")
        let card = try XCTUnwrap(card(for: leafID, in: fixture))
        XCTAssertEqual(card.frame.width, 80, accuracy: 0.01)
    }

    func test_draggedWidth_persistsAcrossTreeChangesAndContainerResizes() throws {
        let fixture = makeFixture()
        let leafA = UUID()
        let leafB = UUID()
        registerLeaf(leafA, in: fixture.registry)
        registerLeaf(leafB, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafA))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafA)
        try dockDivider(in: fixture, leafID: leafA)._testSimulateDrag(toSuperviewPoint: NSPoint(x: 600, y: 300))

        fixture.container.updateLayout(tree: twoLeafTree(first: leafB, second: leafA, zoomed: nil))
        XCTAssertEqual(dock.frame.width, 200, accuracy: 0.01, "the dragged width, not 40% of the narrower leaf")
        XCTAssertEqual(dock.frame.maxX, 800, accuracy: 0.01)

        fixture.container.updateLayout(tree: singleLeafTree(leafA))
        fixture.container.setFrameSize(NSSize(width: 1000, height: 600))
        XCTAssertEqual(dock.frame, CGRect(x: 800, y: 0, width: 200, height: 600), "a wider container keeps the dragged width")
    }

    func test_draggedWidth_isClampedToASmallerLeaf_andComesBackWhenTheLeafGrows() throws {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafID)
        try dockDivider(in: fixture, leafID: leafID)._testSimulateDrag(toSuperviewPoint: NSPoint(x: 100, y: 300))
        XCTAssertEqual(dock.frame.width, 700, accuracy: 0.01)

        fixture.container.setFrameSize(NSSize(width: 400, height: 600))
        XCTAssertEqual(dock.frame.width, 349, accuracy: 0.01, "capped so the terminal keeps 50pt: 400 - 1 - 50")

        fixture.container.setFrameSize(NSSize(width: 800, height: 600))
        XCTAssertEqual(dock.frame.width, 700, accuracy: 0.01, "the dragged width returns")
    }

    func test_draggingTheDockDividerPastTheLeafsRightEdge_keepsTheLowerLimit() throws {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafID)
        let divider = try dockDivider(in: fixture, leafID: leafID)

        divider._testSimulateDrag(toSuperviewPoint: NSPoint(x: 900, y: 300))

        XCTAssertFalse(dock.isHidden)
        XCTAssertEqual(dock.frame, CGRect(x: 720, y: 0, width: 80, height: 600), "0.1 * 800")
        XCTAssertNoThrow(try dockDivider(in: fixture, leafID: leafID), "the divider stays between the terminal and the dock")

        fixture.container.setFrameSize(NSSize(width: 1000, height: 600))
        XCTAssertEqual(dock.frame.width, 100, accuracy: 0.01, "the stored 80pt is raised to 0.1 * 1000")
    }

    func test_dockStaysVisible_afterASplitNarrowsTheLeafTo400pt() throws {
        let fixture = makeFixture()
        let leafA = UUID()
        let leafB = UUID()
        registerLeaf(leafA, in: fixture.registry)
        registerLeaf(leafB, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafA))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafA)

        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: nil))

        XCTAssertFalse(dock.isHidden)
        XCTAssertEqual(dock.frame.width, 399.5 * 0.4, accuracy: 0.01)
        XCTAssertEqual(dock.frame.maxX, 399.5, accuracy: 0.01)
        XCTAssertNoThrow(try dockDivider(in: fixture, leafID: leafA), "the divider stays")
    }

    func test_dockStaysVisible_afterASplitNarrowsTheLeafTo200pt() throws {
        let fixture = makeFixture()
        let leafA = UUID()
        let leafB = UUID()
        registerLeaf(leafA, in: fixture.registry)
        registerLeaf(leafB, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafA))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafA)
        try dockDivider(in: fixture, leafID: leafA)._testSimulateDrag(toSuperviewPoint: NSPoint(x: 500, y: 300))
        XCTAssertEqual(dock.frame.width, 300, accuracy: 0.01, "precondition: a dragged width")

        fixture.container.setFrameSize(NSSize(width: 400, height: 600))
        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: nil))

        XCTAssertFalse(dock.isHidden)
        let card = try XCTUnwrap(card(for: leafA, in: fixture))
        XCTAssertEqual(dock.frame.width, 199.5 - 1 - 50, accuracy: 0.01, "the dragged 300pt is capped so the terminal keeps 50pt")
        XCTAssertEqual(card.frame.width, 50, accuracy: 0.01)
        XCTAssertEqual(dock.frame.maxX, 199.5, accuracy: 0.01)
        XCTAssertNoThrow(try dockDivider(in: fixture, leafID: leafA), "the divider stays")

        fixture.container.setFrameSize(NSSize(width: 800, height: 600))
        fixture.container.updateLayout(tree: singleLeafTree(leafA))
        XCTAssertEqual(dock.frame, CGRect(x: 500, y: 0, width: 300, height: 600), "the dragged width returns")
    }

    func test_dragLimitsInASplitLeaf_areTheSplitPaneLimits() throws {
        let fixture = makeFixture()
        let leafA = UUID()
        let leafB = UUID()
        registerLeaf(leafA, in: fixture.registry)
        registerLeaf(leafB, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: nil))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafA)
        let divider = try dockDivider(in: fixture, leafID: leafA)
        let card = try XCTUnwrap(card(for: leafA, in: fixture))

        divider._testSimulateDrag(toSuperviewPoint: NSPoint(x: 0, y: 300))
        XCTAssertEqual(card.frame.width, 50, accuracy: 0.01)
        XCTAssertEqual(dock.frame.width, 399.5 - 1 - 50, accuracy: 0.01)

        divider._testSimulateDrag(toSuperviewPoint: NSPoint(x: 600, y: 300))
        XCTAssertEqual(dock.frame.width, 50, accuracy: 0.01)
        XCTAssertEqual(dock.frame.maxX, 399.5, accuracy: 0.01)
        XCTAssertFalse(dock.isHidden)
    }

    func test_dragLimitsInA50ptSplitLeaf_keepTheDividerHitAreasApart() throws {
        let fixture = makeFixture()
        fixture.container.setFrameSize(NSSize(width: 101, height: 600))
        let leafA = UUID()
        let leafB = UUID()
        registerLeaf(leafA, in: fixture.registry)
        registerLeaf(leafB, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: nil))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafA)
        let divider = try dockDivider(in: fixture, leafID: leafA)
        let card = try XCTUnwrap(card(for: leafA, in: fixture))
        XCTAssertEqual(dock.frame.maxX, 50, accuracy: 0.01, "leaf A is 50pt")

        let dividers = { fixture.container.subviews.compactMap { $0 as? SplitDividerView }.filter { !$0.isHidden } }

        divider._testSimulateDrag(toSuperviewPoint: NSPoint(x: 0, y: 300))
        XCTAssertEqual(card.frame.width, 6, accuracy: 0.01)
        XCTAssertEqual(dock.frame.width, 43, accuracy: 0.01)

        divider._testSimulateDrag(toSuperviewPoint: NSPoint(x: 100, y: 300))
        XCTAssertEqual(dock.frame.width, 6, accuracy: 0.01)
        XCTAssertEqual(card.frame.width, 43, accuracy: 0.01)
        let all = dividers()
        XCTAssertEqual(all.count, 2, "the split divider and the dock divider")
        XCTAssertFalse(all[0].frame.intersects(all[1].frame), "the hit areas do not overlap: \(all.map(\.frame))")
    }

    func test_unzoomingAnotherLeaf_restoresTheDockInTheSplitLeaf() throws {
        let fixture = makeFixture()
        let leafA = UUID()
        let leafB = UUID()
        registerLeaf(leafA, in: fixture.registry)
        registerLeaf(leafB, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: nil))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafA)
        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: leafB))
        XCTAssertTrue(dock.isHidden, "precondition: hidden while leaf B is zoomed")

        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: nil))

        XCTAssertFalse(dock.isHidden)
        XCTAssertEqual(dock.frame.width, 399.5 * 0.4, accuracy: 0.01)
        XCTAssertEqual(dock.frame.maxX, 399.5, accuracy: 0.01)
        XCTAssertNoThrow(try dockDivider(in: fixture, leafID: leafA), "the divider stays")
    }

    func test_draggedWidth_persistsAcrossATabSwitch() throws {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafID)
        try dockDivider(in: fixture, leafID: leafID)._testSimulateDrag(toSuperviewPoint: NSPoint(x: 600, y: 300))

        let newRegistry = SurfaceRegistry()
        newRegistry._testInsert(view: SurfaceView(frame: .zero), id: leafID)
        fixture.container.updateRegistry(newRegistry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))

        XCTAssertEqual(dock.frame, CGRect(x: 600, y: 0, width: 200, height: 600))
    }

    func test_draggedWidth_persistsWhileTheLeafIsParked() throws {
        let fixture = makeFixture()
        let leafA = UUID()
        let leafB = UUID()
        registerLeaf(leafA, in: fixture.registry)
        registerLeaf(leafB, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafA))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafA)
        try dockDivider(in: fixture, leafID: leafA)._testSimulateDrag(toSuperviewPoint: NSPoint(x: 600, y: 300))

        fixture.container.updateLayout(tree: singleLeafTree(leafB))
        fixture.container.updateLayout(tree: singleLeafTree(leafA))

        XCTAssertEqual(fixture.container.dockView(forLeaf: leafA), dock)
        XCTAssertEqual(dock.frame, CGRect(x: 600, y: 0, width: 200, height: 600))
    }

    func test_draggedWidth_isTheWidthWhenViewsAreAddedAndRemoved() throws {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))
        let dock = MCPAppDockView(surfaceID: leafID)
        let first = MCPAppViewPane(viewID: UUID(), prefersBorder: nil)
        dock.add(first)
        fixture.container.attachDock(dock, toLeaf: leafID)
        try dockDivider(in: fixture, leafID: leafID)._testSimulateDrag(toSuperviewPoint: NSPoint(x: 600, y: 300))

        let second = MCPAppViewPane(viewID: UUID(), prefersBorder: nil)
        dock.add(second)
        XCTAssertEqual(dock.frame, CGRect(x: 600, y: 0, width: 200, height: 600), "adding a view keeps the dragged width")

        dock.remove(viewID: second.viewID)
        XCTAssertEqual(dock.frame, CGRect(x: 600, y: 0, width: 200, height: 600), "removing a view keeps the dragged width")
    }

    func test_addingAView_toAnUndraggedDock_keepsTheDefaultFullHeightDock() {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))
        let dock = MCPAppDockView(surfaceID: leafID)
        fixture.container.attachDock(dock, toLeaf: leafID)

        dock.add(MCPAppViewPane(viewID: UUID(), prefersBorder: nil))

        XCTAssertEqual(dock.frame, CGRect(x: 480, y: 0, width: 320, height: 600))
    }

    func test_detachingTheDock_dropsTheDraggedWidth() throws {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))
        fixture.container.attachDock(NSView(), toLeaf: leafID)
        try dockDivider(in: fixture, leafID: leafID)._testSimulateDrag(toSuperviewPoint: NSPoint(x: 600, y: 300))

        fixture.container.detachDock(fromLeaf: leafID)
        let next = NSView()
        fixture.container.attachDock(next, toLeaf: leafID)

        XCTAssertEqual(next.frame, CGRect(x: 480, y: 0, width: 320, height: 600), "a new dock starts at the default width")
        let card = try XCTUnwrap(card(for: leafID, in: fixture))
        XCTAssertEqual(card.frame.width, 479)
    }

    func test_detachingTheDock_removesItsDivider_andGivesTheTerminalTheWholeLeaf() throws {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))
        fixture.container.attachDock(NSView(), toLeaf: leafID)

        fixture.container.detachDock(fromLeaf: leafID)

        XCTAssertTrue(fixture.container.subviews.compactMap { $0 as? SplitDividerView }.isEmpty)
        XCTAssertEqual(try XCTUnwrap(card(for: leafID, in: fixture)).frame, fixture.container.bounds)
    }

    func test_zoomingAnotherLeaf_removesTheDockDivider() {
        let fixture = makeFixture()
        let leafA = UUID()
        let leafB = UUID()
        registerLeaf(leafA, in: fixture.registry)
        registerLeaf(leafB, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: nil))
        fixture.container.attachDock(NSView(), toLeaf: leafA)

        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: leafB))

        XCTAssertTrue(fixture.container.subviews.compactMap { $0 as? SplitDividerView }.isEmpty,
            "neither the split divider nor leaf A's dock divider shows while leaf B is zoomed")
    }

    func test_zoomingTheDocksLeaf_laysTheDockOutRightOfTheTerminalAcrossTheContainer() throws {
        let fixture = makeFixture()
        let leafA = UUID()
        let leafB = UUID()
        registerLeaf(leafA, in: fixture.registry)
        registerLeaf(leafB, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: nil))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafA)

        fixture.container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: leafA))

        XCTAssertEqual(dock.frame, CGRect(x: 480, y: 0, width: 320, height: 600))
        XCTAssertEqual(fixture.container.subviews.compactMap { $0 as? SplitDividerView }.count, 1, "only the dock divider")
        XCTAssertNoThrow(try dockDivider(in: fixture, leafID: leafA))
    }

    func test_fullscreen_removesTheDockDivider_andRestoresTheDraggedWidthAfterwards() throws {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: singleLeafTree(leafID))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafID)
        try dockDivider(in: fixture, leafID: leafID)._testSimulateDrag(toSuperviewPoint: NSPoint(x: 600, y: 300))

        fixture.container.setFullscreen(true, forLeaf: leafID)
        XCTAssertEqual(dock.frame, fixture.container.bounds)
        XCTAssertTrue(fixture.container.subviews.compactMap { $0 as? SplitDividerView }.isEmpty)

        fixture.container.setFullscreen(false, forLeaf: leafID)
        XCTAssertEqual(dock.frame, CGRect(x: 600, y: 0, width: 200, height: 600))
    }

    // MARK: - Adaptive Horizontal Padding Integration

    func test_adaptiveHorizontalPadding_adaptsForDockSplitAndZoom() throws {
        let registry = SurfaceRegistry()
        let container = SplitContainerView(registry: registry)
        container.frame = NSRect(x: 0, y: 0, width: 1400, height: 600)
        container.configuredHorizontalPadding = HorizontalPadding(left: 310, right: 310)
        container.layoutSubtreeIfNeeded()

        let leafA = UUID()
        let leafB = UUID()
        let viewA = registerLeaf(leafA, in: registry)
        registerLeaf(leafB, in: registry)

        // 1. Single leaf full width: exact 310pt padding on each side -> 780pt surface width.
        container.updateLayout(tree: singleLeafTree(leafA))
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(viewA.frame.origin.x, 310, accuracy: 0.01)
        XCTAssertEqual(viewA.frame.width, 780, accuracy: 0.01)

        // 2. Attach dock (40%): surface width remains ~780pt and left padding shrinks to ~30pt.
        let dock = NSView()
        container.attachDock(dock, toLeaf: leafA)
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(viewA.frame.width, 780, accuracy: 2.0)
        XCTAssertEqual(viewA.frame.origin.x, 30, accuracy: 1.0)

        // 3. Detach dock: restores 310pt padding and 780pt width.
        container.detachDock(fromLeaf: leafA)
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(viewA.frame.origin.x, 310, accuracy: 0.01)
        XCTAssertEqual(viewA.frame.width, 780, accuracy: 0.01)

        // 4. Horizontal 50/50 split: each leaf floors at 8pt padding on each side.
        container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: nil))
        container.layoutSubtreeIfNeeded()
        let cardA = try XCTUnwrap(card(for: leafA, in: Fixture(registry: registry, container: container)))
        let cardB = try XCTUnwrap(card(for: leafB, in: Fixture(registry: registry, container: container)))
        let viewB = try XCTUnwrap(registry.view(for: leafB))
        XCTAssertEqual(viewA.frame.origin.x, 8, accuracy: 0.01)
        XCTAssertEqual(viewA.frame.width, cardA.bounds.width - 16, accuracy: 0.01)
        XCTAssertEqual(viewB.frame.origin.x, 8, accuracy: 0.01)
        XCTAssertEqual(viewB.frame.width, cardB.bounds.width - 16, accuracy: 0.01)

        // 5. Zoom leaf A in horizontal split: restores 310pt padding and 780pt width.
        container.updateLayout(tree: twoLeafTree(first: leafA, second: leafB, zoomed: leafA))
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(viewA.frame.origin.x, 310, accuracy: 0.01)
        XCTAssertEqual(viewA.frame.width, 780, accuracy: 0.01)
    }
}
