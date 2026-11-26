import XCTest

final class CloseConfirmationE2ETests: CalyxUITestCase {

    func test_cmdW_withRunningProcess_promptsAndCancelKeepsPane_thenIdlePaneClosesWithoutPrompt() {
        let window = app.windows.firstMatch
        XCTAssertTrue(waitFor(window), "App window did not appear after launch.")

        panePasteAndReturn("sleep 30")
        sleep(1)

        app.typeKey("w", modifierFlags: .command)

        let alert = app.dialogs.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "Cmd+W on a pane running `sleep 30` must show a confirmation.")
        XCTAssertTrue(alert.staticTexts["Close Terminal?"].exists, "The confirmation must be titled \"Close Terminal?\".")
        XCTAssertTrue(alert.buttons["Close"].exists)

        alert.buttons["Cancel"].click()
        waitForNonExistence(alert, timeout: 5)
        XCTAssertTrue(window.exists, "Cancel must keep the pane and its window open.")

        app.typeKey("c", modifierFlags: .control)
        sleep(2)

        app.typeKey("w", modifierFlags: .command)

        XCTAssertFalse(
            app.dialogs.firstMatch.waitForExistence(timeout: 3),
            "Cmd+W on an idle shell prompt must close without a confirmation."
        )
        waitForNonExistence(window, timeout: 5)
    }
}
