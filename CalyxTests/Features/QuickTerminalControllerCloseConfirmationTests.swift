import XCTest
import AppKit
@testable import Calyx

@MainActor
final class QuickTerminalControllerCloseConfirmationTests: XCTestCase {

    private var prompts: [CloseConfirmation.Prompt] = []
    private var answer = false

    override func setUp() {
        super.setUp()
        prompts = []
        answer = false
        CloseConfirmation._responderForTesting = { [unowned self] prompt in
            prompts.append(prompt)
            return answer
        }
    }

    override func tearDown() {
        CloseConfirmation._responderForTesting = nil
        super.tearDown()
    }

    private func makeController(running: Bool) -> (QuickTerminalController, Tab, UUID, SurfaceView) {
        let registry = SurfaceRegistry()
        registry.commandLogStore = CommandLogStore()
        registry.sessionSurfaceMap = SessionSurfaceMap()
        registry.approvalInboxStore = ApprovalInboxStore()
        registry.agentHookApprovalMemory = AgentHookApprovalMemory()
        let surfaceID = UUID()
        let surfaceView = SurfaceView(frame: .zero)
        registry._testInsert(view: surfaceView, id: surfaceID)
        registry._testSetNeedsConfirmQuit(surfaceID, running)
        let tab = Tab(splitTree: SplitTree(leafID: surfaceID), registry: registry)
        let controller = QuickTerminalController()
        controller._setTabForTesting(tab)
        return (controller, tab, surfaceID, surfaceView)
    }

    func test_processAlive_cancel_keepsQuickTerminalTab() {
        let (controller, tab, surfaceID, view) = makeController(running: true)
        answer = false

        controller.processCloseSurface(surfaceView: view, processAlive: true)

        XCTAssertEqual(prompts, [.closeTerminal])
        XCTAssertTrue(controller._tabForTesting === tab)
        XCTAssertTrue(tab.registry.contains(surfaceID))
    }

    func test_processAlive_close_tearsDownQuickTerminalTab() {
        let (controller, tab, surfaceID, view) = makeController(running: true)
        answer = true

        controller.processCloseSurface(surfaceView: view, processAlive: true)

        XCTAssertEqual(prompts, [.closeTerminal])
        XCTAssertNil(controller._tabForTesting)
        XCTAssertFalse(tab.registry.contains(surfaceID))
    }

    func test_notification_processAlive_cancel_keepsQuickTerminalTab() {
        let (controller, tab, _, view) = makeController(running: true)
        answer = false

        NotificationCenter.default.post(name: .ghosttyCloseSurface, object: view, userInfo: ["process_alive": true])

        XCTAssertEqual(prompts, [.closeTerminal])
        XCTAssertTrue(controller._tabForTesting === tab)
    }

    func test_processNotAlive_closesWithoutPrompt() {
        let (controller, _, _, view) = makeController(running: true)
        answer = false

        controller.processCloseSurface(surfaceView: view, processAlive: false)

        XCTAssertEqual(prompts, [])
        XCTAssertNil(controller._tabForTesting)
    }

    func test_beingDestroyed_isNoOpWithoutPrompt() {
        let (controller, tab, surfaceID, view) = makeController(running: true)
        tab.registry._testMarkBeingDestroyed(surfaceID)
        answer = true

        controller.processCloseSurface(surfaceView: view, processAlive: true)

        XCTAssertEqual(prompts, [])
        XCTAssertTrue(controller._tabForTesting === tab)
    }

    func test_tabClearedDuringPrompt_closeAnswer_isSafeNoOp() {
        let (controller, _, _, view) = makeController(running: true)
        answer = true
        CloseConfirmation._responderForTesting = { [unowned self] prompt in
            prompts.append(prompt)
            controller._setTabForTesting(nil)
            return answer
        }

        controller.processCloseSurface(surfaceView: view, processAlive: true)

        XCTAssertEqual(prompts, [.closeTerminal])
        XCTAssertNil(controller._tabForTesting)
    }
}
