import XCTest
import AppKit
import GhosttyKit
@testable import Calyx

@MainActor
final class QuickTerminalControllerClipboardPresenterTests: XCTestCase {
    private var originalFree: ((ghostty_surface_t) -> Void)!
    private var surfaceControllers: [GhosttySurfaceController] = []

    override func setUp() {
        super.setUp()
        originalFree = GhosttySurfaceController.surfaceFreeFunction
        GhosttySurfaceController.surfaceFreeFunction = { _ in }
    }

    override func tearDown() {
        surfaceControllers.forEach { $0.freeSurface() }
        surfaceControllers = []
        GhosttySurfaceController.surfaceFreeFunction = originalFree
        super.tearDown()
    }

    private func makeSurface(address: Int) -> (SurfaceView, GhosttySurfaceController) {
        let view = SurfaceView(frame: .zero)
        let controller = GhosttySurfaceController(
            surfaceForTesting: UnsafeMutableRawPointer(bitPattern: address)!, view: view)
        view.surfaceController = controller
        surfaceControllers.append(controller)
        return (view, controller)
    }

    private func makeTab(containing view: SurfaceView) -> Tab {
        let registry = SurfaceRegistry()
        registry.commandLogStore = CommandLogStore()
        registry.sessionSurfaceMap = SessionSurfaceMap()
        registry.approvalInboxStore = ApprovalInboxStore()
        registry.agentHookApprovalMemory = AgentHookApprovalMemory()
        let surfaceID = UUID()
        registry._testInsert(view: view, id: surfaceID)
        return Tab(splitTree: SplitTree(leafID: surfaceID), registry: registry)
    }

    func test_ownedSurface_isPresentedByTheQuickTerminalItself() {
        let quickTerminal = QuickTerminalController()
        let (view, surface) = makeSurface(address: 0x3000)
        quickTerminal._setTabForTesting(makeTab(containing: view))

        let presenter = quickTerminal.clipboardConfirmationPresenter(for: surface)

        XCTAssertNotNil(presenter)
        XCTAssertTrue(presenter?.host === quickTerminal)
        XCTAssertTrue(quickTerminal.clipboardConfirmationPresenter(for: surface) === presenter)
        withExtendedLifetime(view) {}
    }

    func test_foreignSurface_hasNoQuickTerminalPresenter() {
        let quickTerminal = QuickTerminalController()
        let (ownedView, _) = makeSurface(address: 0x3000)
        let (foreignView, foreign) = makeSurface(address: 0x3100)
        quickTerminal._setTabForTesting(makeTab(containing: ownedView))

        XCTAssertNil(quickTerminal.clipboardConfirmationPresenter(for: foreign))
        withExtendedLifetime([ownedView, foreignView]) {}
    }

    func test_withoutATab_thereIsNoPresenter() {
        let quickTerminal = QuickTerminalController()
        let (view, surface) = makeSurface(address: 0x3000)

        XCTAssertNil(quickTerminal.clipboardConfirmationPresenter(for: surface))
        withExtendedLifetime(view) {}
    }
}
