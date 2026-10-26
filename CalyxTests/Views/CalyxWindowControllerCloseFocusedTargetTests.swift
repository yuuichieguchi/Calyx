import XCTest
@testable import Calyx

@MainActor
final class CalyxWindowControllerCloseFocusedTargetTests: XCTestCase {

    // ==================== Terminal tab, focused leaf present ====================

    /// Pins the fix: the pre-fix stub returned `.window`, not `.surface`.
    func test_closeFocusedTarget_terminalTabWithFocusedLeaf_returnsSurface() {
        let tabID = UUID()
        let leafID = UUID()

        let result = CalyxWindowController.closeFocusedTarget(
            tabID: tabID, content: .terminal, focusedLeafID: leafID
        )

        XCTAssertEqual(
            result, .surface(tabID: tabID, surfaceID: leafID),
            "A terminal tab with a focused pane must close just that pane, matching ghostty's own default " +
            "close_surface semantics for a single Cmd+W press"
        )
    }

    // ==================== Terminal tab, no focused leaf ====================

    /// Pins the fix: the pre-fix stub returned `.window`, not `.tab`.
    func test_closeFocusedTarget_terminalTabWithNoFocusedLeaf_returnsTab() {
        let tabID = UUID()

        let result = CalyxWindowController.closeFocusedTarget(
            tabID: tabID, content: .terminal, focusedLeafID: nil
        )

        XCTAssertEqual(
            result, .tab(tabID),
            "A terminal tab with no focused leaf has no single pane to close, so the whole tab must close"
        )
    }

    // ==================== Browser tab ====================

    /// Pins the fix: the pre-fix stub returned `.window`, not `.tab`. Passes a
    /// non-nil `focusedLeafID` deliberately (see file header) so this
    /// case actually exercises the `content` check, not just the
    /// nil-focusedLeafID branch.
    func test_closeFocusedTarget_browserTab_returnsTab() {
        let tabID = UUID()
        let leafID = UUID()

        let result = CalyxWindowController.closeFocusedTarget(
            tabID: tabID,
            content: .browser(url: URL(string: "https://example.com")!),
            focusedLeafID: leafID
        )

        XCTAssertEqual(
            result, .tab(tabID),
            "A browser tab has no ghostty-surface concept of \"the focused pane\" — a non-nil focusedLeafID " +
            "must not fool this into returning .surface"
        )
    }

    // ==================== Diff tab ====================

    /// Pins the fix: the pre-fix stub returned `.window`, not `.tab`. Same
    /// non-nil-`focusedLeafID` strengthening as the browser case above.
    func test_closeFocusedTarget_diffTab_returnsTab() {
        let tabID = UUID()
        let leafID = UUID()

        let result = CalyxWindowController.closeFocusedTarget(
            tabID: tabID,
            content: .diff(source: .unstaged(path: "README.md", workDir: "/tmp/repo")),
            focusedLeafID: leafID
        )

        XCTAssertEqual(
            result, .tab(tabID),
            "A diff tab has no ghostty-surface concept of \"the focused pane\" either — same contract as browser"
        )
    }

    // ==================== No active tab ====================

    /// Regression guard (see file header): the pre-fix stub's unconditional
    /// `.window` already matched this expectation. Kept as a regression
    /// guard — one of the five cases the spec enumerates, and a future
    /// implementation must not regress it (e.g. by force-unwrapping
    /// `tabID` and crashing, or by defaulting to `.tab` for a nil id).
    func test_closeFocusedTarget_noActiveTab_returnsWindow() {
        let result = CalyxWindowController.closeFocusedTarget(
            tabID: nil, content: nil, focusedLeafID: nil
        )

        XCTAssertEqual(
            result, .window,
            "A window with no active tab at all has nothing narrower than itself to close"
        )
    }
}
