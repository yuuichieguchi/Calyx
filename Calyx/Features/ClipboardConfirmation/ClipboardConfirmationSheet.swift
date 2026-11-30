import AppKit

@MainActor
final class ClipboardConfirmationSheet {
    private var alert: NSAlert?
    private var shownTokenID: UUID?
    private weak var parent: NSWindow?
    private var onAction: ((ClipboardConfirmationAction) -> Void)?

    var shownAlert: NSAlert? { alert }

    func present(
        _ token: ClipboardConfirmationToken,
        in window: NSWindow?,
        onAction: @escaping (ClipboardConfirmationAction) -> Void
    ) {
        self.parent = window
        self.onAction = onAction
        show(token)
    }

    func replace(with token: ClipboardConfirmationToken) {
        guard let previous = alert else { return }
        alert = nil
        shownTokenID = nil
        parent?.endSheet(previous.window)
        show(token)
    }

    func dismiss(from window: NSWindow?) {
        guard let current = alert else { return }
        alert = nil
        shownTokenID = nil
        onAction = nil
        window?.endSheet(current.window)
    }

    private func show(_ token: ClipboardConfirmationToken) {
        let alert = ClipboardConfirmationAlert.makeAlert(
            kind: token.kind,
            contents: token.displayText,
            canRemember: token.canRemember,
            previewImage: token.previewImage
        ) { [weak self, id = token.id] action in
            self?.answer(action, fromTokenID: id)
        }
        alert.layout()
        self.alert = alert
        shownTokenID = token.id
        parent?.beginSheet(alert.window)
    }

    private func answer(_ action: ClipboardConfirmationAction, fromTokenID id: UUID) {
        guard alert != nil, shownTokenID == id else { return }
        onAction?(action)
    }
}
