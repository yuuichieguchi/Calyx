import AppKit
import GhosttyKit
import UniformTypeIdentifiers

struct ClipboardContent: Equatable {
    let mime: String
    let data: Data

    var string: String? {
        ClipboardMime.decodeText(data)
    }

    static func from(_ content: ghostty_clipboard_content_s) -> ClipboardContent? {
        guard let mime = content.mime, let data = content.data else { return nil }
        return ClipboardContent(mime: String(cString: mime), data: Data(bytes: data, count: content.len))
    }

    static func array(from pointer: UnsafePointer<ghostty_clipboard_content_s>?, count: Int) -> [ClipboardContent] {
        guard let pointer else { return [] }
        return (0..<count).compactMap { from(pointer[$0]) }
    }
}

enum ClipboardLocation: Equatable {
    case standard, selection, primary, unknown

    init(_ raw: ghostty_clipboard_e) {
        switch raw {
        case GHOSTTY_CLIPBOARD_STANDARD: self = .standard
        case GHOSTTY_CLIPBOARD_SELECTION: self = .selection
        case GHOSTTY_CLIPBOARD_PRIMARY: self = .primary
        default: self = .unknown
        }
    }
}

protocol ClipboardPasteboardSource {
    func data(forMime mime: String) -> Data?
    func availableMimes() -> [String]
}

enum ClipboardReadDecision: Equatable {
    case unsupported
    case unavailable
    case complete(contents: [ClipboardContent], available: [String])
}

enum ClipboardWriteDecision: Equatable {
    case drop
    case write([ClipboardContent])
    case confirm(text: String)
}

struct ClipboardConfirmPayload: Equatable {
    let kind: ClipboardRequest
    let contents: [ClipboardContent]
    let available: [String]
    let canRemember: Bool
    let displayText: String
}

enum ClipboardConfirmPlan: Equatable {
    case denyNow
    case request(ClipboardConfirmPayload)
}

enum ClipboardConfirmationAction: Equatable {
    case allow(rememberToggle: Bool)
    case cancel
    case escape
    case sheetClosed
    case superseded
    case teardown
}

enum ClipboardResolution: Equatable {
    case complete(remember: Bool)
    case deny
}

struct ClipboardPresentationInput: Equatable {
    enum Delivered: Equatable { case token(UUID), cleared }
    struct Sheet: Equatable { var tokenID: UUID; var surfaceID: UUID; var tabID: UUID? }
    var delivered: Delivered
    var slotTokenID: UUID?
    var sheet: Sheet?
    var requesterSurfaceID: UUID
    var requesterTabID: UUID?
    var requesterFocused: Bool
    var requesterIsPresenterFocusedSurface: Bool
    var requesterBellRinging: Bool
}

enum ClipboardPresentationAction: Equatable {
    case dismissSheet
    case ignore
    case nothing
    case replaceSheet
    case denyRequester
    case wait(ringBell: Bool)
    case present
}

enum ClipboardPolicy {
    private static let textMime = "text/plain"

    static func decideRead(
        surfaceAlive: Bool,
        location: ClipboardLocation,
        requestedMimes: [String],
        list: Bool,
        source: ClipboardPasteboardSource
    ) -> ClipboardReadDecision {
        guard surfaceAlive else { return .unsupported }
        switch location {
        case .standard, .selection:
            break
        case .primary, .unknown:
            return .unsupported
        }

        var seen = Set<String>()
        var contents: [ClipboardContent] = []
        for mime in requestedMimes where seen.insert(mime).inserted {
            guard let data = source.data(forMime: mime) else { continue }
            contents.append(ClipboardContent(mime: mime, data: data))
        }

        guard !contents.isEmpty || list else { return .unavailable }
        return .complete(contents: contents, available: list ? source.availableMimes() : [])
    }

    static func decideWrite(location: ClipboardLocation, contents: [ClipboardContent], confirm: Bool) -> ClipboardWriteDecision {
        switch location {
        case .standard, .selection:
            break
        case .primary, .unknown:
            return .drop
        }
        guard !contents.isEmpty else { return .drop }
        guard confirm else { return .write(contents) }
        guard let text = contents.first(where: { $0.mime == textMime })?.string else { return .drop }
        return .confirm(text: text)
    }

    static func planConfirm(
        request: ghostty_clipboard_request_e,
        confirm: UnsafePointer<ghostty_clipboard_confirm_s>?
    ) -> ClipboardConfirmPlan {
        guard let kind = ClipboardRequest.from(request), let confirm else { return .denyNow }
        let payload = confirm.pointee

        let contents: [ClipboardContent] = payload.contents.map { pointer in
            (0..<payload.contents_len).compactMap { index in
                let entry = pointer[index]
                guard let mime = entry.mime else { return nil }
                let data: Data = if entry.len > 0, let bytes = entry.data {
                    Data(bytes: bytes, count: entry.len)
                } else {
                    Data()
                }
                return ClipboardContent(mime: String(cString: mime), data: data)
            }
        } ?? []

        let available: [String] = payload.available.map { pointer in
            (0..<payload.available_len).compactMap { index in
                pointer[index].map { String(cString: $0) }
            }
        } ?? []

        return .request(ClipboardConfirmPayload(
            kind: kind,
            contents: contents,
            available: available,
            canRemember: payload.can_remember,
            displayText: displayText(for: contents)))
    }

    static func displayText(for contents: [ClipboardContent]) -> String {
        if let text = contents.first(where: { $0.mime == textMime })?.string {
            return text
        }
        return contents.map { "\($0.mime) (\($0.data.count) bytes)" }.joined(separator: "\n")
    }

    static func previewImage(for contents: [ClipboardContent]) -> NSImage? {
        for content in contents where content.mime.starts(with: "image/") {
            if let image = NSImage(data: content.data) { return image }
        }
        return nil
    }

    static func resolution(for action: ClipboardConfirmationAction, canRemember: Bool) -> ClipboardResolution {
        switch action {
        case .allow(let rememberToggle):
            return .complete(remember: rememberToggle && canRemember)
        case .cancel, .escape, .sheetClosed, .superseded, .teardown:
            return .deny
        }
    }

    static func decidePresentation(_ input: ClipboardPresentationInput) -> ClipboardPresentationAction {
        guard case .token(let tokenID) = input.delivered else {
            guard input.slotTokenID == nil, input.sheet?.surfaceID == input.requesterSurfaceID else { return .nothing }
            return .dismissSheet
        }
        guard input.slotTokenID == tokenID else { return .ignore }

        if let sheet = input.sheet {
            if sheet.tokenID == tokenID { return .nothing }
            if sheet.surfaceID == input.requesterSurfaceID { return .replaceSheet }
            if let sheetTab = sheet.tabID, sheetTab == input.requesterTabID { return .denyRequester }
            return .wait(ringBell: !input.requesterBellRinging)
        }

        guard input.requesterFocused else { return .wait(ringBell: !input.requesterBellRinging) }
        guard input.requesterIsPresenterFocusedSurface else { return .denyRequester }
        return .present
    }
}

struct PasteboardItemFacts: Equatable {
    var fileURL: URL?
    var string: String?
}

struct PasteboardTypeFacts: Equatable {
    var isFileURL: Bool
    var mime: String?
}

struct PasteboardSnapshot: ClipboardPasteboardSource {
    private static let plainTextMime = "text/plain"
    private static let fileListMime = "text/uri-list"

    private let items: () -> [PasteboardItemFacts]
    private let types: [PasteboardTypeFacts]
    private let readData: (String) -> Data?

    init(items: @escaping () -> [PasteboardItemFacts], types: [PasteboardTypeFacts], readData: @escaping (String) -> Data?) {
        self.items = items
        self.types = types
        self.readData = readData
    }

    func opinionatedString() -> String? {
        let pieces: [String] = items().compactMap { item in
            if let file = item.fileURL { return ShellPathQuoting.quote(file.path) }
            return item.string
        }
        return pieces.isEmpty ? nil : pieces.joined(separator: " ")
    }

    func data(forMime mime: String) -> Data? {
        switch mime {
        case Self.plainTextMime:
            return opinionatedString().map { Data($0.utf8) }
        case Self.fileListMime:
            let files = items().compactMap(\.fileURL)
            guard !files.isEmpty else { return nil }
            return Data(files.map { $0.absoluteString + "\r\n" }.joined().utf8)
        default:
            return readData(mime)
        }
    }

    func availableMimes() -> [String] {
        let hasFiles = types.contains(where: \.isFileURL)
        let declared = types.compactMap { $0.mime.map(ClipboardMime.collapsingPlainText) }

        var listed: [String] = []
        if hasFiles || declared.contains(Self.plainTextMime) {
            listed.append(Self.plainTextMime)
        }
        if hasFiles {
            listed.append(Self.fileListMime)
        }
        for mime in declared where !listed.contains(mime) {
            listed.append(mime)
        }
        return listed
    }
}

extension PasteboardSnapshot {
    static var empty: PasteboardSnapshot {
        PasteboardSnapshot(items: { [] }, types: [], readData: { _ in nil })
    }

    @MainActor
    static func live(_ pasteboard: NSPasteboard) -> PasteboardSnapshot {
        let declared = (pasteboard.types ?? []).map { type in
            PasteboardTypeFacts(
                isFileURL: type == .fileURL,
                mime: UTType(type.rawValue)?.preferredMIMEType)
        }
        return PasteboardSnapshot(
            items: {
                (pasteboard.pasteboardItems ?? []).map { item in
                    PasteboardItemFacts(
                        fileURL: item.string(forType: .fileURL).flatMap { URL(string: $0) }.flatMap { $0.isFileURL ? $0 : nil },
                        string: item.string(forType: .string))
                }
            },
            types: declared,
            readData: { mime in pasteboard.data(forType: ClipboardPasteboardType.forMime(mime)) })
    }
}

enum ClipboardMime {
    static func collapsingPlainText(_ mime: String) -> String {
        mime == "text/plain;charset=utf-8" ? "text/plain" : mime
    }

    static func decodeText(_ data: Data) -> String? {
        String(data: data, encoding: .utf8)
    }
}

enum ClipboardPasteboardType {
    static func forMime(_ mime: String) -> NSPasteboard.PasteboardType {
        if mime == "text/plain" { return .string }
        if let type = UTType(mimeType: mime) { return NSPasteboard.PasteboardType(type.identifier) }
        return NSPasteboard.PasteboardType(mime)
    }
}
