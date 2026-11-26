import XCTest
@testable import Calyx

@MainActor
final class CloseConfirmationTests: XCTestCase {

    override func tearDown() {
        CloseConfirmation._responderForTesting = nil
        super.tearDown()
    }

    private func assertPrompt(
        _ prompt: CloseConfirmation.Prompt,
        message: String,
        informative: String,
        button: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(prompt.messageText, message, file: file, line: line)
        XCTAssertEqual(prompt.informativeText, informative, file: file, line: line)
        XCTAssertEqual(prompt.confirmButtonTitle, button, file: file, line: line)
    }

    func test_closeTerminalPrompt_text() {
        assertPrompt(.closeTerminal,
                     message: "Close Terminal?",
                     informative: "The terminal still has a running process. If you close the terminal the process will be killed.",
                     button: "Close")
    }

    func test_closeTabPrompt_text() {
        assertPrompt(.closeTab,
                     message: "Close Tab?",
                     informative: "The terminal still has a running process. If you close the tab the process will be killed.",
                     button: "Close")
    }

    func test_closeOtherTabsPrompt_text() {
        assertPrompt(.closeOtherTabs,
                     message: "Close Other Tabs?",
                     informative: "At least one other tab still has a running process. If you close the tab the process will be killed.",
                     button: "Close")
    }

    func test_closeTabsOnTheRightPrompt_text() {
        assertPrompt(.closeTabsOnTheRight,
                     message: "Close Tabs on the Right?",
                     informative: "At least one tab to the right still has a running process. If you close the tab the process will be killed.",
                     button: "Close")
    }

    func test_closeGroupPrompt_text() {
        assertPrompt(.closeGroup,
                     message: "Close Group?",
                     informative: "At least one tab in this group still has a running process. If you close the group the process will be killed.",
                     button: "Close")
    }

    func test_closeOtherGroupsPrompt_text() {
        assertPrompt(.closeOtherGroups,
                     message: "Close Other Groups?",
                     informative: "At least one tab in the other groups still has a running process. If you close the groups the process will be killed.",
                     button: "Close")
    }

    func test_closeGroupsBelowPrompt_text() {
        assertPrompt(.closeGroupsBelow,
                     message: "Close Groups Below?",
                     informative: "At least one tab in the groups below still has a running process. If you close the groups the process will be killed.",
                     button: "Close")
    }

    func test_closeWindowPrompt_text() {
        assertPrompt(.closeWindow,
                     message: "Close Window?",
                     informative: "All terminal sessions in this window will be terminated.",
                     button: "Close")
    }

    func test_closeAllWindowsPrompt_text() {
        assertPrompt(.closeAllWindows,
                     message: "Close All Windows?",
                     informative: "All terminal sessions will be terminated.",
                     button: "Close All Windows")
    }

    func test_confirm_returnsTrue_whenResponderChoosesClose() {
        var received: [CloseConfirmation.Prompt] = []
        CloseConfirmation._responderForTesting = { received.append($0); return true }

        XCTAssertTrue(CloseConfirmation.confirm(.closeTab))
        XCTAssertEqual(received, [.closeTab])
    }

    func test_confirm_returnsFalse_whenResponderChoosesCancel() {
        var received: [CloseConfirmation.Prompt] = []
        CloseConfirmation._responderForTesting = { received.append($0); return false }

        XCTAssertFalse(CloseConfirmation.confirm(.closeWindow))
        XCTAssertEqual(received, [.closeWindow])
    }

    func test_isPresenting_isTrueOnlyWhileResponderRuns() {
        var presentingDuringCall: Bool?
        CloseConfirmation._responderForTesting = { _ in
            presentingDuringCall = CloseConfirmation.isPresenting
            return true
        }

        XCTAssertFalse(CloseConfirmation.isPresenting)
        _ = CloseConfirmation.confirm(.closeTerminal)

        XCTAssertEqual(presentingDuringCall, true)
        XCTAssertFalse(CloseConfirmation.isPresenting)
    }

    func test_nestedConfirm_whilePresenting_returnsFalseWithoutCallingResponder() {
        var calls: [CloseConfirmation.Prompt] = []
        var nestedResult: Bool?
        CloseConfirmation._responderForTesting = { prompt in
            calls.append(prompt)
            if prompt == .closeTab {
                nestedResult = CloseConfirmation.confirm(.closeTerminal)
            }
            return true
        }

        XCTAssertTrue(CloseConfirmation.confirm(.closeTab))
        XCTAssertEqual(nestedResult, false)
        XCTAssertEqual(calls, [.closeTab])
        XCTAssertFalse(CloseConfirmation.isPresenting)
    }
}
