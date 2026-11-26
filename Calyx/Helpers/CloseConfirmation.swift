import AppKit

/// The prompt shown before a user-initiated close would kill a process
/// that is still running, matching Ghostty's own close confirmations
/// (`ghostty/macos/Sources/Features/Terminal/TerminalController.swift`,
/// `BaseTerminalController.swift`). Whether a surface needs it is
/// libghostty's `needsConfirmQuit`, which follows the
/// `confirm-close-surface` setting; see `SurfaceRegistry.needsConfirmQuit(_:)`.
///
/// Shown with `runModal`, like the existing "Unsent Review Comments"
/// prompt, so callers stay synchronous. The main queue keeps running
/// while it is up, so a caller must look its target up again after a
/// Close answer: the target may have been closed by another path in
/// the meantime.
@MainActor
enum CloseConfirmation {
    struct Prompt: Equatable {
        let messageText: String
        let informativeText: String
        let confirmButtonTitle: String

        static let closeTerminal = Prompt(
            messageText: "Close Terminal?",
            informativeText: "The terminal still has a running process. If you close the terminal the process will be killed.",
            confirmButtonTitle: "Close")

        static let closeTab = Prompt(
            messageText: "Close Tab?",
            informativeText: "The terminal still has a running process. If you close the tab the process will be killed.",
            confirmButtonTitle: "Close")

        static let closeOtherTabs = Prompt(
            messageText: "Close Other Tabs?",
            informativeText: "At least one other tab still has a running process. If you close the tab the process will be killed.",
            confirmButtonTitle: "Close")

        static let closeTabsOnTheRight = Prompt(
            messageText: "Close Tabs on the Right?",
            informativeText: "At least one tab to the right still has a running process. If you close the tab the process will be killed.",
            confirmButtonTitle: "Close")

        static let closeGroup = Prompt(
            messageText: "Close Group?",
            informativeText: "At least one tab in this group still has a running process. If you close the group the process will be killed.",
            confirmButtonTitle: "Close")

        static let closeOtherGroups = Prompt(
            messageText: "Close Other Groups?",
            informativeText: "At least one tab in the other groups still has a running process. If you close the groups the process will be killed.",
            confirmButtonTitle: "Close")

        static let closeGroupsBelow = Prompt(
            messageText: "Close Groups Below?",
            informativeText: "At least one tab in the groups below still has a running process. If you close the groups the process will be killed.",
            confirmButtonTitle: "Close")

        static let closeWindow = Prompt(
            messageText: "Close Window?",
            informativeText: "All terminal sessions in this window will be terminated.",
            confirmButtonTitle: "Close")

        static let closeAllWindows = Prompt(
            messageText: "Close All Windows?",
            informativeText: "All terminal sessions will be terminated.",
            confirmButtonTitle: "Close All Windows")
    }

    /// True while a prompt is up. At most one is shown at a time.
    private(set) static var isPresenting = false

    #if DEBUG
    /// Test seam: answers in place of the alert (true = Close), so a test
    /// never blocks on a real `runModal`. `nil` (the default) shows the
    /// real alert. DO NOT use from production code.
    static var _responderForTesting: ((Prompt) -> Bool)?
    #endif

    /// Shows `prompt` and returns true when the user chose to close.
    /// Returns false without showing anything while another prompt is up.
    static func confirm(_ prompt: Prompt) -> Bool {
        guard !isPresenting else { return false }
        isPresenting = true
        defer { isPresenting = false }

        #if DEBUG
        if let responder = _responderForTesting {
            return responder(prompt)
        }
        #endif

        let alert = NSAlert()
        alert.messageText = prompt.messageText
        alert.informativeText = prompt.informativeText
        alert.alertStyle = .warning
        alert.addButton(withTitle: prompt.confirmButtonTitle)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
