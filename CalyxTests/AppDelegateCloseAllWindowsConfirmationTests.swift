import XCTest
import AppKit
@testable import Calyx

@MainActor
final class AppDelegateCloseAllWindowsConfirmationTests: XCTestCase {

    private final class RecordingAppDelegate: ConfirmQuitMockAppDelegate {
        private(set) var removedControllers: [ObjectIdentifier] = []

        override func requestSave() {}

        override func removeWindowController(_ controller: CalyxWindowController) {
            removedControllers.append(ObjectIdentifier(controller))
        }
    }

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

    private func makeController(running: Bool) -> CalyxWindowController {
        let registry = SurfaceRegistry()
        let surfaceID = UUID()
        registry._testInsert(view: SurfaceView(frame: .zero), id: surfaceID)
        registry._testSetNeedsConfirmQuit(surfaceID, running)
        let tab = Tab(title: "T", splitTree: SplitTree(leafID: surfaceID), registry: registry)
        let group = TabGroup(name: "G", tabs: [tab], activeTabID: tab.id)
        let session = WindowSession(groups: [group], activeGroupID: group.id)
        let window = CalyxWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        return CalyxWindowController(window: window, windowSession: session, restoring: true)
    }

    private func run(_ mock: RecordingAppDelegate) {
        let originalDelegate = NSApp.delegate
        NSApp.delegate = mock
        defer { NSApp.delegate = originalDelegate }
        withExtendedLifetime(mock) { mock.closeAllWindows() }
    }

    func test_closeAllWindows_running_cancel_closesNoWindow() {
        let mock = RecordingAppDelegate()
        let idle = makeController(running: false)
        let running = makeController(running: true)
        mock._testInsertWindowController(idle)
        mock._testInsertWindowController(running)
        answer = false

        run(mock)

        XCTAssertEqual(prompts, [.closeAllWindows])
        XCTAssertEqual(mock.removedControllers, [])
        XCTAssertFalse(idle.isClosingForShutdown)
        XCTAssertFalse(running.isClosingForShutdown)
    }

    func test_closeAllWindows_running_close_closesEveryWindowAfterOnePrompt() {
        let mock = RecordingAppDelegate()
        let idle = makeController(running: false)
        let running = makeController(running: true)
        mock._testInsertWindowController(idle)
        mock._testInsertWindowController(running)
        answer = true

        run(mock)

        XCTAssertEqual(prompts, [.closeAllWindows])
        XCTAssertEqual(Set(mock.removedControllers), [ObjectIdentifier(idle), ObjectIdentifier(running)])
    }

    func test_closeAllWindows_nothingRunning_closesWithoutPrompt() {
        let mock = RecordingAppDelegate()
        let idle = makeController(running: false)
        mock._testInsertWindowController(idle)
        answer = false

        run(mock)

        XCTAssertEqual(prompts, [])
        XCTAssertEqual(mock.removedControllers, [ObjectIdentifier(idle)])
    }
}
