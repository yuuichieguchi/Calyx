import AppKit
import GhosttyKit

struct ClipboardCompletion: Equatable {
    var contents: [ClipboardContent]
    var available: [String]
    var confirmed: Bool
    var remember: Bool
}

@MainActor
protocol ClipboardPasteboardWriter: AnyObject {
    func write(_ contents: [ClipboardContent], to location: ClipboardLocation)
    func writeText(_ text: String, to location: ClipboardLocation)
}

@MainActor
final class NSPasteboardClipboardWriter: ClipboardPasteboardWriter {
    static let selectionPasteboardName = NSPasteboard.Name("com.calyx.selection")

    static func pasteboard(for location: ClipboardLocation) -> NSPasteboard? {
        switch location {
        case .standard: return .general
        case .selection: return NSPasteboard(name: selectionPasteboardName)
        case .primary, .unknown: return nil
        }
    }

    func write(_ contents: [ClipboardContent], to location: ClipboardLocation) {
        guard let board = Self.pasteboard(for: location) else { return }
        let typed = contents.map { (type: ClipboardPasteboardType.forMime($0.mime), data: $0.data) }
        board.declareTypes(typed.map(\.type), owner: nil)
        for entry in typed {
            board.setData(entry.data, forType: entry.type)
        }
    }

    func writeText(_ text: String, to location: ClipboardLocation) {
        guard let board = Self.pasteboard(for: location) else { return }
        board.declareTypes([.string], owner: nil)
        board.setString(text, forType: .string)
    }
}

@MainActor
final class ClipboardConfirmationToken {
    private enum Answer {
        case core(state: UnsafeMutableRawPointer?, contents: [ClipboardContent], available: [String])
        case pasteboardWrite(text: String, write: (String) -> Void)
    }

    let id = UUID()
    let kind: ClipboardRequest
    let displayText: String
    let canRemember: Bool
    let previewImage: NSImage?
    private(set) var isResolved = false
    weak private(set) var surfaceController: GhosttySurfaceController?
    private let answer: Answer

    init(surfaceController: GhosttySurfaceController, state: UnsafeMutableRawPointer?, payload: ClipboardConfirmPayload, previewImage: NSImage? = nil) {
        self.surfaceController = surfaceController
        self.kind = payload.kind
        self.displayText = payload.displayText
        self.canRemember = payload.canRemember
        self.previewImage = previewImage
        self.answer = .core(state: state, contents: payload.contents, available: payload.available)
    }

    init(pasteboardWriteText text: String, surfaceController: GhosttySurfaceController, write: @escaping (String) -> Void) {
        self.surfaceController = surfaceController
        self.kind = .osc52Write
        self.displayText = text
        self.canRemember = false
        self.previewImage = nil
        self.answer = .pasteboardWrite(text: text, write: write)
    }

    func resolve(_ action: ClipboardConfirmationAction) {
        resolve(action, using: surfaceController?.surface)
    }

    func resolve(_ action: ClipboardConfirmationAction, using surface: ghostty_surface_t?) {
        guard !isResolved else { return }
        isResolved = true
        guard let surface else { return }

        switch (ClipboardPolicy.resolution(for: action, canRemember: canRemember), answer) {
        case (.complete(let remember), .core(let state, let contents, let available)):
            GhosttyClipboard.completeFunction(
                surface,
                ClipboardCompletion(contents: contents, available: available, confirmed: true, remember: remember),
                state)
        case (.deny, .core(let state, _, _)):
            GhosttyClipboard.denyFunction(surface, state)
        case (.complete, .pasteboardWrite(let text, let write)):
            write(text)
        case (.deny, .pasteboardWrite):
            break
        }
    }
}

@MainActor
protocol ClipboardConfirmationHost: AnyObject {
    func tabID(of surface: GhosttySurfaceController) -> UUID?
    func isFocused(_ surface: GhosttySurfaceController) -> Bool
    var focusedSurface: GhosttySurfaceController? { get }
    func isBellRinging(_ surface: GhosttySurfaceController) -> Bool
    func ringBell(_ surface: GhosttySurfaceController)
    func presentSheet(_ token: ClipboardConfirmationToken)
    func replaceSheet(with token: ClipboardConfirmationToken)
    func dismissSheet()
}

@MainActor
final class ClipboardConfirmationPresenter {
    private struct Shown {
        let token: ClipboardConfirmationToken
        let surfaceID: UUID
        let tabID: UUID?
    }

    weak private(set) var host: ClipboardConfirmationHost?
    private var shown: Shown?

    var sheetToken: ClipboardConfirmationToken? { shown?.token }

    init(host: ClipboardConfirmationHost) {
        self.host = host
    }

    func deliver(_ token: ClipboardConfirmationToken?, for surface: GhosttySurfaceController) {
        guard let host, token?.isResolved != true else { return }
        let requesterTabID = host.tabID(of: surface)
        let input = ClipboardPresentationInput(
            delivered: token.map { .token($0.id) } ?? .cleared,
            slotTokenID: surface.pendingClipboardConfirmation?.id,
            sheet: shown.map { .init(tokenID: $0.token.id, surfaceID: $0.surfaceID, tabID: $0.tabID) },
            requesterSurfaceID: surface.id,
            requesterTabID: requesterTabID,
            requesterFocused: host.isFocused(surface),
            requesterIsPresenterFocusedSurface: host.focusedSurface === surface,
            requesterBellRinging: host.isBellRinging(surface))

        switch (ClipboardPolicy.decidePresentation(input), token) {
        case (.dismissSheet, _):
            shown = nil
            host.dismissSheet()
        case (.replaceSheet, let token?):
            shown = Shown(token: token, surfaceID: surface.id, tabID: requesterTabID)
            host.replaceSheet(with: token)
        case (.present, let token?):
            shown = Shown(token: token, surfaceID: surface.id, tabID: requesterTabID)
            host.presentSheet(token)
        case (.denyRequester, _):
            surface.pendingClipboardConfirmation = nil
        case (.wait(let ringBell), _):
            if ringBell { host.ringBell(surface) }
        case (.ignore, _), (.nothing, _), (.replaceSheet, nil), (.present, nil):
            break
        }
    }

    func surfaceDidGainFocus(_ surface: GhosttySurfaceController) {
        guard let host,
              let token = surface.pendingClipboardConfirmation,
              !token.isResolved,
              host.isFocused(surface),
              host.focusedSurface === surface else { return }
        deliver(token, for: surface)
    }

    func resolveSheet(_ action: ClipboardConfirmationAction) {
        guard let current = shown else { return }
        shown = nil
        current.token.resolve(action)
        if let surface = current.token.surfaceController, surface.pendingClipboardConfirmation === current.token {
            surface.pendingClipboardConfirmation = nil
        }
        host?.dismissSheet()
    }

    func surfaceWillLeave(_ surface: GhosttySurfaceController) {
        let shownHere = isShown(for: [surface.id])
        tearDownSlot(of: surface)
        dismissSheet(if: shownHere)
    }

    func windowWillClose(surfaces: [GhosttySurfaceController]) {
        let shownHere = isShown(for: Set(surfaces.map(\.id)))
        surfaces.forEach(tearDownSlot(of:))
        dismissSheet(if: shownHere)
    }

    private func isShown(for surfaceIDs: Set<UUID>) -> Bool {
        shown.map { surfaceIDs.contains($0.surfaceID) } ?? false
    }

    private func dismissSheet(if shownHere: Bool) {
        guard shownHere else { return }
        shown = nil
        host?.dismissSheet()
    }

    private func tearDownSlot(of surface: GhosttySurfaceController) {
        surface.pendingClipboardConfirmation?.resolve(.teardown, using: surface.surface)
        surface.pendingClipboardConfirmation = nil
    }
}

@MainActor
enum GhosttyClipboard {
    #if DEBUG
    static var completeFunction: (ghostty_surface_t, ClipboardCompletion, UnsafeMutableRawPointer?) -> Void = GhosttyFFI.surfaceCompleteClipboardRequest
    static var denyFunction: (ghostty_surface_t, UnsafeMutableRawPointer?) -> Void = GhosttyFFI.surfaceDenyClipboardRequest
    static var deliveryScheduler: (@escaping @MainActor () -> Void) -> Void = { work in
        DispatchQueue.main.async { work() }
    }
    static var presenterLookup: (GhosttySurfaceController) -> ClipboardConfirmationPresenter? = { surface in
        (NSApp.delegate as? AppDelegate)?.clipboardConfirmationPresenter(for: surface)
    }
    #else
    static let completeFunction: (ghostty_surface_t, ClipboardCompletion, UnsafeMutableRawPointer?) -> Void = GhosttyFFI.surfaceCompleteClipboardRequest
    static let denyFunction: (ghostty_surface_t, UnsafeMutableRawPointer?) -> Void = GhosttyFFI.surfaceDenyClipboardRequest
    static let deliveryScheduler: (@escaping @MainActor () -> Void) -> Void = { work in
        DispatchQueue.main.async { work() }
    }
    static let presenterLookup: (GhosttySurfaceController) -> ClipboardConfirmationPresenter? = { surface in
        (NSApp.delegate as? AppDelegate)?.clipboardConfirmationPresenter(for: surface)
    }
    #endif

    static func handleRead(
        surfaceController: GhosttySurfaceController?,
        location: ClipboardLocation,
        requestedMimes: [String],
        list: Bool,
        state: UnsafeMutableRawPointer?,
        source: ClipboardPasteboardSource
    ) -> ghostty_clipboard_read_result_e {
        guard let surface = surfaceController?.surface else { return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED }
        switch ClipboardPolicy.decideRead(
            surfaceAlive: true, location: location, requestedMimes: requestedMimes, list: list, source: source) {
        case .unsupported:
            return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED
        case .unavailable:
            return GHOSTTY_CLIPBOARD_READ_UNAVAILABLE
        case .complete(let contents, let available):
            completeFunction(
                surface,
                ClipboardCompletion(contents: contents, available: available, confirmed: false, remember: false),
                state)
            return GHOSTTY_CLIPBOARD_READ_STARTED
        }
    }

    static func handleConfirm(
        surfaceController: GhosttySurfaceController?,
        confirm: UnsafePointer<ghostty_clipboard_confirm_s>?,
        state: UnsafeMutableRawPointer?,
        request: ghostty_clipboard_request_e
    ) {
        guard let surfaceController, let surface = surfaceController.surface else { return }
        switch ClipboardPolicy.planConfirm(request: request, confirm: confirm) {
        case .denyNow:
            denyFunction(surface, state)
        case .request(let payload):
            guard presenterLookup(surfaceController) != nil else {
                denyFunction(surface, state)
                return
            }
            surfaceController.pendingClipboardConfirmation = ClipboardConfirmationToken(
                surfaceController: surfaceController,
                state: state,
                payload: payload,
                previewImage: ClipboardPolicy.previewImage(for: payload.contents))
        }
    }

    static func handleWrite(
        surfaceController: GhosttySurfaceController?,
        location: ClipboardLocation,
        contents: [ClipboardContent],
        confirm: Bool,
        writer: ClipboardPasteboardWriter
    ) {
        switch ClipboardPolicy.decideWrite(location: location, contents: contents, confirm: confirm) {
        case .drop:
            return
        case .write(let contents):
            writer.write(contents, to: location)
        case .confirm(let text):
            guard let surfaceController, presenterLookup(surfaceController) != nil else { return }
            surfaceController.pendingClipboardConfirmation = ClipboardConfirmationToken(
                pasteboardWriteText: text,
                surfaceController: surfaceController,
                write: { writer.writeText($0, to: location) })
        }
    }
}
