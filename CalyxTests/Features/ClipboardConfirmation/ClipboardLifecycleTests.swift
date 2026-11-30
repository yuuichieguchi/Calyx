import XCTest
import AppKit
import GhosttyKit
@testable import Calyx

@MainActor
final class ClipboardLifecycleTests: XCTestCase {

    enum Event: Equatable {
        case complete(state: Int, ClipboardCompletion)
        case deny(state: Int)
        case free(surface: Int)
        case present(UUID)
        case replace(UUID)
        case dismiss
        case bell(UUID)
        case writeText(String, ClipboardLocation)
        case writeAll([ClipboardContent], ClipboardLocation)
    }

    final class FakeHost: ClipboardConfirmationHost {
        var record: (Event) -> Void = { _ in }
        var tabs: [UUID: UUID] = [:]
        var focusedIDs: Set<UUID> = []
        var ringingIDs: Set<UUID> = []
        var focusedSurface: GhosttySurfaceController?

        func tabID(of surface: GhosttySurfaceController) -> UUID? { tabs[surface.id] }
        func isFocused(_ surface: GhosttySurfaceController) -> Bool { focusedIDs.contains(surface.id) }
        func isBellRinging(_ surface: GhosttySurfaceController) -> Bool { ringingIDs.contains(surface.id) }
        func ringBell(_ surface: GhosttySurfaceController) { record(.bell(surface.id)) }
        func presentSheet(_ token: ClipboardConfirmationToken) { record(.present(token.id)) }
        func replaceSheet(with token: ClipboardConfirmationToken) { record(.replace(token.id)) }
        var onDismiss: () -> Void = {}
        func dismissSheet() {
            record(.dismiss)
            onDismiss()
        }
    }

    final class FakeWriter: ClipboardPasteboardWriter {
        var record: (Event) -> Void = { _ in }
        func write(_ contents: [ClipboardContent], to location: ClipboardLocation) { record(.writeAll(contents, location)) }
        func writeText(_ text: String, to location: ClipboardLocation) { record(.writeText(text, location)) }
    }

    private var events: [Event] = []
    private var scheduled: [@MainActor () -> Void] = []
    private var onComplete: ((ClipboardCompletion, UnsafeMutableRawPointer?) -> Void)?
    private var onDeny: ((UnsafeMutableRawPointer?) -> Void)?
    private var views: [SurfaceView] = []
    private var controllers: [GhosttySurfaceController] = []
    private var presenterBySurface: [UUID: ClipboardConfirmationPresenter] = [:]

    private var originalFree: ((ghostty_surface_t) -> Void)!
    private var originalComplete: ((ghostty_surface_t, ClipboardCompletion, UnsafeMutableRawPointer?) -> Void)!
    private var originalDeny: ((ghostty_surface_t, UnsafeMutableRawPointer?) -> Void)!
    private var originalScheduler: ((@escaping @MainActor () -> Void) -> Void)!
    private var originalLookup: ((GhosttySurfaceController) -> ClipboardConfirmationPresenter?)!

    private let tab1 = UUID()
    private let tab2 = UUID()
    private var host: FakeHost!
    private var presenter: ClipboardConfirmationPresenter!
    private let writer = FakeWriter()

    private let stateA = UnsafeMutableRawPointer(bitPattern: 0xA000)!
    private let stateB = UnsafeMutableRawPointer(bitPattern: 0xB000)!
    private let stateC = UnsafeMutableRawPointer(bitPattern: 0xC000)!
    private let fixture = ClipboardCStructFixture()

    override func setUp() {
        super.setUp()
        events = []
        scheduled = []
        onComplete = nil
        onDeny = nil
        presenterBySurface = [:]

        originalFree = GhosttySurfaceController.surfaceFreeFunction
        originalComplete = GhosttyClipboard.completeFunction
        originalDeny = GhosttyClipboard.denyFunction
        originalScheduler = GhosttyClipboard.deliveryScheduler
        originalLookup = GhosttyClipboard.presenterLookup

        GhosttySurfaceController.surfaceFreeFunction = { [unowned self] surface in
            self.events.append(.free(surface: Int(bitPattern: surface)))
        }
        GhosttyClipboard.completeFunction = { [unowned self] _, completion, state in
            self.events.append(.complete(state: Int(bitPattern: state), completion))
            self.onComplete?(completion, state)
        }
        GhosttyClipboard.denyFunction = { [unowned self] _, state in
            self.events.append(.deny(state: Int(bitPattern: state)))
            self.onDeny?(state)
        }
        GhosttyClipboard.deliveryScheduler = { [unowned self] work in
            self.scheduled.append(work)
        }
        GhosttyClipboard.presenterLookup = { [unowned self] surface in
            self.presenterBySurface[surface.id]
        }

        host = FakeHost()
        host.record = { [unowned self] event in self.events.append(event) }
        writer.record = { [unowned self] event in self.events.append(event) }
        presenter = ClipboardConfirmationPresenter(host: host)
    }

    override func tearDown() {
        controllers.forEach { $0.freeSurface() }
        controllers = []
        views = []
        presenterBySurface = [:]
        presenter = nil
        host = nil
        GhosttySurfaceController.surfaceFreeFunction = originalFree
        GhosttyClipboard.completeFunction = originalComplete
        GhosttyClipboard.denyFunction = originalDeny
        GhosttyClipboard.deliveryScheduler = originalScheduler
        GhosttyClipboard.presenterLookup = originalLookup
        super.tearDown()
    }

    private func makeSurface(
        address: Int,
        tab: UUID? = nil,
        attached: Bool = true,
        focused: Bool = false
    ) -> GhosttySurfaceController {
        let view = SurfaceView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let controller = GhosttySurfaceController(
            surfaceForTesting: UnsafeMutableRawPointer(bitPattern: address)!, view: view)
        view.surfaceController = controller
        views.append(view)
        controllers.append(controller)
        if attached {
            presenterBySurface[controller.id] = presenter
            host.tabs[controller.id] = tab ?? tab1
        }
        if focused {
            host.focusedIDs.insert(controller.id)
            host.focusedSurface = controller
        }
        return controller
    }

    private func drain() {
        while !scheduled.isEmpty {
            let batch = scheduled
            scheduled = []
            batch.forEach { $0() }
        }
    }

    private func pasteConfirm(_ text: String = "rm -rf ~\n") -> UnsafePointer<ghostty_clipboard_confirm_s> {
        fixture.confirm([.init(mime: "text/plain", bytes: Array(text.utf8))])
    }

    private func textCompletion(_ text: String, confirmed: Bool, remember: Bool = false) -> ClipboardCompletion {
        ClipboardCompletion(
            contents: [ClipboardContent(mime: "text/plain", data: Data(text.utf8))],
            available: [],
            confirmed: confirmed,
            remember: remember)
    }

    private func key(_ pointer: UnsafeMutableRawPointer) -> Int { Int(bitPattern: pointer) }

    func test_read_completesSynchronously_andReturnsStarted() {
        let surface = makeSurface(address: 0x1000, focused: true)
        let source = RecordingPasteboardSource(dataByMime: ["text/plain": Data("hi".utf8)])

        let result = GhosttyClipboard.handleRead(
            surfaceController: surface, location: .standard, requestedMimes: ["text/plain"], list: false,
            state: stateA, source: source)

        XCTAssertEqual(result, GHOSTTY_CLIPBOARD_READ_STARTED)
        XCTAssertEqual(events, [.complete(state: key(stateA), textCompletion("hi", confirmed: false))])
    }

    func test_read_listingOnly_completesWithTheListing_andReturnsStarted() {
        let surface = makeSurface(address: 0x1000, focused: true)
        let source = RecordingPasteboardSource(available: ["text/plain"])

        let result = GhosttyClipboard.handleRead(
            surfaceController: surface, location: .standard, requestedMimes: ["image/png"], list: true,
            state: stateA, source: source)

        XCTAssertEqual(result, GHOSTTY_CLIPBOARD_READ_STARTED)
        XCTAssertEqual(events, [.complete(state: key(stateA), ClipboardCompletion(
            contents: [], available: ["text/plain"], confirmed: false, remember: false))])
    }

    func test_read_unavailable_makesNoCall() {
        let surface = makeSurface(address: 0x1000, focused: true)

        let result = GhosttyClipboard.handleRead(
            surfaceController: surface, location: .standard, requestedMimes: ["image/png"], list: false,
            state: stateA, source: RecordingPasteboardSource())

        XCTAssertEqual(result, GHOSTTY_CLIPBOARD_READ_UNAVAILABLE)
        XCTAssertEqual(events, [])
    }

    func test_read_unsupported_forPrimary_missingOrFreedSurface_makesNoCall() {
        let surface = makeSurface(address: 0x1000, focused: true)
        let source = RecordingPasteboardSource(dataByMime: ["text/plain": Data("hi".utf8)])

        XCTAssertEqual(GhosttyClipboard.handleRead(
            surfaceController: surface, location: .primary, requestedMimes: ["text/plain"], list: true,
            state: stateA, source: source), GHOSTTY_CLIPBOARD_READ_UNSUPPORTED)
        XCTAssertEqual(GhosttyClipboard.handleRead(
            surfaceController: nil, location: .standard, requestedMimes: ["text/plain"], list: true,
            state: stateA, source: source), GHOSTTY_CLIPBOARD_READ_UNSUPPORTED)

        surface.freeSurface()
        events = []
        XCTAssertEqual(GhosttyClipboard.handleRead(
            surfaceController: surface, location: .standard, requestedMimes: ["text/plain"], list: true,
            state: stateA, source: source), GHOSTTY_CLIPBOARD_READ_UNSUPPORTED)
        XCTAssertEqual(events, [])
    }

    func test_nestedConfirmDuringRead_staysPending_thenAllowCompletesConfirmed() {
        let surface = makeSurface(address: 0x1000, focused: true)
        let confirm = pasteConfirm("evil\n")
        onComplete = { [unowned self] completion, state in
            guard !completion.confirmed else { return }
            self.onComplete = nil
            GhosttyClipboard.handleConfirm(
                surfaceController: surface, confirm: confirm, state: state, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        }

        let result = GhosttyClipboard.handleRead(
            surfaceController: surface, location: .standard, requestedMimes: ["text/plain"], list: false,
            state: stateA, source: RecordingPasteboardSource(dataByMime: ["text/plain": Data("evil\n".utf8)]))

        XCTAssertEqual(result, GHOSTTY_CLIPBOARD_READ_STARTED)
        let token = try? XCTUnwrap(surface.pendingClipboardConfirmation)
        XCTAssertEqual(token?.kind, .paste)
        XCTAssertEqual(token?.displayText, "evil\n")
        XCTAssertEqual(events, [.complete(state: key(stateA), textCompletion("evil\n", confirmed: false))])

        drain()
        presenter.resolveSheet(.allow(rememberToggle: false))

        XCTAssertEqual(events, [
            .complete(state: key(stateA), textCompletion("evil\n", confirmed: false)),
            .present(token!.id),
            .complete(state: key(stateA), textCompletion("evil\n", confirmed: true)),
            .dismiss,
        ])
        XCTAssertNil(surface.pendingClipboardConfirmation)
    }

    func test_installingANewToken_deniesTheOlderOneExactlyOnce_andOnlyTheNewerIsPresented() {
        let surface = makeSurface(address: 0x1000, focused: true)

        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm("one"), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        let first = surface.pendingClipboardConfirmation
        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm("two"), state: stateB, request: GHOSTTY_CLIPBOARD_REQUEST_OSC_52_READ)
        let second = surface.pendingClipboardConfirmation

        XCTAssertEqual(events, [.deny(state: key(stateA))])
        XCTAssertEqual(first?.isResolved, true)
        XCTAssertEqual(second?.isResolved, false)
        XCTAssertFalse(first === second)

        surface.pendingClipboardConfirmation = second
        first?.resolve(.allow(rememberToggle: true))
        drain()

        XCTAssertEqual(events, [.deny(state: key(stateA)), .present(second!.id)])
    }

    func test_cancelEscapeAndClose_denyAndNeverComplete() {
        let endings: [ClipboardConfirmationAction] = [.cancel, .escape, .sheetClosed]
        for ending in endings {
            events = []
            let surface = makeSurface(address: 0x2000 + controllers.count * 0x100, focused: true)
            let confirm = fixture.confirm([.init(mime: "text/plain", bytes: Array("w".utf8))])
            GhosttyClipboard.handleConfirm(
                surfaceController: surface, confirm: confirm, state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_KITTY_WRITE)
            let token = surface.pendingClipboardConfirmation!
            drain()

            presenter.resolveSheet(ending)

            XCTAssertEqual(events, [.present(token.id), .deny(state: key(stateA)), .dismiss], "\(ending)")
            XCTAssertNil(surface.pendingClipboardConfirmation, "\(ending)")
            host.focusedIDs.remove(surface.id)
            host.focusedSurface = nil
        }
    }

    func test_allow_withRememberToggle_passesRememberOnlyWhenTheRequestCanRemember() {
        let surface = makeSurface(address: 0x1000, focused: true)
        let confirm = fixture.confirm(
            [.init(mime: "text/plain", bytes: Array("k".utf8))], available: ["text/plain"], canRemember: true)
        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: confirm, state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_KITTY_READ)
        drain()

        presenter.resolveSheet(.allow(rememberToggle: true))

        XCTAssertEqual(events.suffix(2), [.complete(state: key(stateA), ClipboardCompletion(
            contents: [ClipboardContent(mime: "text/plain", data: Data("k".utf8))],
            available: ["text/plain"], confirmed: true, remember: true)), .dismiss])
    }

    func test_token_marksItselfResolvedBeforeDenying_andIgnoresReentrantResolution() {
        let surface = makeSurface(address: 0x1000)
        let token = ClipboardConfirmationToken(
            surfaceController: surface, state: stateA,
            payload: ClipboardConfirmPayload(kind: .paste, contents: [], available: [], canRemember: false, displayText: ""))
        var resolvedInsideFFI: Bool?
        onDeny = { _ in
            resolvedInsideFFI = token.isResolved
            token.resolve(.allow(rememberToggle: false))
            token.resolve(.cancel)
        }

        token.resolve(.cancel)
        token.resolve(.allow(rememberToggle: true))
        token.resolve(.teardown)

        XCTAssertEqual(resolvedInsideFFI, true)
        XCTAssertEqual(events, [.deny(state: key(stateA))])
    }

    func test_token_marksItselfResolvedBeforeCompleting_andIgnoresReentrantResolution() {
        let surface = makeSurface(address: 0x1000)
        let contents = [ClipboardContent(mime: "text/plain", data: Data("x".utf8))]
        let token = ClipboardConfirmationToken(
            surfaceController: surface, state: stateA,
            payload: ClipboardConfirmPayload(kind: .osc52Read, contents: contents, available: ["text/plain"], canRemember: false, displayText: "x"))
        var resolvedInsideFFI: Bool?
        onComplete = { _, _ in
            resolvedInsideFFI = token.isResolved
            token.resolve(.cancel)
        }

        token.resolve(.allow(rememberToggle: true))
        token.resolve(.cancel)

        XCTAssertEqual(resolvedInsideFFI, true)
        XCTAssertEqual(events, [.complete(state: key(stateA), ClipboardCompletion(
            contents: contents, available: ["text/plain"], confirmed: true, remember: false))])
    }

    func test_token_whoseSurfaceWasFreed_makesNoCall() {
        let surface = makeSurface(address: 0x1000)
        let token = ClipboardConfirmationToken(
            surfaceController: surface, state: stateA,
            payload: ClipboardConfirmPayload(kind: .paste, contents: [], available: [], canRemember: false, displayText: ""))
        GhosttySurfaceController.surfaceFreeFunction = { _ in }
        surface.freeSurface()

        token.resolve(.cancel)

        XCTAssertEqual(events, [])
        XCTAssertTrue(token.isResolved)
    }

    func test_resolving_clearsTheSlotOnlyIfItStillHoldsThatToken() {
        let surface = makeSurface(address: 0x1000, focused: true)
        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm("first"), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        drain()
        let newerConfirm = pasteConfirm("second")
        onComplete = { [unowned self] completion, state in
            guard state == self.stateA, completion.confirmed else { return }
            GhosttyClipboard.handleConfirm(
                surfaceController: surface, confirm: newerConfirm, state: self.stateB, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        }

        presenter.resolveSheet(.allow(rememberToggle: false))

        let newer = surface.pendingClipboardConfirmation
        XCTAssertNotNil(newer)
        XCTAssertEqual(newer?.displayText, "second")
        XCTAssertEqual(newer?.isResolved, false)
        XCTAssertFalse(events.contains(.deny(state: key(stateB))))
        XCTAssertEqual(events.filter { if case .complete = $0 { return true } else { return false } }.count, 1)
    }

    func test_resolving_clearsTheSlot_whenNothingReplacedIt() {
        let surface = makeSurface(address: 0x1000, focused: true)
        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        drain()

        presenter.resolveSheet(.cancel)
        drain()

        XCTAssertNil(surface.pendingClipboardConfirmation)
        XCTAssertNil(presenter.sheetToken)
        XCTAssertEqual(events.filter { $0 == .dismiss }.count, 1)
    }

    func test_freeSurface_dismissesItsSheet_andDeniesBeforeFreeing() {
        let surface = makeSurface(address: 0x1000, focused: true)
        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        let token = surface.pendingClipboardConfirmation!
        drain()

        surface.freeSurface()
        drain()

        XCTAssertEqual(events, [.present(token.id), .deny(state: key(stateA)), .dismiss, .free(surface: 0x1000)])
        XCTAssertNil(presenter.sheetToken)
        XCTAssertTrue(token.isResolved)
    }

    func test_freeSurface_withAWaitingToken_deniesBeforeFreeing_withoutDismissingAnything() {
        let surface = makeSurface(address: 0x1000, tab: tab2)
        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        drain()
        events = []

        surface.freeSurface()
        drain()

        XCTAssertEqual(events, [.deny(state: key(stateA)), .free(surface: 0x1000)])
    }

    func test_freeSurface_ofAnotherPane_leavesTheVisibleSheet() {
        let shown = makeSurface(address: 0x1000, focused: true)
        let other = makeSurface(address: 0x1100, tab: tab2)
        GhosttyClipboard.handleConfirm(
            surfaceController: shown, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        drain()
        events = []

        other.freeSurface()
        drain()

        XCTAssertEqual(events, [.free(surface: 0x1100)])
        XCTAssertNotNil(presenter.sheetToken)
    }

    func test_windowClose_deniesEveryPendingToken_andDismissesTheSheet() {
        let shown = makeSurface(address: 0x1000, focused: true)
        let waiting = makeSurface(address: 0x1100, tab: tab2)
        GhosttyClipboard.handleConfirm(
            surfaceController: shown, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        GhosttyClipboard.handleConfirm(
            surfaceController: waiting, confirm: pasteConfirm(), state: stateB, request: GHOSTTY_CLIPBOARD_REQUEST_OSC_52_READ)
        drain()
        events = []

        presenter.windowWillClose(surfaces: [shown, waiting])

        XCTAssertEqual(events.filter { $0 == .deny(state: key(stateA)) }.count, 1)
        XCTAssertEqual(events.filter { $0 == .deny(state: key(stateB)) }.count, 1)
        XCTAssertEqual(events.filter { $0 == .dismiss }.count, 1)
        XCTAssertLessThan(events.firstIndex(of: .deny(state: key(stateA)))!, events.firstIndex(of: .dismiss)!)
        XCTAssertFalse(events.contains { if case .complete = $0 { return true } else { return false } })
        XCTAssertNil(shown.pendingClipboardConfirmation)
        XCTAssertNil(waiting.pendingClipboardConfirmation)
        XCTAssertNil(presenter.sheetToken)
    }

    func test_paneRemoval_dismissesItsSheet_andDenies() {
        let surface = makeSurface(address: 0x1000, focused: true)
        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        drain()
        events = []

        presenter.surfaceWillLeave(surface)

        XCTAssertEqual(events, [.deny(state: key(stateA)), .dismiss])
        XCTAssertNil(surface.pendingClipboardConfirmation)
    }

    func test_paneRemoval_ofAWaitingPane_deniesWithoutTouchingAnotherPanesSheet() {
        let shown = makeSurface(address: 0x1000, focused: true)
        let waiting = makeSurface(address: 0x1100, tab: tab2)
        GhosttyClipboard.handleConfirm(
            surfaceController: shown, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        GhosttyClipboard.handleConfirm(
            surfaceController: waiting, confirm: pasteConfirm(), state: stateB, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        drain()
        events = []

        presenter.surfaceWillLeave(waiting)
        drain()

        XCTAssertEqual(events, [.deny(state: key(stateB))])
        XCTAssertNotNil(presenter.sheetToken)
    }

    func test_surfaceWithoutPresenter_isDeniedAtOnce() {
        let surface = makeSurface(address: 0x1000, attached: false)

        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)

        XCTAssertEqual(events, [.deny(state: key(stateA))])
        XCTAssertNil(surface.pendingClipboardConfirmation)
        drain()
        XCTAssertEqual(events, [.deny(state: key(stateA))])
    }

    func test_confirmWithoutALiveSurface_makesNoCall() {
        GhosttyClipboard.handleConfirm(
            surfaceController: nil, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)

        let surface = makeSurface(address: 0x1000, focused: true)
        surface.freeSurface()
        events = []
        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        drain()

        XCTAssertEqual(events, [])
    }

    func test_listRequest_isDeniedInsideTheCallback_withoutASlot() {
        let surface = makeSurface(address: 0x1000, focused: true)

        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_LIST)

        XCTAssertEqual(events, [.deny(state: key(stateA))])
        XCTAssertNil(surface.pendingClipboardConfirmation)
        XCTAssertTrue(scheduled.isEmpty)
    }

    func test_confirm_isPresentedOnALaterTurn_notInsideTheCallback() {
        let surface = makeSurface(address: 0x1000, focused: true)

        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)

        XCTAssertEqual(events, [])
        XCTAssertFalse(scheduled.isEmpty)
        drain()
        XCTAssertEqual(events, [.present(surface.pendingClipboardConfirmation!.id)])
    }

    func test_backgroundTabConfirm_ringsAndWaits_thenPresentsWhenFocused() {
        let surface = makeSurface(address: 0x1000, tab: tab2)

        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_OSC_52_READ)
        drain()

        let token = surface.pendingClipboardConfirmation
        XCTAssertNotNil(token)
        XCTAssertEqual(events, [.bell(surface.id)])

        host.focusedIDs.insert(surface.id)
        host.focusedSurface = surface
        presenter.surfaceDidGainFocus(surface)

        XCTAssertEqual(events, [.bell(surface.id), .present(token!.id)])
        XCTAssertTrue(presenter.sheetToken === token)
    }

    func test_waitingConfirm_doesNotRingAgain_whenTheBellIsAlreadyRinging() {
        let surface = makeSurface(address: 0x1000, tab: tab2)
        host.ringingIDs.insert(surface.id)

        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        drain()

        XCTAssertEqual(events, [])
        XCTAssertNotNil(surface.pendingClipboardConfirmation)
    }

    func test_focusGain_ofAPaneThatIsNotThePresentersFocusedSurface_neitherPresentsNorDenies() {
        let surface = makeSurface(address: 0x1000, tab: tab2)
        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        drain()
        events = []
        host.focusedIDs.insert(surface.id)
        host.focusedSurface = nil

        presenter.surfaceDidGainFocus(surface)
        drain()

        XCTAssertEqual(events, [])
        XCTAssertEqual(surface.pendingClipboardConfirmation?.isResolved, false)
        XCTAssertNil(presenter.sheetToken)
    }

    func test_confirmCarryingAnImage_putsItsPreviewOnTheToken() throws {
        let surface = makeSurface(address: 0x1000, focused: true)
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let confirm = fixture.confirm([.init(mime: "image/png", bytes: [UInt8](png))])

        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: confirm, state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_KITTY_READ)

        let token = try XCTUnwrap(surface.pendingClipboardConfirmation)
        XCTAssertEqual(token.previewImage?.size, NSSize(width: 4, height: 2))
        XCTAssertEqual(token.displayText, "image/png (\(png.count) bytes)")
    }

    func test_focusGain_withoutAPendingToken_doesNothing() {
        let surface = makeSurface(address: 0x1000, focused: true)

        presenter.surfaceDidGainFocus(surface)
        drain()

        XCTAssertEqual(events, [])
        XCTAssertNil(presenter.sheetToken)
    }

    func test_anotherPaneOfTheSameTab_whileASheetShows_isDenied() {
        let shown = makeSurface(address: 0x1000, focused: true)
        let sibling = makeSurface(address: 0x1100, tab: tab1)
        GhosttyClipboard.handleConfirm(
            surfaceController: shown, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        drain()
        let shownToken = presenter.sheetToken

        GhosttyClipboard.handleConfirm(
            surfaceController: sibling, confirm: pasteConfirm(), state: stateB, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        drain()

        XCTAssertEqual(events, [.present(shownToken!.id), .deny(state: key(stateB))])
        XCTAssertNil(sibling.pendingClipboardConfirmation)
        XCTAssertTrue(presenter.sheetToken === shownToken)
    }

    func test_aPaneOfAnotherTab_whileASheetShows_waits_neverDeniedNorSwitched() {
        let shown = makeSurface(address: 0x1000, focused: true)
        let background = makeSurface(address: 0x1100, tab: tab2)
        GhosttyClipboard.handleConfirm(
            surfaceController: shown, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        drain()

        GhosttyClipboard.handleConfirm(
            surfaceController: background, confirm: pasteConfirm(), state: stateB, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        drain()

        XCTAssertFalse(events.contains(.deny(state: key(stateB))))
        XCTAssertNotNil(background.pendingClipboardConfirmation)
        XCTAssertEqual(background.pendingClipboardConfirmation?.isResolved, false)
        XCTAssertEqual(events.filter { if case .present = $0 { return true } else { return false } }.count, 1)
    }

    func test_focusedPaneThatIsNotThePresentersFocusedSurface_isDenied() {
        let surface = makeSurface(address: 0x1000)
        host.focusedIDs.insert(surface.id)
        host.focusedSurface = nil

        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        drain()

        XCTAssertEqual(events, [.deny(state: key(stateA))])
        XCTAssertNil(surface.pendingClipboardConfirmation)
    }

    func test_newRequestFromTheShownSurface_replacesTheSheetInPlace() {
        let surface = makeSurface(address: 0x1000, focused: true)
        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm("one"), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        drain()
        let first = presenter.sheetToken!

        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm("two"), state: stateB, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        let second = surface.pendingClipboardConfirmation!
        drain()

        XCTAssertEqual(events, [.present(first.id), .deny(state: key(stateA)), .replace(second.id)])
        XCTAssertTrue(presenter.sheetToken === second)

        presenter.resolveSheet(.allow(rememberToggle: false))

        XCTAssertEqual(events.suffix(2), [.complete(state: key(stateB), textCompletion("two", confirmed: true)), .dismiss])
    }

    func test_clearingTheSlotExternally_deniesAtOnce_andDismissesOnTheNextTurn() {
        let surface = makeSurface(address: 0x1000, focused: true)
        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        drain()
        events = []

        surface.pendingClipboardConfirmation = nil

        XCTAssertEqual(events, [.deny(state: key(stateA))])
        drain()
        XCTAssertEqual(events, [.deny(state: key(stateA)), .dismiss])
        XCTAssertNil(presenter.sheetToken)
    }

    private func presentedPaste(on surface: GhosttySurfaceController) -> ClipboardConfirmationToken {
        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        let token = surface.pendingClipboardConfirmation!
        drain()
        host.onDismiss = { [unowned self] in self.presenter.surfaceDidGainFocus(surface) }
        return token
    }

    private func presents(of token: ClipboardConfirmationToken) -> Int {
        events.filter { $0 == .present(token.id) || $0 == .replace(token.id) }.count
    }

    func test_cancel_whenDismissRefocusesThePane_neverPresentsTheAnsweredRequestAgain() {
        let surface = makeSurface(address: 0x1000, focused: true)
        let token = presentedPaste(on: surface)

        presenter.resolveSheet(.cancel)
        drain()

        XCTAssertEqual(presents(of: token), 1)
        XCTAssertEqual(events.filter { $0 == .deny(state: key(stateA)) }.count, 1)
        XCTAssertNil(surface.pendingClipboardConfirmation)
        XCTAssertNil(presenter.sheetToken)
    }

    func test_allow_whenDismissRefocusesThePane_neverPresentsTheAnsweredRequestAgain() {
        let surface = makeSurface(address: 0x1000, focused: true)
        let token = presentedPaste(on: surface)

        presenter.resolveSheet(.allow(rememberToggle: false))
        drain()

        XCTAssertEqual(presents(of: token), 1)
        XCTAssertEqual(events.filter { if case .complete = $0 { return true } else { return false } }.count, 1)
        XCTAssertFalse(events.contains(.deny(state: key(stateA))))
        XCTAssertNil(surface.pendingClipboardConfirmation)
        XCTAssertNil(presenter.sheetToken)
    }

    func test_paneRemoval_whenDismissRefocusesThePane_neverPresentsTheAnsweredRequestAgain() {
        let surface = makeSurface(address: 0x1000, focused: true)
        let token = presentedPaste(on: surface)

        presenter.surfaceWillLeave(surface)
        drain()

        XCTAssertEqual(presents(of: token), 1)
        XCTAssertEqual(events.filter { $0 == .deny(state: key(stateA)) }.count, 1)
        XCTAssertNil(surface.pendingClipboardConfirmation)
        XCTAssertNil(presenter.sheetToken)
    }

    func test_windowClose_whenDismissRefocusesThePane_neverPresentsTheAnsweredRequestAgain() {
        let surface = makeSurface(address: 0x1000, focused: true)
        let token = presentedPaste(on: surface)

        presenter.windowWillClose(surfaces: [surface])
        drain()

        XCTAssertEqual(presents(of: token), 1)
        XCTAssertEqual(events.filter { $0 == .deny(state: key(stateA)) }.count, 1)
        XCTAssertNil(surface.pendingClipboardConfirmation)
        XCTAssertNil(presenter.sheetToken)
    }

    func test_surfaceDidGainFocus_neverPresentsAResolvedRequestStillInTheSlot() {
        let surface = makeSurface(address: 0x1000, focused: true)
        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
        let token = surface.pendingClipboardConfirmation!
        token.resolve(.cancel)
        events = []

        presenter.surfaceDidGainFocus(surface)
        presenter.deliver(token, for: surface)

        XCTAssertEqual(presents(of: token), 0)
        XCTAssertNil(presenter.sheetToken)
    }

    func test_resolveSheet_withoutASheet_doesNothing() {
        presenter.resolveSheet(.allow(rememberToggle: true))
        presenter.resolveSheet(.cancel)

        XCTAssertEqual(events, [])
    }

    func test_osc52WriteAsk_allowWritesTheText_withoutAnyCoreCall() {
        let surface = makeSurface(address: 0x1000, focused: true)
        let contents = [
            ClipboardContent(mime: "text/html", data: Data("<b>s</b>".utf8)),
            ClipboardContent(mime: "text/plain", data: Data("secret".utf8)),
        ]

        GhosttyClipboard.handleWrite(surfaceController: surface, location: .standard, contents: contents, confirm: true, writer: writer)
        let token = surface.pendingClipboardConfirmation!
        XCTAssertEqual(token.kind, .osc52Write)
        XCTAssertEqual(token.displayText, "secret")
        drain()
        presenter.resolveSheet(.allow(rememberToggle: false))

        XCTAssertEqual(events, [.present(token.id), .writeText("secret", .standard), .dismiss])
    }

    func test_osc52WriteAsk_cancelWritesNothing_andMakesNoCoreCall() {
        let surface = makeSurface(address: 0x1000, focused: true)

        GhosttyClipboard.handleWrite(
            surfaceController: surface, location: .standard,
            contents: [ClipboardContent(mime: "text/plain", data: Data("secret".utf8))], confirm: true, writer: writer)
        let token = surface.pendingClipboardConfirmation!
        drain()
        presenter.resolveSheet(.cancel)
        surface.freeSurface()

        XCTAssertEqual(events, [.present(token.id), .dismiss, .free(surface: 0x1000)])
    }

    func test_osc52WriteAsk_replacedByANewRequest_makesNoCoreCall() {
        let surface = makeSurface(address: 0x1000, focused: true)
        GhosttyClipboard.handleWrite(
            surfaceController: surface, location: .standard,
            contents: [ClipboardContent(mime: "text/plain", data: Data("a".utf8))], confirm: true, writer: writer)

        GhosttyClipboard.handleConfirm(
            surfaceController: surface, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)

        XCTAssertEqual(events, [])
    }

    func test_writeWithoutConfirm_writesEveryRepresentation_withoutASlot() {
        let surface = makeSurface(address: 0x1000, focused: true)
        let contents = [
            ClipboardContent(mime: "text/plain", data: Data("x".utf8)),
            ClipboardContent(mime: "image/png", data: Data([1])),
        ]

        GhosttyClipboard.handleWrite(surfaceController: surface, location: .selection, contents: contents, confirm: false, writer: writer)

        XCTAssertEqual(events, [.writeAll(contents, .selection)])
        XCTAssertNil(surface.pendingClipboardConfirmation)
    }

    func test_writeToPrimary_isDropped() {
        let surface = makeSurface(address: 0x1000, focused: true)

        GhosttyClipboard.handleWrite(
            surfaceController: surface, location: .primary,
            contents: [ClipboardContent(mime: "text/plain", data: Data("x".utf8))], confirm: false, writer: writer)
        GhosttyClipboard.handleWrite(
            surfaceController: surface, location: .primary,
            contents: [ClipboardContent(mime: "text/plain", data: Data("x".utf8))], confirm: true, writer: writer)
        drain()

        XCTAssertEqual(events, [])
        XCTAssertNil(surface.pendingClipboardConfirmation)
    }

    private struct DenyCall: Equatable {
        let surface: Int
        let state: Int
    }

    private var denyCalls: [DenyCall] = []

    private func recordDenySurfaces() {
        denyCalls = []
        GhosttyClipboard.denyFunction = { [unowned self] surface, state in
            self.denyCalls.append(DenyCall(surface: Int(bitPattern: surface), state: Int(bitPattern: state)))
            self.events.append(.deny(state: Int(bitPattern: state)))
        }
    }

    private func releaseAControllerThatOnlyTheTestOwns(
        address: Int,
        install: (GhosttySurfaceController) -> Void
    ) -> Bool {
        let view = SurfaceView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        views.append(view)
        weak var released: GhosttySurfaceController?
        do {
            let controller = GhosttySurfaceController(
                surfaceForTesting: UnsafeMutableRawPointer(bitPattern: address)!, view: view)
            presenterBySurface[controller.id] = presenter
            host.tabs[controller.id] = tab2
            install(controller)
            drain()
            events = []
            released = controller
        }
        drain()
        return released == nil
    }

    func test_controllerDeinit_withAPendingCoreToken_deniesWithItsOwnSurfaceBeforeFreeing() {
        recordDenySurfaces()

        let deinitRan = releaseAControllerThatOnlyTheTestOwns(address: 0x2000) { controller in
            GhosttyClipboard.handleConfirm(
                surfaceController: controller, confirm: pasteConfirm(), state: stateA, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
            XCTAssertNotNil(controller.pendingClipboardConfirmation)
        }

        XCTAssertTrue(deinitRan)
        XCTAssertEqual(denyCalls, [DenyCall(surface: 0x2000, state: key(stateA))])
        XCTAssertEqual(events, [.deny(state: key(stateA)), .free(surface: 0x2000)])
    }

    func test_controllerDeinit_withAPendingOsc52WriteToken_makesNoCallWritesNothing_andStillFrees() {
        recordDenySurfaces()

        let deinitRan = releaseAControllerThatOnlyTheTestOwns(address: 0x2100) { controller in
            GhosttyClipboard.handleWrite(
                surfaceController: controller, location: .standard,
                contents: [ClipboardContent(mime: "text/plain", data: Data("secret".utf8))], confirm: true, writer: writer)
            XCTAssertEqual(controller.pendingClipboardConfirmation?.kind, .osc52Write)
        }

        XCTAssertTrue(deinitRan)
        XCTAssertEqual(denyCalls, [])
        XCTAssertEqual(events, [.free(surface: 0x2100)])
    }

    func test_viewDeinit_freesThroughALiveController_deniesWithItsSurfaceBeforeFreeing() {
        recordDenySurfaces()
        weak var releasedView: SurfaceView?
        weak var releasedController: GhosttySurfaceController?

        autoreleasepool {
            let view = SurfaceView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
            let controller = GhosttySurfaceController(
                surfaceForTesting: UnsafeMutableRawPointer(bitPattern: 0x2200)!, view: view)
            view.surfaceController = controller
            presenterBySurface[controller.id] = presenter
            host.tabs[controller.id] = tab2
            GhosttyClipboard.handleConfirm(
                surfaceController: controller, confirm: pasteConfirm(), state: stateB, request: GHOSTTY_CLIPBOARD_REQUEST_PASTE)
            drain()
            events = []
            releasedView = view
            releasedController = controller
        }
        drain()

        XCTAssertNil(releasedView)
        XCTAssertNil(releasedController)
        XCTAssertEqual(denyCalls, [DenyCall(surface: 0x2200, state: key(stateB))])
        XCTAssertEqual(events, [.deny(state: key(stateB)), .free(surface: 0x2200)])
    }
}
