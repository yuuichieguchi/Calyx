import AppKit
import XCTest
@testable import Calyx

@MainActor
final class SplitContainerViewCardsTests: XCTestCase {

    private static let standardBounds = NSRect(x: 0, y: 0, width: 800, height: 600)

    private struct Fixture {
        let registry: SurfaceRegistry
        let container: SplitContainerView
        let content: CGRect
    }

    private var cardsInsets: NSEdgeInsets {
        PaneLayoutGeometry.outerInsets(sidebarVisible: true, tabBarVisible: true, style: .cards)
    }

    private func makeFixture() -> Fixture {
        let registry = SurfaceRegistry()
        let container = SplitContainerView(registry: registry, style: .cards)
        container.contentInsets = cardsInsets
        container.frame = Self.standardBounds
        container.layoutSubtreeIfNeeded()
        let content = PaneLayoutGeometry.contentRect(bounds: Self.standardBounds, insets: cardsInsets)
        return Fixture(registry: registry, container: container, content: content)
    }

    @discardableResult
    private func registerLeaf(_ id: UUID, in registry: SurfaceRegistry) -> SurfaceView {
        let view = SurfaceView(frame: .zero)
        registry._testInsert(view: view, id: id)
        return view
    }

    private func cards(in container: SplitContainerView) -> [PaneCardView] {
        container.subviews.compactMap { $0 as? PaneCardView }
    }

    private func card(for leafID: UUID, in container: SplitContainerView) -> PaneCardView? {
        cards(in: container).first { $0.leafID == leafID }
    }

    private func dividers(in container: SplitContainerView) -> [SplitDividerView] {
        container.subviews.compactMap { $0 as? SplitDividerView }
    }

    private func descendant(of view: NSView, identifier: String) -> NSView? {
        for subview in view.subviews {
            if subview.accessibilityIdentifier() == identifier { return subview }
            if let found = descendant(of: subview, identifier: identifier) { return found }
        }
        return nil
    }

    private func twoLeafTree(_ first: UUID, _ second: UUID, direction: SplitDirection = .horizontal, zoomed: UUID? = nil) -> SplitTree {
        let root = SplitNode.split(SplitData(direction: direction, ratio: 0.5, first: .leaf(id: first), second: .leaf(id: second)))
        return SplitTree(root: root, focusedLeafID: first, zoomedLeafID: zoomed)
    }

    func test_defaultInit_usesLinesAndZeroInsets() {
        let container = SplitContainerView(registry: SurfaceRegistry())
        XCTAssertEqual(container.style, .lines)
        XCTAssertEqual(container.contentInsets.top, 0)
        XCTAssertEqual(container.contentInsets.left, 0)
        XCTAssertEqual(container.contentInsets.bottom, 0)
        XCTAssertEqual(container.contentInsets.right, 0)
    }

    func test_injectedStyle_isKept() {
        let container = SplitContainerView(registry: SurfaceRegistry(), style: .cards)
        XCTAssertEqual(container.style, .cards)
    }

    func test_singleLeaf_isACardFillingTheContentRect() throws {
        let fixture = makeFixture()
        let leafID = UUID()
        let surface = registerLeaf(leafID, in: fixture.registry)

        fixture.container.updateLayout(tree: SplitTree(root: .leaf(id: leafID), focusedLeafID: leafID))

        let all = cards(in: fixture.container)
        XCTAssertEqual(all.count, 1)
        let card = try XCTUnwrap(all.first)
        XCTAssertEqual(card.leafID, leafID)
        XCTAssertEqual(card.style, .cards)
        XCTAssertTrue(card.scrollWrapper.surfaceView === surface)
        XCTAssertTrue(card.scrollWrapper.superview === card)
        XCTAssertEqual(card.frame, fixture.content)
        XCTAssertFalse(card.isHidden)
        XCTAssertFalse(card.allowsZoom, "a single pane has nothing to zoom over")
        XCTAssertTrue(fixture.container.subviews.allSatisfy { $0 is PaneCardView || $0 is SplitDividerView })
    }

    func test_horizontalSplit_cardsAndDividerUseGeometry() throws {
        let fixture = makeFixture()
        let a = UUID(), b = UUID()
        registerLeaf(a, in: fixture.registry)
        registerLeaf(b, in: fixture.registry)

        fixture.container.updateLayout(tree: twoLeafTree(a, b))

        let expected = PaneLayoutGeometry.splitRects(in: fixture.content, ratio: 0.5, direction: .horizontal, style: .cards)
        XCTAssertEqual(try XCTUnwrap(card(for: a, in: fixture.container)).frame, expected.first)
        XCTAssertEqual(try XCTUnwrap(card(for: b, in: fixture.container)).frame, expected.second)
        let allDividers = dividers(in: fixture.container)
        XCTAssertEqual(allDividers.count, 1)
        let divider = try XCTUnwrap(allDividers.first)
        XCTAssertEqual(divider.frame, PaneLayoutGeometry.dividerHitFrame(separator: expected.separator, direction: .horizontal))
        XCTAssertFalse(divider.showsLine)
        XCTAssertEqual(divider.containingRect, fixture.content)
        XCTAssertEqual(divider.accessibilityRole(), .splitter)
    }

    func test_verticalSplit_cardsUseGeometry() throws {
        let fixture = makeFixture()
        let a = UUID(), b = UUID()
        registerLeaf(a, in: fixture.registry)
        registerLeaf(b, in: fixture.registry)

        fixture.container.updateLayout(tree: twoLeafTree(a, b, direction: .vertical))

        let expected = PaneLayoutGeometry.splitRects(in: fixture.content, ratio: 0.5, direction: .vertical, style: .cards)
        XCTAssertEqual(try XCTUnwrap(card(for: a, in: fixture.container)).frame, expected.first)
        XCTAssertEqual(try XCTUnwrap(card(for: b, in: fixture.container)).frame, expected.second)
        let divider = try XCTUnwrap(dividers(in: fixture.container).first)
        XCTAssertEqual(divider.frame, PaneLayoutGeometry.dividerHitFrame(separator: expected.separator, direction: .vertical))
    }

    func test_dragAtSeparatorCenter_yieldsTheTreeRatio() throws {
        let fixture = makeFixture()
        let a = UUID(), b = UUID()
        registerLeaf(a, in: fixture.registry)
        registerLeaf(b, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(a, b))
        var ratios: [Double] = []
        fixture.container.onTargetRatioChange = { _, _, ratio, _, _ in ratios.append(ratio) }

        let separator = PaneLayoutGeometry.splitRects(in: fixture.content, ratio: 0.5, direction: .horizontal, style: .cards).separator
        let divider = try XCTUnwrap(dividers(in: fixture.container).first)
        divider._testSimulateDrag(toSuperviewPoint: NSPoint(x: separator.midX, y: separator.midY))

        XCTAssertEqual(ratios.count, 1)
        XCTAssertEqual(try XCTUnwrap(ratios.first), 0.5, accuracy: 0.002)
    }

    func test_zoom_zoomedCardFillsContent_othersHiddenNotZeroSized() throws {
        let fixture = makeFixture()
        let a = UUID(), b = UUID()
        registerLeaf(a, in: fixture.registry)
        registerLeaf(b, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(a, b))

        fixture.container.updateLayout(tree: twoLeafTree(a, b, zoomed: b))

        let zoomed = try XCTUnwrap(card(for: b, in: fixture.container))
        XCTAssertEqual(zoomed.frame, fixture.content)
        XCTAssertFalse(zoomed.isHidden)
        XCTAssertTrue(zoomed.isZoomed)
        let other = try XCTUnwrap(card(for: a, in: fixture.container))
        XCTAssertTrue(other.isHidden)
        XCTAssertGreaterThan(other.frame.width, 0)
        XCTAssertGreaterThan(other.frame.height, 0)
        XCTAssertTrue(dividers(in: fixture.container).isEmpty)
    }

    func test_dockedLeaf_terminalPartIsTheCard() throws {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: SplitTree(root: .leaf(id: leafID), focusedLeafID: leafID))
        let dock = NSView()

        fixture.container.attachDock(dock, toLeaf: leafID)

        let split = MCPAppDockLayout.split(
            leafRect: fixture.content,
            dockWidth: MCPAppDockLayout.defaultDockWidth(leafWidth: fixture.content.width)
        )
        XCTAssertEqual(try XCTUnwrap(card(for: leafID, in: fixture.container)).frame, split.terminalRect)
        XCTAssertEqual(dock.frame, split.dockRect)
    }

    func test_fullscreenDock_coversContainerBounds() throws {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: SplitTree(root: .leaf(id: leafID), focusedLeafID: leafID))
        let dock = NSView()
        fixture.container.attachDock(dock, toLeaf: leafID)

        fixture.container.setFullscreen(true, forLeaf: leafID)

        XCTAssertEqual(dock.frame, fixture.container.bounds)
        XCTAssertTrue(try XCTUnwrap(card(for: leafID, in: fixture.container)).isHidden)
    }

    func test_styleRoundTrip_reusesCardAndWrapperInstances() throws {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: SplitTree(root: .leaf(id: leafID), focusedLeafID: leafID))
        let originalCard = try XCTUnwrap(card(for: leafID, in: fixture.container))
        let originalWrapper = originalCard.scrollWrapper

        fixture.container.contentInsets = NSEdgeInsetsZero
        fixture.container.style = .lines
        let linesCard = try XCTUnwrap(card(for: leafID, in: fixture.container))
        XCTAssertTrue(linesCard === originalCard)
        XCTAssertTrue(linesCard.scrollWrapper === originalWrapper)
        XCTAssertEqual(linesCard.style, .lines)
        XCTAssertEqual(linesCard.frame, fixture.container.bounds)

        fixture.container.contentInsets = cardsInsets
        fixture.container.style = .cards
        let cardsCard = try XCTUnwrap(card(for: leafID, in: fixture.container))
        XCTAssertTrue(cardsCard === originalCard)
        XCTAssertTrue(cardsCard.scrollWrapper === originalWrapper)
        XCTAssertEqual(cardsCard.style, .cards)
        XCTAssertEqual(cardsCard.frame, fixture.content)
    }

    func test_switchingToLines_showsDividerLine() throws {
        let fixture = makeFixture()
        let a = UUID(), b = UUID()
        registerLeaf(a, in: fixture.registry)
        registerLeaf(b, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(a, b))

        fixture.container.contentInsets = NSEdgeInsetsZero
        fixture.container.style = .lines

        let divider = try XCTUnwrap(dividers(in: fixture.container).first)
        XCTAssertTrue(divider.showsLine)
        XCTAssertEqual(divider.frame, CGRect(x: 396.5, y: 0, width: 7, height: 600))
        XCTAssertEqual(try XCTUnwrap(card(for: a, in: fixture.container)).frame, CGRect(x: 0, y: 0, width: 399.5, height: 600))
        XCTAssertEqual(try XCTUnwrap(card(for: b, in: fixture.container)).frame, CGRect(x: 400.5, y: 0, width: 399.5, height: 600))
    }

    func test_changingContentInsets_relayouts() throws {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: SplitTree(root: .leaf(id: leafID), focusedLeafID: leafID))

        let insets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        fixture.container.contentInsets = insets

        XCTAssertEqual(try XCTUnwrap(card(for: leafID, in: fixture.container)).frame, CGRect(x: 12, y: 12, width: 776, height: 576))
    }

    func test_updateRegistry_dropsCards() {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        fixture.container.updateLayout(tree: SplitTree(root: .leaf(id: leafID), focusedLeafID: leafID))
        let original = card(for: leafID, in: fixture.container)
        XCTAssertNotNil(original)

        let fresh = SurfaceRegistry()
        fixture.container.updateRegistry(fresh)
        XCTAssertTrue(cards(in: fixture.container).isEmpty)

        registerLeaf(leafID, in: fresh)
        fixture.container.updateLayout(tree: SplitTree(root: .leaf(id: leafID), focusedLeafID: leafID))
        let rebuilt = card(for: leafID, in: fixture.container)
        XCTAssertNotNil(rebuilt)
        XCTAssertFalse(rebuilt === original)
    }

    func test_removedLeaf_dropsItsCard() {
        let fixture = makeFixture()
        let a = UUID(), b = UUID()
        registerLeaf(a, in: fixture.registry)
        registerLeaf(b, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(a, b))

        fixture.container.updateLayout(tree: SplitTree(root: .leaf(id: a), focusedLeafID: a))

        XCTAssertEqual(cards(in: fixture.container).map(\.leafID), [a])
    }

    func test_allowsZoom_trueInASplit() throws {
        let fixture = makeFixture()
        let a = UUID(), b = UUID()
        registerLeaf(a, in: fixture.registry)
        registerLeaf(b, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(a, b))
        XCTAssertTrue(try XCTUnwrap(card(for: a, in: fixture.container)).allowsZoom)
        XCTAssertTrue(try XCTUnwrap(card(for: b, in: fixture.container)).allowsZoom)
    }

    func test_activeCard_followsFocus_andInactiveSurfaceStaysDimmed() throws {
        let fixture = makeFixture()
        let a = UUID(), b = UUID()
        let surfaceA = registerLeaf(a, in: fixture.registry)
        let surfaceB = registerLeaf(b, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(a, b))

        XCTAssertTrue(try XCTUnwrap(card(for: a, in: fixture.container)).isActive)
        XCTAssertFalse(try XCTUnwrap(card(for: b, in: fixture.container)).isActive)
        XCTAssertEqual(surfaceA.alphaValue, 1.0, accuracy: 0.0001)
        XCTAssertEqual(surfaceB.alphaValue, 0.75, accuracy: 0.0001)

        fixture.container.surfaceDidBecomeActive(surfaceB)

        XCTAssertFalse(try XCTUnwrap(card(for: a, in: fixture.container)).isActive)
        XCTAssertTrue(try XCTUnwrap(card(for: b, in: fixture.container)).isActive)
        XCTAssertEqual(surfaceA.alphaValue, 0.75, accuracy: 0.0001)
        XCTAssertEqual(surfaceB.alphaValue, 1.0, accuracy: 0.0001)
    }

    func test_headerButton_reachesOnPaneHeaderActionWithLeafID() throws {
        let fixture = makeFixture()
        let a = UUID(), b = UUID()
        registerLeaf(a, in: fixture.registry)
        registerLeaf(b, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(a, b))
        var received: [(UUID, PaneHeaderAction)] = []
        fixture.container.onPaneHeaderAction = { received.append(($0, $1)) }

        let cardA = try XCTUnwrap(card(for: a, in: fixture.container))
        let button = try XCTUnwrap(descendant(of: cardA, identifier: AccessibilityID.PaneHeader.zoomButton(a)) as? NSButton)
        button.performClick(nil)

        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received.first?.0, a)
        XCTAssertEqual(received.first?.1, .toggleZoom)
    }

    func test_cardHeaderActionCallback_carriesTheCardsLeaf() throws {
        let fixture = makeFixture()
        let a = UUID(), b = UUID()
        registerLeaf(a, in: fixture.registry)
        registerLeaf(b, in: fixture.registry)
        fixture.container.updateLayout(tree: twoLeafTree(a, b))
        var received: [(UUID, PaneHeaderAction)] = []
        fixture.container.onPaneHeaderAction = { received.append(($0, $1)) }

        try XCTUnwrap(card(for: b, in: fixture.container)).onHeaderAction?(.close)

        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received.first?.0, b)
        XCTAssertEqual(received.first?.1, .close)
    }
}
