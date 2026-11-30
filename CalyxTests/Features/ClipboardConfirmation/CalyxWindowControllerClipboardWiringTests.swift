import XCTest
import AppKit
import GhosttyKit
@testable import Calyx

@MainActor
final class CalyxWindowControllerClipboardWiringTests: XCTestCase {

    final class KeyableCalyxWindow: CalyxWindow {
        var reportsKey = true
        override var isKeyWindow: Bool { reportsKey }
    }

    @MainActor
    private final class Recorder {
        var denies: [Int] = []
        var completes: [Int] = []
        var bells: [ObjectIdentifier] = []
        var scheduled: [@MainActor () -> Void] = []
    }

    private struct Pane {
        let view: SurfaceView
        let surface: GhosttySurfaceController
    }

    private let recorder = Recorder()
    private let fixture = ClipboardCStructFixture()
    private var bellObserver: NSObjectProtocol?
    private var windowController: CalyxWindowController?
    private var window: KeyableCalyxWindow!
    private var stubSurfaces: [GhosttySurfaceController] = []

    private var groupA: TabGroup!
    private var groupB: TabGroup!
    private var tabA0: Tab!
    private var tabA1: Tab!
    private var tabB0: Tab!
    private var a0: Pane!
    private var a1: Pane!
    private var a1b: Pane!
    private var b0: Pane!

    private var originalFree: ((ghostty_surface_t) -> Void)!
    private var originalSetFocus: ((ghostty_surface_t, Bool) -> Void)!
    private var originalRefresh: ((ghostty_surface_t) -> Void)!
    private var originalSetContentScale: ((ghostty_surface_t, Double, Double) -> Void)!
    private var originalComplete: ((ghostty_surface_t, ClipboardCompletion, UnsafeMutableRawPointer?) -> Void)!
    private var originalDeny: ((ghostty_surface_t, UnsafeMutableRawPointer?) -> Void)!
    private var originalScheduler: ((@escaping @MainActor () -> Void) -> Void)!
    private var originalLookup: ((GhosttySurfaceController) -> ClipboardConfirmationPresenter?)!

    private let stateA1 = UnsafeMutableRawPointer(bitPattern: 0xA100)!
    private let stateB0 = UnsafeMutableRawPointer(bitPattern: 0xB000)!
    private let stateA0 = UnsafeMutableRawPointer(bitPattern: 0xA000)!
    private let stateA1b = UnsafeMutableRawPointer(bitPattern: 0xA1B0)!

    override func setUp() async throws {
        try await super.setUp()
        originalFree = GhosttySurfaceController.surfaceFreeFunction
        originalSetFocus = GhosttySurfaceController.surfaceSetFocusFunction
        originalRefresh = GhosttySurfaceController.surfaceRefreshFunction
        originalSetContentScale = GhosttySurfaceController.surfaceSetContentScaleFunction
        originalComplete = GhosttyClipboard.completeFunction
        originalDeny = GhosttyClipboard.denyFunction
        originalScheduler = GhosttyClipboard.deliveryScheduler
        originalLookup = GhosttyClipboard.presenterLookup

        GhosttySurfaceController.surfaceFreeFunction = { _ in }
        GhosttySurfaceController.surfaceSetFocusFunction = { _, _ in }
        GhosttySurfaceController.surfaceRefreshFunction = { _ in }
        GhosttySurfaceController.surfaceSetContentScaleFunction = { _, _, _ in }
        GhosttyClipboard.completeFunction = { [recorder] _, _, state in
            recorder.completes.append(Int(bitPattern: state))
        }
        GhosttyClipboard.denyFunction = { [recorder] _, state in
            recorder.denies.append(Int(bitPattern: state))
        }
        GhosttyClipboard.deliveryScheduler = { [recorder] work in
            recorder.scheduled.append(work)
        }
        GhosttyClipboard.presenterLookup = { [weak self] surface in
            self?.windowController?.clipboardConfirmationPresenter(for: surface)
        }
        bellObserver = NotificationCenter.default.addObserver(
            forName: .ghosttyRingBell, object: nil, queue: nil
        ) { [recorder] note in
            guard let view = note.object as? SurfaceView else { return }
            let id = ObjectIdentifier(view)
            MainActor.assumeIsolated { recorder.bells.append(id) }
        }

        a0 = makePane(address: 0x1000)
        a1 = makePane(address: 0x1100)
        a1b = makePane(address: 0x1200)
        b0 = makePane(address: 0x2000)
        tabA0 = makeTab(title: "A0", pane: a0)
        tabA1 = makeSplitTab(title: "A1", focused: a1, sibling: a1b)
        tabB0 = makeTab(title: "B0", pane: b0)
        groupA = TabGroup(name: "A", tabs: [tabA0, tabA1], activeTabID: tabA0.id)
        groupB = TabGroup(name: "B", tabs: [tabB0], activeTabID: tabB0.id)
        let session = WindowSession(groups: [groupA, groupB], activeGroupID: groupA.id)
        window = KeyableCalyxWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false)
        windowController = CalyxWindowController(window: window, windowSession: session, restoring: true)
    }

    override func tearDown() async throws {
        closeWindowNow()
        if let bellObserver { NotificationCenter.default.removeObserver(bellObserver) }
        bellObserver = nil
        stubSurfaces.forEach { $0.freeSurface() }
        stubSurfaces = []
        recorder.scheduled = []
        GhosttySurfaceController.surfaceFreeFunction = originalFree
        GhosttySurfaceController.surfaceSetFocusFunction = originalSetFocus
        GhosttySurfaceController.surfaceRefreshFunction = originalRefresh
        GhosttySurfaceController.surfaceSetContentScaleFunction = originalSetContentScale
        GhosttyClipboard.completeFunction = originalComplete
        GhosttyClipboard.denyFunction = originalDeny
        GhosttyClipboard.deliveryScheduler = originalScheduler
        GhosttyClipboard.presenterLookup = originalLookup
        try await super.tearDown()
    }

    private func makePane(address: Int) -> Pane {
        let view = SurfaceView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let surface = GhosttySurfaceController(
            surfaceForTesting: UnsafeMutableRawPointer(bitPattern: address)!, view: view)
        stubSurfaces.append(surface)
        return Pane(view: view, surface: surface)
    }

    private func makeTab(title: String, pane: Pane) -> Tab {
        let registry = SurfaceRegistry()
        let surfaceID = UUID()
        registry._testInsert(view: pane.view, id: surfaceID, controller: pane.surface)
        return Tab(title: title, splitTree: SplitTree(leafID: surfaceID), registry: registry)
    }

    private func makeSplitTab(title: String, focused: Pane, sibling: Pane) -> Tab {
        let registry = SurfaceRegistry()
        let focusedID = UUID()
        let siblingID = UUID()
        registry._testInsert(view: focused.view, id: focusedID, controller: focused.surface)
        registry._testInsert(view: sibling.view, id: siblingID, controller: sibling.surface)
        var tree = SplitTree(leafID: focusedID).insert(at: focusedID, direction: .horizontal, newID: siblingID).tree
        tree.focusedLeafID = focusedID
        return Tab(title: title, splitTree: tree, registry: registry)
    }

    private func closeWindowNow() {
        guard let windowController else { return }
        let originalDelegate = NSApp.delegate
        let closingDelegate = ConfirmQuitMockAppDelegate()
        NSApp.delegate = closingDelegate
        windowController.window?.close()
        NSApp.delegate = originalDelegate
        self.windowController = nil
    }

    private func showSheetForA1ByActivatingItsTab() throws -> ClipboardConfirmationToken {
        requestPaste(from: a1, state: stateA1)
        drain()
        let token = try XCTUnwrap(a1.surface.pendingClipboardConfirmation)
        let presenter = try XCTUnwrap(self.presenter)
        windowController?.switchToTab(id: tabA1.id)
        drain()
        XCTAssertTrue(presenter.sheetToken === token, "activating A1 must present a1's waiting request")
        return token
    }

    private func makeFirstResponder(_ pane: Pane) {
        if pane.view.window !== window {
            window.contentView?.addSubview(pane.view)
        }
        XCTAssertTrue(window.makeFirstResponder(pane.view))
        XCTAssertTrue(pane.view.focused)
    }

    private func requestPaste(from pane: Pane, state: UnsafeMutableRawPointer) {
        let confirm = fixture.confirm([.init(mime: "text/plain", bytes: Array("rm -rf ~\n".utf8))])
        GhosttyClipboard.handleConfirm(
            surfaceController: pane.surface, confirm: confirm, state: state, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
    }

    private func drain() {
        while !recorder.scheduled.isEmpty {
            let batch = recorder.scheduled
            recorder.scheduled = []
            batch.forEach { $0() }
        }
    }

    private var presenter: ClipboardConfirmationPresenter? {
        windowController?.clipboardConfirmationPresenter(for: a0.surface)
    }

    func test_everyPaneOfEveryTabAndGroup_isServedByTheWindowsOnePresenter_andAForeignPaneIsNot() throws {
        let controller = try XCTUnwrap(windowController)
        let foreign = makePane(address: 0x9000)

        let shared = try XCTUnwrap(controller.clipboardConfirmationPresenter(for: a0.surface))

        XCTAssertTrue(controller.clipboardConfirmationPresenter(for: a1.surface) === shared)
        XCTAssertTrue(controller.clipboardConfirmationPresenter(for: b0.surface) === shared)
        XCTAssertTrue(shared.host === controller)
        XCTAssertNil(controller.clipboardConfirmationPresenter(for: foreign.surface))
    }

    func test_tabID_namesTheTabHoldingEachPane() throws {
        let controller = try XCTUnwrap(windowController)

        XCTAssertEqual(controller.tabID(of: a0.surface), tabA0.id)
        XCTAssertEqual(controller.tabID(of: a1.surface), tabA1.id)
        XCTAssertEqual(controller.tabID(of: b0.surface), tabB0.id)
    }

    func test_isFocused_isFalseForTheFirstResponderPaneOfABackgroundTab_butTrueForTheActiveTabs() throws {
        let controller = try XCTUnwrap(windowController)

        makeFirstResponder(a1)
        XCTAssertFalse(controller.isFocused(a1.surface))

        makeFirstResponder(a0)
        XCTAssertTrue(controller.isFocused(a0.surface))
    }

    func test_isFocused_isFalseForTheFirstResponderPaneOfAnotherGroupsActiveTab() throws {
        let controller = try XCTUnwrap(windowController)

        makeFirstResponder(b0)

        XCTAssertFalse(controller.isFocused(b0.surface))
    }

    func test_isFocused_isFalseWhenTheWindowIsNotKey_evenForTheActiveTabsFirstResponder() throws {
        let controller = try XCTUnwrap(windowController)
        makeFirstResponder(a0)
        window.reportsKey = false

        XCTAssertFalse(controller.isFocused(a0.surface))
    }

    func test_requestFromTheFirstResponderPaneOfABackgroundTab_ringsItsBellAndWaits_withoutDenyOrTabSwitch() throws {
        makeFirstResponder(a1)

        requestPaste(from: a1, state: stateA1)
        drain()

        XCTAssertEqual(recorder.bells, [ObjectIdentifier(a1.view)])
        XCTAssertEqual(recorder.denies, [])
        XCTAssertEqual(recorder.completes, [])
        let token = try XCTUnwrap(a1.surface.pendingClipboardConfirmation)
        XCTAssertFalse(token.isResolved)
        XCTAssertEqual(groupA.activeTabID, tabA0.id)
        XCTAssertEqual(windowController?.windowSession.activeGroupID, groupA.id)
        XCTAssertNil(presenter?.sheetToken)
        XCTAssertNil(window.attachedSheet)
    }

    func test_requestFromAPaneOfAnotherGroup_ringsItsBellAndWaits_withoutSwitchingGroupOrTab() throws {
        makeFirstResponder(b0)

        requestPaste(from: b0, state: stateB0)
        drain()

        XCTAssertEqual(recorder.bells, [ObjectIdentifier(b0.view)])
        XCTAssertEqual(recorder.denies, [])
        XCTAssertEqual(b0.surface.pendingClipboardConfirmation?.isResolved, false)
        XCTAssertEqual(windowController?.windowSession.activeGroupID, groupA.id)
        XCTAssertEqual(groupA.activeTabID, tabA0.id)
        XCTAssertEqual(groupB.activeTabID, tabB0.id)
        XCTAssertNil(presenter?.sheetToken)
        XCTAssertNil(window.attachedSheet)
    }

    func test_waitingRequestsFromTwoBackgroundTabs_neitherDeniesTheOther_andEachRingsOnce() throws {
        requestPaste(from: a1, state: stateA1)
        drain()
        requestPaste(from: b0, state: stateB0)
        drain()

        XCTAssertEqual(recorder.bells, [ObjectIdentifier(a1.view), ObjectIdentifier(b0.view)])
        XCTAssertEqual(recorder.denies, [])
        XCTAssertEqual(a1.surface.pendingClipboardConfirmation?.isResolved, false)
        XCTAssertEqual(b0.surface.pendingClipboardConfirmation?.isResolved, false)
        XCTAssertEqual(windowController?.windowSession.activeGroupID, groupA.id)
        XCTAssertEqual(groupA.activeTabID, tabA0.id)
        XCTAssertNil(window.attachedSheet)
    }

    func test_aSecondRequestFromAStillRingingBackgroundPane_doesNotRingAgain() throws {
        requestPaste(from: a1, state: stateA1)
        drain()
        let second = UnsafeMutableRawPointer(bitPattern: 0xA200)!

        requestPaste(from: a1, state: second)
        drain()

        XCTAssertEqual(recorder.bells, [ObjectIdentifier(a1.view)])
        XCTAssertEqual(recorder.denies, [Int(bitPattern: stateA1)])
        XCTAssertEqual(a1.surface.pendingClipboardConfirmation?.isResolved, false)
        XCTAssertEqual(groupA.activeTabID, tabA0.id)
    }

    func test_activatingTheBackgroundTab_presentsItsWaitingRequest_withoutDenyingIt() throws {
        let token = try showSheetForA1ByActivatingItsTab()

        XCTAssertTrue(presenter?.sheetToken === token)
        XCTAssertFalse(token.isResolved)
        XCTAssertTrue(a1.surface.pendingClipboardConfirmation === token)
        XCTAssertEqual(recorder.denies, [])
        XCTAssertEqual(recorder.completes, [])
        XCTAssertEqual(recorder.bells, [ObjectIdentifier(a1.view)])
    }

    func test_whileASheetShows_anotherPaneOfThatTabIsDenied_andAPaneOfAnotherTabWaits() throws {
        let shown = try showSheetForA1ByActivatingItsTab()
        let activeGroupBefore = windowController?.windowSession.activeGroupID

        requestPaste(from: a1b, state: stateA1b)
        drain()
        requestPaste(from: b0, state: stateB0)
        drain()

        XCTAssertEqual(recorder.denies, [Int(bitPattern: stateA1b)])
        XCTAssertNil(a1b.surface.pendingClipboardConfirmation)
        XCTAssertEqual(b0.surface.pendingClipboardConfirmation?.isResolved, false)
        XCTAssertTrue(presenter?.sheetToken === shown)
        XCTAssertFalse(shown.isResolved)
        XCTAssertEqual(windowController?.windowSession.activeGroupID, activeGroupBefore)
        XCTAssertEqual(groupA.activeTabID, tabA1.id)
    }

    func test_removingAPaneWithAWaitingRequest_deniesItExactlyOnce() throws {
        requestPaste(from: a1, state: stateA1)
        drain()
        let token = try XCTUnwrap(a1.surface.pendingClipboardConfirmation)
        let controller = try XCTUnwrap(windowController)

        controller.processCloseSurface(surfaceView: a1.view, processAlive: false)
        drain()

        XCTAssertEqual(recorder.denies, [Int(bitPattern: stateA1)])
        XCTAssertTrue(token.isResolved)
        XCTAssertNil(a1.surface.pendingClipboardConfirmation)
        XCTAssertNil(presenter?.sheetToken)
        XCTAssertEqual(groupA.activeTabID, tabA0.id)
    }

    func test_removingAPaneWhoseSheetShows_dismissesTheSheet_andDeniesExactlyOnce() throws {
        let shown = try showSheetForA1ByActivatingItsTab()
        let controller = try XCTUnwrap(windowController)

        controller.processCloseSurface(surfaceView: a1.view, processAlive: false)
        drain()

        XCTAssertNil(presenter?.sheetToken)
        XCTAssertEqual(recorder.denies, [Int(bitPattern: stateA1)])
        XCTAssertTrue(shown.isResolved)
        XCTAssertNil(a1.surface.pendingClipboardConfirmation)
        XCTAssertEqual(recorder.completes, [])
    }

    func test_closingTheWindow_deniesThePendingRequestOfEveryPaneInEveryTabAndGroup_exactlyOnceEach() throws {
        requestPaste(from: a0, state: stateA0)
        requestPaste(from: a1, state: stateA1)
        requestPaste(from: a1b, state: stateA1b)
        requestPaste(from: b0, state: stateB0)
        drain()
        XCTAssertEqual(recorder.denies, [])

        closeWindowNow()

        XCTAssertEqual(
            recorder.denies.sorted(),
            [stateA0, stateA1, stateA1b, stateB0].map { Int(bitPattern: $0) }.sorted())
        XCTAssertNil(a0.surface.pendingClipboardConfirmation)
        XCTAssertNil(a1.surface.pendingClipboardConfirmation)
        XCTAssertNil(a1b.surface.pendingClipboardConfirmation)
        XCTAssertNil(b0.surface.pendingClipboardConfirmation)
        XCTAssertEqual(recorder.completes, [])
    }
}
