import XCTest

final class PaneCardsUITests: CalyxUITestCase {

    private var terminalWindow: XCUIElement { app.windows.firstMatch }

    private func headerElements(withSuffix suffix: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@", "calyx.paneHeader.", suffix)
        )
    }

    private func paneHeaderElements() -> XCUIElementQuery {
        app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "calyx.paneHeader.")
        )
    }

    private func splitterCount() -> Int {
        terminalWindow.descendants(matching: .splitter).count
    }

    @discardableResult
    private func waitForSplitterCount(timeout: TimeInterval = 5, where predicate: (Int) -> Bool) -> Int {
        let deadline = Date().addingTimeInterval(timeout)
        var observed = splitterCount()
        while !predicate(observed), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            observed = splitterCount()
        }
        return observed
    }

    private func clickFocusedHeaderButton(_ suffix: String) {
        let button = headerElements(withSuffix: suffix).firstMatch
        XCTAssertTrue(waitFor(button, timeout: 10), "the focused pane's header must expose \(suffix)")
        button.click()
    }

    func test_headerSplitRight_addsASplitter() {
        XCTAssertTrue(waitFor(terminalWindow, timeout: 10))
        let before = splitterCount()

        clickFocusedHeaderButton(".splitRightButton")

        let after = waitForSplitterCount { $0 > before }
        XCTAssertGreaterThan(after, before)
    }

    func test_headerClose_removesAPane() {
        XCTAssertTrue(waitFor(terminalWindow, timeout: 10))
        clickFocusedHeaderButton(".splitRightButton")
        let split = waitForSplitterCount { $0 >= 1 }
        XCTAssertGreaterThanOrEqual(split, 1)

        clickFocusedHeaderButton(".closeButton")

        let after = waitForSplitterCount(timeout: 10) { $0 < split }
        XCTAssertLessThan(after, split)
    }

    func test_turningPaneCardsOff_removesHeaders() {
        XCTAssertTrue(waitFor(terminalWindow, timeout: 10))
        XCTAssertTrue(waitFor(paneHeaderElements().firstMatch, timeout: 10), "cards are on by default")

        app.activate()
        menuAction("Calyx", item: "Settings…")
        let settingsWindow = app.windows.firstMatch
        XCTAssertTrue(waitFor(settingsWindow, timeout: 10))
        let paneButton = settingsWindow.toolbars.buttons["Appearance"]
        XCTAssertTrue(waitFor(paneButton, timeout: 5))
        paneButton.click()
        let toggle = app.descendants(matching: .any)
            .matching(identifier: "calyx.settings.appearance.paneCardsSwitch").firstMatch
        XCTAssertTrue(waitFor(toggle, timeout: 5))
        toggle.click()

        let deadline = Date().addingTimeInterval(5)
        while paneHeaderElements().count > 0, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(paneHeaderElements().count, 0, "turning the switch off must remove every pane header")
    }
}
