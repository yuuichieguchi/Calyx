import XCTest

final class WindowHeaderUITests: CalyxUITestCase {

    private var window: XCUIElement { app.windows.firstMatch }

    private var fullScreenButton: XCUIElement { window.buttons[XCUIIdentifierFullScreenWindow] }

    func test_modeChips_switchModes_andSitInTheHeaderRightOfTrafficLights() {
        XCTAssertTrue(waitFor(window, timeout: 10))
        let toggle = app.descendants(matching: .any).matching(identifier: "calyx.git.modeToggle").firstMatch
        XCTAssertTrue(waitFor(toggle), "The sidebar mode chips must exist")
        XCTAssertTrue(waitFor(fullScreenButton), "The full screen button must exist")
        let windowFrame = window.frame
        let fullScreenMaxX = fullScreenButton.frame.maxX

        for label in ["Changes", "Agents", "Tabs"] {
            let chip = toggle.buttons[label]
            XCTAssertTrue(waitFor(chip), "The \(label) chip must exist")
            let chipFrame = chip.frame
            XCTAssertGreaterThanOrEqual(chipFrame.minY, windowFrame.minY, "\(label) chip top")
            XCTAssertLessThanOrEqual(chipFrame.maxY, windowFrame.minY + 40, "\(label) chip must sit within the 40pt header")
            XCTAssertGreaterThanOrEqual(chipFrame.minX, fullScreenMaxX + 12 - 1, "\(label) chip must clear the traffic lights")

            chip.click()

            let deadline = Date().addingTimeInterval(3)
            while !chip.isSelected, Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
            XCTAssertTrue(chip.isSelected, "Clicking \(label) must select it")
        }
    }

    func test_hiddenSidebar_firstTabClearsTrafficLights() {
        XCTAssertTrue(waitFor(window, timeout: 10))
        let sidebar = app.descendants(matching: .any).matching(identifier: "calyx.sidebar").firstMatch
        XCTAssertTrue(waitFor(sidebar))
        toggleSidebarViaMenu()
        waitForNonExistence(sidebar)

        let firstTab = tabBarTabsQuery().allElementsBoundByIndex.min { $0.frame.minX < $1.frame.minX }
        XCTAssertNotNil(firstTab, "A tab bar tab must exist")
        XCTAssertTrue(waitFor(fullScreenButton))
        guard let firstTab else { return }
        XCTAssertGreaterThanOrEqual(firstTab.frame.minX, fullScreenButton.frame.maxX + 11)
        XCTAssertLessThanOrEqual(firstTab.frame.maxY, window.frame.minY + 40)
    }

    func test_sidebarCardSitsAsFarBelowThePillsAsThePillsSitBelowTheWindowTop() {
        XCTAssertTrue(waitFor(window, timeout: 10))
        let card = app.descendants(matching: .any).matching(identifier: "calyx.sidebar.card").firstMatch
        XCTAssertTrue(waitFor(card), "The sidebar card must exist")
        let toggle = app.descendants(matching: .any).matching(identifier: "calyx.git.modeToggle").firstMatch
        XCTAssertTrue(waitFor(toggle), "The sidebar mode chips must exist")
        let chip = toggle.buttons["Tabs"]
        XCTAssertTrue(waitFor(chip), "The Tabs chip must exist")

        let pillTop: CGFloat = 7
        let pillHeight: CGFloat = 27
        let windowTop = window.frame.minY
        let cardTop = card.frame.minY
        let chipFrame = chip.frame

        XCTAssertEqual(cardTop, windowTop + pillTop + pillHeight + pillTop, accuracy: 1)
        XCTAssertEqual(cardTop - chipFrame.maxY, chipFrame.minY - windowTop, accuracy: 1)
    }
}
