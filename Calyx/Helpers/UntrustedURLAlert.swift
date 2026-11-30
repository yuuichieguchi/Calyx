import AppKit
import GhosttyKit

@MainActor
protocol UntrustedURLEffects: AnyObject {
    func open(_ url: URL)
    func presentConfirmation(for url: URL, displayString: String)
    func presentBlock(reason: UntrustedURL.DenialReason, displayString: String)
}

@MainActor
enum UntrustedURLOpener {
    static func open(_ value: String, effects: UntrustedURLEffects) -> Bool {
        let target = UntrustedURL(value)
        switch target.decision {
        case .allow(let url):
            effects.open(url)
        case .confirm(let url):
            effects.presentConfirmation(for: url, displayString: target.displayString)
        case .deny(let reason):
            effects.presentBlock(reason: reason, displayString: target.displayString)
        }
        return true
    }
}

@MainActor
final class WorkspaceUntrustedURLEffects: UntrustedURLEffects {
    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func presentConfirmation(for url: URL, displayString: String) {
        UntrustedURLAlert.presentConfirmation(for: url, displayString: displayString)
    }

    func presentBlock(reason: UntrustedURL.DenialReason, displayString: String) {
        UntrustedURLAlert.presentBlock(reason: reason, displayString: displayString)
    }
}

struct UntrustedURLAlertSpec: Equatable {
    var title: String
    var informativeText: String
    var buttons: [String]
    var defaultButtonIndex: Int
}

@MainActor
enum UntrustedURLAlert {
    static func confirmationSpec(handlerName: String?) -> UntrustedURLAlertSpec {
        let opener = handlerName.map { "\u{201c}\($0)\u{201d}" } ?? "your default app for this kind of link"
        return UntrustedURLAlertSpec(
            title: "Open a Link Printed in the Terminal?",
            informativeText: "Calyx will hand this link to \(opener). Go ahead only if you know where it leads and trust it.",
            buttons: ["Cancel", "Open"],
            defaultButtonIndex: 0)
    }

    static func blockSpec(reason: UntrustedURL.DenialReason) -> UntrustedURLAlertSpec {
        UntrustedURLAlertSpec(
            title: "Calyx Did Not Open This Link",
            informativeText: reason.message,
            buttons: ["OK", "Copy Link"],
            defaultButtonIndex: 0)
    }

    static func handleConfirmationResponse(_ response: NSApplication.ModalResponse, url: URL, open: (URL) -> Void) {
        guard response == .alertSecondButtonReturn else { return }
        open(url)
    }

    static func handleBlockResponse(_ response: NSApplication.ModalResponse, displayString: String, pasteboard: NSPasteboard) {
        guard response == .alertSecondButtonReturn else { return }
        pasteboard.clearContents()
        pasteboard.setString(displayString, forType: .string)
    }

    static func presentConfirmation(for url: URL, displayString: String) {
        DispatchQueue.main.async {
            let handlerName = NSWorkspace.shared.urlForApplication(toOpen: url)
                .map { FileManager.default.displayName(atPath: $0.path) }
            let alert = makeAlert(from: confirmationSpec(handlerName: handlerName), showing: displayString)
            show(alert) { response in
                handleConfirmationResponse(response, url: url) { NSWorkspace.shared.open($0) }
            }
        }
    }

    static func presentBlock(reason: UntrustedURL.DenialReason, displayString: String) {
        DispatchQueue.main.async {
            let alert = makeAlert(from: blockSpec(reason: reason), showing: displayString)
            show(alert) { response in
                handleBlockResponse(response, displayString: displayString, pasteboard: .general)
            }
        }
    }

    static func makeAlert(from spec: UntrustedURLAlertSpec, showing displayString: String) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.icon = NSImage(named: NSImage.cautionName)
        alert.messageText = spec.title
        alert.informativeText = spec.informativeText
        for (index, title) in spec.buttons.enumerated() {
            let button = alert.addButton(withTitle: title)
            button.keyEquivalent = index == spec.defaultButtonIndex ? "\r" : ""
        }
        let defaultButton = alert.buttons[spec.defaultButtonIndex]
        let pressDefaultButton = { defaultButton.performClick(nil) }
        alert.accessoryView = DefaultButtonKeyView(
            wrapping: linkBox(displayString, pressDefaultButton: pressDefaultButton),
            pressDefaultButton: pressDefaultButton)
        return alert
    }

    private static func show(_ alert: NSAlert, then handle: @escaping (NSApplication.ModalResponse) -> Void) {
        guard let window = NSApp.keyWindow else {
            handle(alert.runModal())
            return
        }
        alert.beginSheetModal(for: window, completionHandler: handle)
    }

    private static func linkBox(_ text: String, pressDefaultButton: @escaping () -> Void) -> NSView {
        let scroller = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 88))
        scroller.hasVerticalScroller = true
        scroller.hasHorizontalScroller = false
        scroller.borderType = .bezelBorder
        scroller.autohidesScrollers = true

        let textView = LinkTextView(frame: NSRect(origin: .zero, size: scroller.contentSize))
        textView.pressDefaultButton = pressDefaultButton
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.font = NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        textView.textContainerInset = NSSize(width: 4, height: 4)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.string = text
        scroller.documentView = textView
        return scroller
    }
}

private enum DefaultButtonKey {
    private static let keyCodes: Set<UInt16> = [36, 53, 76]

    static func matches(_ event: NSEvent) -> Bool {
        keyCodes.contains(event.keyCode)
            && event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
    }
}

private final class LinkTextView: NSTextView {
    var pressDefaultButton: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        guard DefaultButtonKey.matches(event), let pressDefaultButton else {
            super.keyDown(with: event)
            return
        }
        pressDefaultButton()
    }
}

private final class DefaultButtonKeyView: NSView {
    private let pressDefaultButton: () -> Void

    init(wrapping content: NSView, pressDefaultButton: @escaping () -> Void) {
        self.pressDefaultButton = pressDefaultButton
        super.init(frame: content.frame)
        content.frame.origin = .zero
        content.autoresizingMask = [.width, .height]
        addSubview(content)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard DefaultButtonKey.matches(event) else { return super.performKeyEquivalent(with: event) }
        pressDefaultButton()
        return true
    }
}

enum OpenURLRoute: Equatable {
    case untrusted(String)
    case textEditor(URL)
    case open(URL)
}

enum OpenURLRouting {
    static func route(kind: ghostty_action_open_url_kind_e, string: String) -> OpenURLRoute {
        switch kind {
        case GHOSTTY_ACTION_OPEN_URL_KIND_OSC8:
            return .untrusted(string)
        case GHOSTTY_ACTION_OPEN_URL_KIND_TEXT:
            return .textEditor(locate(string))
        case GHOSTTY_ACTION_OPEN_URL_KIND_HTML:
            return .open(locate(string))
        default:
            return .untrusted(classifiableForm(of: string))
        }
    }

    private static func classifiableForm(of string: String) -> String {
        if URL(string: string)?.scheme != nil || UntrustedURL.containsUnsafeCharacters(string) {
            return string
        }
        let expanded = (string as NSString).standardizingPath
        return URL(filePath: expanded).absoluteString
    }

    private static func locate(_ string: String) -> URL {
        if let parsed = URL(string: string), parsed.scheme != nil {
            return parsed
        }
        return URL(fileURLWithPath: string)
    }
}
