import AppKit

@MainActor
enum ClipboardConfirmationAlert {
    nonisolated static let rememberToggleTitle = "Allow without asking again for the rest of this session"

    private static let width: CGFloat = 460
    private static let contentsHeight: CGFloat = 88
    private static let imageHeight: CGFloat = 160
    private static let spacing: CGFloat = 8

    static func makeAlert(
        kind: ClipboardRequest,
        contents: String,
        canRemember: Bool,
        previewImage: NSImage?,
        onAction: @escaping (ClipboardConfirmationAction) -> Void
    ) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.icon = NSImage(named: NSImage.cautionName)
        alert.messageText = kind.windowTitle
        alert.informativeText = kind.descriptionText
        alert.showsSuppressionButton = canRemember
        alert.suppressionButton?.title = rememberToggleTitle

        let confirm = alert.addButton(withTitle: kind.confirmButtonTitle)
        confirm.keyEquivalent = "\r"
        confirm.keyEquivalentModifierMask = []
        let cancel = alert.addButton(withTitle: kind.cancelButtonTitle)
        cancel.keyEquivalent = "\u{1b}"
        cancel.keyEquivalentModifierMask = []

        let responder = ClipboardAlertResponder(alert: alert, onAction: onAction)
        confirm.target = responder
        confirm.action = #selector(ClipboardAlertResponder.confirm(_:))
        cancel.target = responder
        cancel.action = #selector(ClipboardAlertResponder.cancel(_:))

        alert.accessoryView = ClipboardAlertAccessoryView(
            responder: responder,
            contents: contentsBox(contents, responder: responder),
            image: previewImage.map(imageBox(_:)),
            spacing: spacing)
        return alert
    }

    private static func contentsBox(_ text: String, responder: ClipboardAlertResponder) -> NSScrollView {
        let scroller = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: contentsHeight))
        scroller.hasVerticalScroller = true
        scroller.hasHorizontalScroller = false
        scroller.borderType = .bezelBorder
        scroller.autohidesScrollers = true

        let textView = ClipboardContentsTextView(frame: NSRect(origin: .zero, size: scroller.contentSize))
        textView.responder = responder
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.font = NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        textView.textContainerInset = NSSize(width: 4, height: 4)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.string = text
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        scroller.documentView = textView
        scroller.contentView.scroll(to: .zero)
        return scroller
    }

    private static func imageBox(_ image: NSImage) -> NSImageView {
        let imageView = NSImageView(frame: NSRect(x: 0, y: 0, width: width, height: imageHeight))
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.imageFrameStyle = .none
        imageView.isEditable = false
        return imageView
    }
}

@MainActor
private final class ClipboardAlertResponder: NSObject {
    private weak var alert: NSAlert?
    private let onAction: (ClipboardConfirmationAction) -> Void

    init(alert: NSAlert, onAction: @escaping (ClipboardConfirmationAction) -> Void) {
        self.alert = alert
        self.onAction = onAction
    }

    @objc func confirm(_ sender: Any?) {
        onAction(.allow(rememberToggle: alert?.suppressionButton?.state == .on))
    }

    @objc func cancel(_ sender: Any?) {
        onAction(.cancel)
    }

    func handle(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
        switch event.keyCode {
        case 36, 76:
            confirm(nil)
            return true
        case 53:
            cancel(nil)
            return true
        default:
            return false
        }
    }
}

private final class ClipboardContentsTextView: NSTextView {
    weak var responder: ClipboardAlertResponder?

    override func keyDown(with event: NSEvent) {
        guard let responder, responder.handle(event) else {
            super.keyDown(with: event)
            return
        }
    }
}

private final class ClipboardAlertAccessoryView: NSView {
    private let responder: ClipboardAlertResponder

    init(responder: ClipboardAlertResponder, contents: NSScrollView, image: NSImageView?, spacing: CGFloat) {
        self.responder = responder
        let imageHeight = image.map { $0.frame.height + spacing } ?? 0
        super.init(frame: NSRect(
            x: 0, y: 0, width: contents.frame.width, height: contents.frame.height + imageHeight))
        contents.frame.origin = .zero
        contents.autoresizingMask = [.width, .height]
        addSubview(contents)
        if let image {
            image.frame.origin = NSPoint(x: 0, y: contents.frame.height + spacing)
            image.autoresizingMask = [.width, .minYMargin]
            addSubview(image)
        }
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard responder.handle(event) else { return super.performKeyEquivalent(with: event) }
        return true
    }
}
