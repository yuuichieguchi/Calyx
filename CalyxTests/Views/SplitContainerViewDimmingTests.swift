import AppKit
import XCTest
@testable import Calyx

@MainActor
final class SplitContainerViewDimmingTests: XCTestCase {
    private static let activeAlpha: CGFloat = 1.0

    private static let inactiveAlpha: CGFloat = 0.75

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

    private func card(hosting surface: SurfaceView, in container: SplitContainerView) -> PaneCardView? {
        installedCards(in: container).first { $0.scrollWrapper.surfaceView === surface }
    }

    @MainActor
    private final class RecordingFocusHost: SurfaceFocusHost {
        private(set) var receivedSurfaces: [SurfaceView] = []

        func surfaceDidBecomeActive(_ surfaceView: SurfaceView) {
            receivedSurfaces.append(surfaceView)
        }
    }

    func testSinglePaneIsNeverDimmed() {
        let fixture = makeFixture()
        let leafID = UUID()
        registerLeaf(leafID, in: fixture.registry)
        let tree = SplitTree(root: .leaf(id: leafID), focusedLeafID: leafID)

        fixture.container.updateLayout(tree: tree)

        let cards = installedCards(in: fixture.container)
        XCTAssertEqual(
            cards.count,
            1,
            "A single-leaf tree must install exactly one SurfaceScrollView wrapper"
        )
        guard let only = cards.first else {
            XCTFail("No SurfaceScrollView wrapper was installed for the single leaf")
            return
        }
        XCTAssertEqual(
            only.scrollWrapper.surfaceView.alphaValue,
            Self.activeAlpha,
            accuracy: 0.0001,
            "A single-pane tab must keep alphaValue == 1.0 (no dimming)"
        )
    }

    func testTwoPaneSplitDimsInactivePane() {
        let fixture = makeFixture()
        let firstLeafID = UUID()
        let secondLeafID = UUID()
        registerLeaf(firstLeafID, in: fixture.registry)
        registerLeaf(secondLeafID, in: fixture.registry)
        let root = SplitNode.split(SplitData(
            direction: .horizontal,
            ratio: 0.5,
            first: .leaf(id: firstLeafID),
            second: .leaf(id: secondLeafID)
        ))
        let tree = SplitTree(root: root, focusedLeafID: firstLeafID)

        fixture.container.updateLayout(tree: tree)

        let cards = installedCards(in: fixture.container)
        XCTAssertEqual(
            cards.count,
            2,
            "A 2-leaf split tree must install exactly two SurfaceScrollView wrappers"
        )

        guard
            let firstSurface = fixture.registry.view(for: firstLeafID),
            let secondSurface = fixture.registry.view(for: secondLeafID)
        else {
            XCTFail("Registry must provide SurfaceView instances for the two leaves")
            return
        }

        XCTAssertEqual(
            firstSurface.alphaValue,
            Self.activeAlpha,
            accuracy: 0.0001,
            "The active (focused) pane must have alphaValue == 1.0"
        )
        XCTAssertEqual(
            secondSurface.alphaValue,
            Self.inactiveAlpha,
            accuracy: 0.0001,
            "The inactive pane must have alphaValue == 0.75"
        )
    }

    func testSurfaceDidBecomeActiveSwitchesDimming() {
        let fixture = makeFixture()
        let firstLeafID = UUID()
        let secondLeafID = UUID()
        registerLeaf(firstLeafID, in: fixture.registry)
        registerLeaf(secondLeafID, in: fixture.registry)
        let root = SplitNode.split(SplitData(
            direction: .horizontal,
            ratio: 0.5,
            first: .leaf(id: firstLeafID),
            second: .leaf(id: secondLeafID)
        ))
        let tree = SplitTree(root: root, focusedLeafID: firstLeafID)
        fixture.container.updateLayout(tree: tree)

        guard
            let firstSurface = fixture.registry.view(for: firstLeafID),
            let secondSurface = fixture.registry.view(for: secondLeafID)
        else {
            XCTFail("Registry must provide SurfaceView instances for the two leaves")
            return
        }

        XCTAssertEqual(
            firstSurface.alphaValue,
            Self.activeAlpha,
            accuracy: 0.0001,
            "Precondition: first pane starts active"
        )
        XCTAssertEqual(
            secondSurface.alphaValue,
            Self.inactiveAlpha,
            accuracy: 0.0001,
            "Precondition: second pane starts dimmed"
        )

        fixture.container.surfaceDidBecomeActive(secondSurface)

        XCTAssertEqual(
            firstSurface.alphaValue,
            Self.inactiveAlpha,
            accuracy: 0.0001,
            "After surfaceDidBecomeActive(second), the first pane must be dimmed to 0.75"
        )
        XCTAssertEqual(
            secondSurface.alphaValue,
            Self.activeAlpha,
            accuracy: 0.0001,
            "After surfaceDidBecomeActive(second), the second pane must be opaque at 1.0"
        )
    }

    func testUpdateLayoutReseedsActiveLeafFromTreeWhenStale() {
        let fixture = makeFixture()
        let oldFirstID = UUID()
        let oldSecondID = UUID()
        registerLeaf(oldFirstID, in: fixture.registry)
        registerLeaf(oldSecondID, in: fixture.registry)
        let oldRoot = SplitNode.split(SplitData(
            direction: .horizontal,
            ratio: 0.5,
            first: .leaf(id: oldFirstID),
            second: .leaf(id: oldSecondID)
        ))
        fixture.container.updateLayout(tree: SplitTree(root: oldRoot, focusedLeafID: oldFirstID))

        if let oldFirst = fixture.registry.view(for: oldFirstID),
           let oldSecond = fixture.registry.view(for: oldSecondID) {
            XCTAssertEqual(oldFirst.alphaValue, Self.activeAlpha, accuracy: 0.0001)
            XCTAssertEqual(oldSecond.alphaValue, Self.inactiveAlpha, accuracy: 0.0001)
        }

        let freshRegistry = SurfaceRegistry()
        fixture.container.updateRegistry(freshRegistry)

        let newFirstID = UUID()
        let newSecondID = UUID()
        XCTAssertNotEqual(newFirstID, oldFirstID)
        XCTAssertNotEqual(newSecondID, oldSecondID)

        registerLeaf(newFirstID, in: freshRegistry)
        registerLeaf(newSecondID, in: freshRegistry)

        let newRoot = SplitNode.split(SplitData(
            direction: .horizontal,
            ratio: 0.5,
            first: .leaf(id: newFirstID),
            second: .leaf(id: newSecondID)
        ))
        fixture.container.updateLayout(tree: SplitTree(root: newRoot, focusedLeafID: newFirstID))

        guard
            let newFirst = freshRegistry.view(for: newFirstID),
            let newSecond = freshRegistry.view(for: newSecondID)
        else {
            XCTFail("Fresh registry must provide SurfaceView instances for the newly added leaves")
            return
        }
        XCTAssertEqual(
            newFirst.alphaValue,
            Self.activeAlpha,
            accuracy: 0.0001,
            "After reseeding from the new tree's focusedLeafID, the new first leaf must be active"
        )
        XCTAssertEqual(
            newSecond.alphaValue,
            Self.inactiveAlpha,
            accuracy: 0.0001,
            "After reseeding, the new second leaf must be dimmed"
        )
    }

    func testCollapseToSinglePaneForcesAllOpaque() {
        let fixture = makeFixture()
        let firstLeafID = UUID()
        let secondLeafID = UUID()
        registerLeaf(firstLeafID, in: fixture.registry)
        registerLeaf(secondLeafID, in: fixture.registry)
        let splitRoot = SplitNode.split(SplitData(
            direction: .horizontal,
            ratio: 0.5,
            first: .leaf(id: firstLeafID),
            second: .leaf(id: secondLeafID)
        ))
        fixture.container.updateLayout(tree: SplitTree(root: splitRoot, focusedLeafID: firstLeafID))

        if let secondSurface = fixture.registry.view(for: secondLeafID) {
            XCTAssertEqual(
                secondSurface.alphaValue,
                Self.inactiveAlpha,
                accuracy: 0.0001,
                "Precondition: second pane is dimmed in the two-pane state"
            )
        }

        let collapsedTree = SplitTree(root: .leaf(id: firstLeafID), focusedLeafID: firstLeafID)
        fixture.container.updateLayout(tree: collapsedTree)

        guard let firstSurface = fixture.registry.view(for: firstLeafID) else {
            XCTFail("Registry must still provide the surviving SurfaceView")
            return
        }
        XCTAssertEqual(
            firstSurface.alphaValue,
            Self.activeAlpha,
            accuracy: 0.0001,
            "Collapsing to a single pane must force the surviving surface's alphaValue back to 1.0"
        )
    }

    func testSurfaceHasFocusHostProperty() {
        let surfaceView = SurfaceView(frame: .zero)
        var host: RecordingFocusHost? = RecordingFocusHost()

        surfaceView.focusHost = host
        XCTAssertTrue(
            surfaceView.focusHost === host,
            "SurfaceView.focusHost getter must return the assigned conformer"
        )

        weak let weakHostProbe = host
        host = nil
        XCTAssertNil(
            weakHostProbe,
            "The local strong reference was released; the probe must witness deallocation"
        )
        XCTAssertNil(
            surfaceView.focusHost,
            "SurfaceView.focusHost must be declared `weak` so it auto-clears when the host deallocates"
        )

        let liveHost = RecordingFocusHost()
        surfaceView.focusHost = liveHost
        (surfaceView.focusHost as? SurfaceFocusHost)?.surfaceDidBecomeActive(surfaceView)
        XCTAssertEqual(
            liveHost.receivedSurfaces.count,
            1,
            "SurfaceFocusHost.surfaceDidBecomeActive must be callable on a stored focusHost"
        )
        XCTAssertTrue(
            liveHost.receivedSurfaces.first === surfaceView,
            "The host must receive the exact SurfaceView that invoked it"
        )
    }

    func testOnActiveLeafChangeFiresOnRealTransition() {
        let fixture = makeFixture()
        let firstLeafID = UUID()
        let secondLeafID = UUID()
        let firstSurface = registerLeaf(firstLeafID, in: fixture.registry)
        let secondSurface = registerLeaf(secondLeafID, in: fixture.registry)
        let root = SplitNode.split(SplitData(
            direction: .horizontal,
            ratio: 0.5,
            first: .leaf(id: firstLeafID),
            second: .leaf(id: secondLeafID)
        ))
        fixture.container.updateLayout(tree: SplitTree(root: root, focusedLeafID: firstLeafID))
        _ = firstSurface

        var received: [UUID] = []
        fixture.container.onActiveLeafChange = { leafID in
            received.append(leafID)
        }

        fixture.container.surfaceDidBecomeActive(secondSurface)

        XCTAssertEqual(
            received.count,
            1,
            "onActiveLeafChange must fire exactly once for a real focus transition"
        )
        XCTAssertEqual(
            received.first,
            secondLeafID,
            "onActiveLeafChange must receive the newly-active leaf's UUID"
        )
    }

    func testOnActiveLeafChangeNotFiredOnNoOpReactivation() {
        let fixture = makeFixture()
        let firstLeafID = UUID()
        let secondLeafID = UUID()
        registerLeaf(firstLeafID, in: fixture.registry)
        let secondSurface = registerLeaf(secondLeafID, in: fixture.registry)
        let root = SplitNode.split(SplitData(
            direction: .horizontal,
            ratio: 0.5,
            first: .leaf(id: firstLeafID),
            second: .leaf(id: secondLeafID)
        ))
        fixture.container.updateLayout(tree: SplitTree(root: root, focusedLeafID: firstLeafID))

        var received: [UUID] = []
        fixture.container.onActiveLeafChange = { leafID in
            received.append(leafID)
        }

        fixture.container.surfaceDidBecomeActive(secondSurface)
        XCTAssertEqual(
            received.count,
            1,
            "Precondition: the first call to surfaceDidBecomeActive must fire the callback once"
        )

        fixture.container.surfaceDidBecomeActive(secondSurface)

        XCTAssertEqual(
            received.count,
            1,
            "onActiveLeafChange must NOT fire when surfaceDidBecomeActive is called with the already-active surface"
        )
    }

    func testOnActiveLeafChangeNotFiredForUnregisteredSurface() {
        let fixture = makeFixture()
        let firstLeafID = UUID()
        let secondLeafID = UUID()
        registerLeaf(firstLeafID, in: fixture.registry)
        registerLeaf(secondLeafID, in: fixture.registry)
        let root = SplitNode.split(SplitData(
            direction: .horizontal,
            ratio: 0.5,
            first: .leaf(id: firstLeafID),
            second: .leaf(id: secondLeafID)
        ))
        fixture.container.updateLayout(tree: SplitTree(root: root, focusedLeafID: firstLeafID))

        var received: [UUID] = []
        fixture.container.onActiveLeafChange = { leafID in
            received.append(leafID)
        }

        let unregisteredSurface = SurfaceView(frame: .zero)
        XCTAssertNil(
            fixture.registry.id(for: unregisteredSurface),
            "Precondition: the unregistered surface must not be resolvable in the registry"
        )

        fixture.container.surfaceDidBecomeActive(unregisteredSurface)

        XCTAssertTrue(
            received.isEmpty,
            "onActiveLeafChange must NOT fire when the surface is not resolvable in the registry"
        )
    }

    func testOnActiveLeafChangeFiresOnTransitionToDifferentLeafInFreshRegistry() {
        let fixture = makeFixture()
        let oldFirstID = UUID()
        let oldSecondID = UUID()
        registerLeaf(oldFirstID, in: fixture.registry)
        registerLeaf(oldSecondID, in: fixture.registry)
        let oldRoot = SplitNode.split(SplitData(
            direction: .horizontal,
            ratio: 0.5,
            first: .leaf(id: oldFirstID),
            second: .leaf(id: oldSecondID)
        ))
        fixture.container.updateLayout(tree: SplitTree(root: oldRoot, focusedLeafID: oldFirstID))

        let freshRegistry = SurfaceRegistry()
        fixture.container.updateRegistry(freshRegistry)

        let newFirstID = UUID()
        let newSecondID = UUID()
        registerLeaf(newFirstID, in: freshRegistry)
        let newSecondSurface = registerLeaf(newSecondID, in: freshRegistry)
        let newRoot = SplitNode.split(SplitData(
            direction: .horizontal,
            ratio: 0.5,
            first: .leaf(id: newFirstID),
            second: .leaf(id: newSecondID)
        ))
        fixture.container.updateLayout(tree: SplitTree(root: newRoot, focusedLeafID: newFirstID))

        var received: [UUID] = []
        fixture.container.onActiveLeafChange = { leafID in
            received.append(leafID)
        }

        fixture.container.surfaceDidBecomeActive(newSecondSurface)

        XCTAssertEqual(
            received.count,
            1,
            "onActiveLeafChange must fire on a real transition in the fresh registry"
        )
        XCTAssertEqual(
            received.first,
            newSecondID,
            "onActiveLeafChange must carry the newly-active leaf's UUID after the registry swap"
        )
    }
}
