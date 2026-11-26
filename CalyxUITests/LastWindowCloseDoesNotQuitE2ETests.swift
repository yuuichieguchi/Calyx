// LastWindowCloseDoesNotQuitE2ETests.swift
// CalyxUITests
//
// Closing the last window while a pane runs a process shows the
// "Close Window?" confirmation (not a quit prompt). Confirming it closes
// the window, the app keeps running with zero windows, and
// File > New Window still opens a new window.

import XCTest

final class LastWindowCloseDoesNotQuitE2ETests: CalyxUITestCase {

    private func countMainWindows() -> Int {
        app.windows.matching(NSPredicate(format: "NOT (title == %@)", "Sessions")).count
    }

    func test_closingLastWindow_confirmsCloseWindowNotQuit_appStaysRunning_newWindowCanStillBeOpened() {
        let initialWindow = app.windows.firstMatch
        XCTAssertTrue(waitFor(initialWindow), "App window did not appear after launch.")
        XCTAssertEqual(countMainWindows(), 1, "Expected exactly one window at launch.")

        panePasteAndReturn("sleep 300")

        initialWindow.buttons[XCUIIdentifierCloseWindow].click()

        let alert = app.dialogs.firstMatch
        XCTAssertTrue(
            alert.waitForExistence(timeout: 5),
            "Closing the last window while a pane runs `sleep 300` must show a close confirmation."
        )
        XCTAssertTrue(
            alert.staticTexts["Close Window?"].exists,
            "The confirmation must be titled \"Close Window?\"."
        )
        XCTAssertFalse(
            alert.staticTexts["Quit Calyx?"].exists,
            "Closing the last window must not show a quit confirmation."
        )
        alert.buttons["Close"].click()

        waitForNonExistence(initialWindow, timeout: 5)
        XCTAssertEqual(
            countMainWindows(), 0,
            "The window should have closed after confirming, but at least one main window is still present."
        )

        XCTAssertFalse(
            app.wait(for: .notRunning, timeout: 5),
            "Calyx must stay running after its last window closes, but the app process exited."
        )
        XCTAssertNotEqual(
            app.state, .notRunning,
            "Calyx's app state reports not-running after its last window closed; it must stay alive with zero windows open."
        )

        menuAction("File", item: "New Window")
        XCTAssertTrue(
            waitFor(app.windows.firstMatch, timeout: 8),
            "No window appeared after File > New Window while Calyx had zero windows open."
        )
        XCTAssertEqual(
            countMainWindows(), 1,
            "Expected exactly one window after opening a new one from the zero-window state, got \(countMainWindows())."
        )
    }
}
