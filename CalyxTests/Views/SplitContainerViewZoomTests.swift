import AppKit
import XCTest
@testable import Calyx

@MainActor
final class SplitContainerViewZoomTests: XCTestCase {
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

    private func installedCards(in container: SplitContainerView) -> [PaneCardView] {
        container.subviews.compactMap { $0 as? PaneCardView }
    }

    private func installedDividers(in container: SplitContainerView) -> [SplitDividerView] {
        container.subviews.compactMap { $0 as? SplitDividerView }
    }

    private func card(hosting surface: SurfaceView, in container: SplitContainerView) -> PaneCardView? {
        installedCards(in: container).first { $0.scrollWrapper.surfaceView === surface }
    }

    private func makeTwoLeafHorizontalTree(
        firstLeafID: UUID,
        secondLeafID: UUID,
        focusedLeafID: UUID,
        zoomedLeafID: UUID?
    ) -> SplitTree {
        let root = SplitNode.split(SplitData(
            direction: .horizontal,
            ratio: 0.5,
            first: .leaf(id: firstLeafID),
            second: .leaf(id: secondLeafID)
        ))
        return SplitTree(root: root, focusedLeafID: focusedLeafID, zoomedLeafID: zoomedLeafID)
    }

    func testZoomedLayout_showsOnlyZoomedWrapper_atContainerFullBounds() {
        let fixture = makeFixture()
        let firstLeafID = UUID()
        let secondLeafID = UUID()
        registerLeaf(firstLeafID, in: fixture.registry)
        registerLeaf(secondLeafID, in: fixture.registry)
        let tree = makeTwoLeafHorizontalTree(
            firstLeafID: firstLeafID, secondLeafID: secondLeafID,
            focusedLeafID: firstLeafID, zoomedLeafID: firstLeafID
        )

        fixture.container.updateLayout(tree: tree)

        let cards = installedCards(in: fixture.container)
        XCTAssertEqual(cards.count, 1,
                       "Only the zoomed leaf's wrapper may be installed while zoomed")
        guard let zoomCard = cards.first else {
            XCTFail("The zoomed leaf's wrapper must be installed")
            return
        }
        XCTAssertFalse(zoomCard.isHidden, "The zoomed wrapper must be visible")
        XCTAssertEqual(zoomCard.frame, fixture.container.bounds,
                       "The zoomed wrapper's frame must fill the container's full bounds")
    }

    func testUnzoomingRestoresBothWrappersVisible_withSplitProportionedFrames() {
        let fixture = makeFixture()
        let firstLeafID = UUID()
        let secondLeafID = UUID()
        registerLeaf(firstLeafID, in: fixture.registry)
        registerLeaf(secondLeafID, in: fixture.registry)
        let zoomedTree = makeTwoLeafHorizontalTree(
            firstLeafID: firstLeafID, secondLeafID: secondLeafID,
            focusedLeafID: firstLeafID, zoomedLeafID: firstLeafID
        )
        fixture.container.updateLayout(tree: zoomedTree)
        XCTAssertEqual(installedCards(in: fixture.container).count, 1,
                       "Precondition: only the zoomed wrapper is installed before unzooming")

        let unzoomedTree = makeTwoLeafHorizontalTree(
            firstLeafID: firstLeafID, secondLeafID: secondLeafID,
            focusedLeafID: firstLeafID, zoomedLeafID: nil
        )
        fixture.container.updateLayout(tree: unzoomedTree)

        let cards = installedCards(in: fixture.container)
        XCTAssertEqual(cards.count, 2, "Both wrappers must be installed after unzooming")
        for w in cards {
            XCTAssertFalse(w.isHidden, "Every wrapper must be visible after unzooming")
        }

        guard let firstCard = fixture.registry.view(for: firstLeafID).flatMap({ card(hosting: $0, in: fixture.container) }),
              let secondCard = fixture.registry.view(for: secondLeafID).flatMap({ card(hosting: $0, in: fixture.container) })
        else {
            XCTFail("Both wrappers must resolve after unzooming")
            return
        }
        XCTAssertNotEqual(firstCard.frame, fixture.container.bounds,
                          "After unzooming, the first pane must no longer fill the full container bounds")
        XCTAssertEqual(firstCard.frame.width, fixture.container.bounds.width * 0.5, accuracy: 5.0,
                       "After unzooming, the first pane's width must reflect its half of the 0.5 split")
        XCTAssertEqual(secondCard.frame.width, fixture.container.bounds.width * 0.5, accuracy: 5.0,
                       "After unzooming, the second pane's width must reflect its half of the 0.5 split")
        XCTAssertEqual(installedDividers(in: fixture.container).count, 1,
                       "The normal split divider must reappear once zoom clears")
    }

    func testZoomingRemovesExistingSplitDividerViews() {
        let fixture = makeFixture()
        let firstLeafID = UUID()
        let secondLeafID = UUID()
        registerLeaf(firstLeafID, in: fixture.registry)
        registerLeaf(secondLeafID, in: fixture.registry)
        let unzoomedTree = makeTwoLeafHorizontalTree(
            firstLeafID: firstLeafID, secondLeafID: secondLeafID,
            focusedLeafID: firstLeafID, zoomedLeafID: nil
        )
        fixture.container.updateLayout(tree: unzoomedTree)
        XCTAssertEqual(installedDividers(in: fixture.container).count, 1,
                       "Precondition: an unzoomed 2-pane split must install exactly one divider")

        let zoomedTree = makeTwoLeafHorizontalTree(
            firstLeafID: firstLeafID, secondLeafID: secondLeafID,
            focusedLeafID: firstLeafID, zoomedLeafID: firstLeafID
        )
        fixture.container.updateLayout(tree: zoomedTree)

        XCTAssertTrue(installedDividers(in: fixture.container).isEmpty,
                      "Zooming must remove every SplitDividerView")
    }

    func testResizingWhileZoomed_keepsZoomLayoutIntact() {
        let fixture = makeFixture()
        let firstLeafID = UUID()
        let secondLeafID = UUID()
        registerLeaf(firstLeafID, in: fixture.registry)
        registerLeaf(secondLeafID, in: fixture.registry)
        let zoomedTree = makeTwoLeafHorizontalTree(
            firstLeafID: firstLeafID, secondLeafID: secondLeafID,
            focusedLeafID: firstLeafID, zoomedLeafID: firstLeafID
        )
        fixture.container.updateLayout(tree: zoomedTree)

        fixture.container.setFrameSize(NSSize(width: 1000, height: 700))
        fixture.container.layoutSubtreeIfNeeded()

        let cards = installedCards(in: fixture.container)
        XCTAssertEqual(cards.count, 1,
                       "Resizing while zoomed must not reveal the non-zoomed pane's wrapper")
        guard let zoomCard = cards.first else {
            XCTFail("The zoomed wrapper must still be installed after resizing")
            return
        }
        XCTAssertFalse(zoomCard.isHidden, "The zoomed wrapper must remain visible across a resize")
        XCTAssertEqual(zoomCard.frame, fixture.container.bounds,
                       "The zoomed wrapper's frame must track the container's NEW bounds after " +
                       "resizeSubviews(withOldSize:) — the regression guard for that call site " +
                       "forgetting the zoom branch")
        XCTAssertTrue(installedDividers(in: fixture.container).isEmpty,
                      "No divider may reappear from a resize pass while zoomed")
    }

    func testInvalidZoomedLeafID_fallsBackToNormalLayout_bothPanesVisible() {
        let fixture = makeFixture()
        let firstLeafID = UUID()
        let secondLeafID = UUID()
        let staleZoomID = UUID()
        registerLeaf(firstLeafID, in: fixture.registry)
        registerLeaf(secondLeafID, in: fixture.registry)
        let tree = makeTwoLeafHorizontalTree(
            firstLeafID: firstLeafID, secondLeafID: secondLeafID,
            focusedLeafID: firstLeafID, zoomedLeafID: staleZoomID
        )

        fixture.container.updateLayout(tree: tree)

        let cards = installedCards(in: fixture.container)
        XCTAssertEqual(cards.count, 2,
                       "A zoomedLeafID that names no real leaf must fall back to laying out the full tree")
        for w in cards {
            XCTAssertFalse(w.isHidden, "Every wrapper must be visible when zoom falls back to invalid")
        }
        XCTAssertEqual(installedDividers(in: fixture.container).count, 1,
                       "The normal split divider must be present when zoom falls back to invalid")
    }

    func testZoomedPane_isFullyOpaque_evenWhenItDiffersFromActiveLeafID() {
        let fixture = makeFixture()
        let firstLeafID = UUID()
        let secondLeafID = UUID()
        registerLeaf(firstLeafID, in: fixture.registry)
        registerLeaf(secondLeafID, in: fixture.registry)

        let unzoomedTree = makeTwoLeafHorizontalTree(
            firstLeafID: firstLeafID, secondLeafID: secondLeafID,
            focusedLeafID: firstLeafID, zoomedLeafID: nil
        )
        fixture.container.updateLayout(tree: unzoomedTree)

        let zoomedTree = makeTwoLeafHorizontalTree(
            firstLeafID: firstLeafID, secondLeafID: secondLeafID,
            focusedLeafID: firstLeafID, zoomedLeafID: secondLeafID
        )
        fixture.container.updateLayout(tree: zoomedTree)

        guard let firstSurface = fixture.registry.view(for: firstLeafID),
              let secondSurface = fixture.registry.view(for: secondLeafID) else {
            XCTFail("Registry must provide SurfaceView instances for both leaves")
            return
        }
        XCTAssertEqual(secondSurface.alphaValue, 1.0, accuracy: 0.0001,
                       "The zoomed pane must be alpha 1.0 even though activeLeafID is the OTHER leaf (firstLeafID)")
        XCTAssertEqual(firstSurface.alphaValue, 0.75, accuracy: 0.0001,
                       "The non-zoomed pane must still be dimmed — proving zoom, not activeLeafID, decided " +
                       "the effective active pane while both wrappers exist")
    }
}
