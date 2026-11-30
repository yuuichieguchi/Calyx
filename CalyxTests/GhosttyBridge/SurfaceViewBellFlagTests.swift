import XCTest
import AppKit
import GhosttyKit
@testable import Calyx

@MainActor
final class SurfaceViewBellFlagTests: XCTestCase {
    private var originalFree: ((ghostty_surface_t) -> Void)!
    private var originalDeny: ((ghostty_surface_t, UnsafeMutableRawPointer?) -> Void)!
    private var originalScheduler: ((@escaping @MainActor () -> Void) -> Void)!
    private var surfaceControllers: [GhosttySurfaceController] = []
    private var windowControllers: [CalyxWindowController] = []
    @MainActor
    private final class BellPostRecorder {
        var posts: [ObjectIdentifier] = []
    }

    private let bellRecorder = BellPostRecorder()
    private var bellPosts: [ObjectIdentifier] {
        get { bellRecorder.posts }
        set { bellRecorder.posts = newValue }
    }
    private var observer: NSObjectProtocol?

    override func setUp() async throws {
        try await super.setUp()
        originalFree = GhosttySurfaceController.surfaceFreeFunction
        originalDeny = GhosttyClipboard.denyFunction
        originalScheduler = GhosttyClipboard.deliveryScheduler
        GhosttySurfaceController.surfaceFreeFunction = { _ in }
        GhosttyClipboard.denyFunction = { _, _ in }
        GhosttyClipboard.deliveryScheduler = { _ in }
        bellPosts = []
        observer = NotificationCenter.default.addObserver(forName: .ghosttyRingBell, object: nil, queue: nil) { [bellRecorder] note in
            guard let view = note.object as? SurfaceView else { return }
            let id = ObjectIdentifier(view)
            MainActor.assumeIsolated { bellRecorder.posts.append(id) }
        }
    }

    override func tearDown() async throws {
        closeWindowControllers()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        surfaceControllers.forEach { $0.pendingClipboardConfirmation = nil }
        surfaceControllers.forEach { $0.freeSurface() }
        surfaceControllers = []
        GhosttySurfaceController.surfaceFreeFunction = originalFree
        GhosttyClipboard.denyFunction = originalDeny
        GhosttyClipboard.deliveryScheduler = originalScheduler
        try await super.tearDown()
    }

    private func closeWindowControllers() {
        guard !windowControllers.isEmpty else { return }
        let originalDelegate = NSApp.delegate
        let closingDelegate = ConfirmQuitMockAppDelegate()
        NSApp.delegate = closingDelegate
        windowControllers.forEach { $0.window?.close() }
        windowControllers = []
        NSApp.delegate = originalDelegate
    }

    private func makeSurface(address: Int) -> (SurfaceView, GhosttySurfaceController) {
        let view = SurfaceView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let controller = GhosttySurfaceController(
            surfaceForTesting: UnsafeMutableRawPointer(bitPattern: address)!, view: view)
        view.surfaceController = controller
        surfaceControllers.append(controller)
        return (view, controller)
    }

    private func makeQuickTerminal(containing view: SurfaceView) -> QuickTerminalController {
        let registry = SurfaceRegistry()
        registry.commandLogStore = CommandLogStore()
        registry.sessionSurfaceMap = SessionSurfaceMap()
        registry.approvalInboxStore = ApprovalInboxStore()
        registry.agentHookApprovalMemory = AgentHookApprovalMemory()
        let surfaceID = UUID()
        registry._testInsert(view: view, id: surfaceID)
        let quickTerminal = QuickTerminalController()
        quickTerminal._setTabForTesting(Tab(splitTree: SplitTree(leafID: surfaceID), registry: registry))
        return quickTerminal
    }

    private func makeWindowController() -> CalyxWindowController {
        let registry = SurfaceRegistry()
        let surfaceID = UUID()
        registry._testInsert(view: SurfaceView(frame: .zero), id: surfaceID)
        let tab = Tab(title: "T", splitTree: SplitTree(leafID: surfaceID), registry: registry)
        let group = TabGroup(name: "G", tabs: [tab], activeTabID: tab.id)
        let session = WindowSession(groups: [group], activeGroupID: group.id)
        let window = CalyxWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false)
        let controller = CalyxWindowController(window: window, windowSession: session, restoring: true)
        windowControllers.append(controller)
        return controller
    }

    private func keyDownEvent() -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
    }

    private func waitingToken(for controller: GhosttySurfaceController) -> ClipboardConfirmationToken {
        let token = ClipboardConfirmationToken(
            surfaceController: controller, state: UnsafeMutableRawPointer(bitPattern: 0xA000),
            payload: ClipboardConfirmPayload(kind: .osc52Read, contents: [], available: [], canRemember: false, displayText: ""))
        controller.pendingClipboardConfirmation = token
        return token
    }

    func test_bellFlag_startsFalse() {
        let (view, _) = makeSurface(address: 0x1000)

        XCTAssertFalse(view.bellRinging)
    }

    func test_ringBellNotification_setsTheFlagForThatSurfaceOnly() {
        let (view, _) = makeSurface(address: 0x1000)
        let (other, _) = makeSurface(address: 0x1100)

        NotificationCenter.default.post(name: .ghosttyRingBell, object: view)

        XCTAssertTrue(view.bellRinging)
        XCTAssertFalse(other.bellRinging)
    }

    func test_hostRingBell_setsTheFlag_forBothHosts() {
        let (qtView, qtSurface) = makeSurface(address: 0x1000)
        let quickTerminal = makeQuickTerminal(containing: qtView)
        let (wcView, wcSurface) = makeSurface(address: 0x1100)
        let windowController = makeWindowController()

        quickTerminal.ringBell(qtSurface)
        windowController.ringBell(wcSurface)

        XCTAssertTrue(qtView.bellRinging)
        XCTAssertTrue(wcView.bellRinging)
    }

    func test_focusGain_clearsTheFlag() {
        let (view, _) = makeSurface(address: 0x1000)
        view.surfaceController = nil
        NotificationCenter.default.post(name: .ghosttyRingBell, object: view)

        XCTAssertTrue(view.becomeFirstResponder())

        XCTAssertFalse(view.bellRinging)
    }

    func test_keyDown_clearsTheFlag() {
        let (view, _) = makeSurface(address: 0x1000)
        view.surfaceController = nil
        NotificationCenter.default.post(name: .ghosttyRingBell, object: view)

        view.keyDown(with: keyDownEvent())

        XCTAssertFalse(view.bellRinging)
    }

    func test_bothHosts_reportTheFlag() {
        let (qtView, qtSurface) = makeSurface(address: 0x1000)
        let quickTerminal = makeQuickTerminal(containing: qtView)
        let (wcView, wcSurface) = makeSurface(address: 0x1100)
        let windowController = makeWindowController()

        XCTAssertFalse(quickTerminal.isBellRinging(qtSurface))
        XCTAssertFalse(windowController.isBellRinging(wcSurface))

        NotificationCenter.default.post(name: .ghosttyRingBell, object: qtView)
        NotificationCenter.default.post(name: .ghosttyRingBell, object: wcView)

        XCTAssertTrue(quickTerminal.isBellRinging(qtSurface))
        XCTAssertTrue(windowController.isBellRinging(wcSurface))
    }

    func test_waitingDeliveries_ringOnce_untilFocusClearsTheFlag() throws {
        let (view, surface) = makeSurface(address: 0x1000)
        let quickTerminal = makeQuickTerminal(containing: view)
        let presenter = try XCTUnwrap(quickTerminal.clipboardConfirmationPresenter(for: surface))
        let id = ObjectIdentifier(view)

        let first = waitingToken(for: surface)
        presenter.deliver(first, for: surface)
        XCTAssertEqual(bellPosts.filter { $0 == id }.count, 1)

        let second = waitingToken(for: surface)
        presenter.deliver(second, for: surface)
        XCTAssertEqual(bellPosts.filter { $0 == id }.count, 1)

        view.surfaceController = nil
        XCTAssertTrue(view.becomeFirstResponder())
        XCTAssertTrue(view.resignFirstResponder())
        view.surfaceController = surface
        bellPosts = []

        let third = waitingToken(for: surface)
        presenter.deliver(third, for: surface)
        XCTAssertEqual(bellPosts.filter { $0 == id }.count, 1)
    }
}
