// TabManagementUITests.swift
// CalyxUITests

import XCTest

final class TabManagementUITests: CalyxUITestCase {

    override var additionalLaunchArguments: [String] { ["-AppleActionOnDoubleClick", "Maximize"] }

    func test_initialState_hasOneTab() {
        let tabCount = countTabBarTabs()
        XCTAssertEqual(tabCount, 1, "Initial state should have exactly one tab")
    }

    func test_createNewTab_addsTab() {
        createNewTabViaMenu()

        // Wait for the second tab to appear
        Thread.sleep(forTimeInterval: 1.0)

        let tabCount = countTabBarTabs()
        XCTAssertEqual(tabCount, 2, "Should have two tabs after creating a new one")
    }

    func test_closeTab_removesTab() {
        // Create a second tab
        createNewTabViaMenu()
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertEqual(countTabBarTabs(), 2, "Should have two tabs before closing")

        // Close the active tab via menu
        closeTabViaMenu()

        // Wait for tab removal
        Thread.sleep(forTimeInterval: 1.0)

        let tabCount = countTabBarTabs()
        XCTAssertEqual(tabCount, 1, "Should have one tab after closing")
    }

    func test_closeLastTab_closesWindow() {
        // Close the only tab
        closeTabViaMenu()

        // The window should close and the app should terminate
        waitForNonExistence(app.windows.firstMatch)
    }

    /// Regression guard for a macOS 27 bug: the tab strip's own
    /// accessibility identifier (`calyx.tabBar`), applied to a plain
    /// HStack, propagated down to its children and overrode the "+"
    /// button's own identifier, so the button surfaced as `calyx.tabBar`
    /// with label "Add" instead of `calyx.tabBar.newTabButton`. Fixed by
    /// making the strip a real container element via
    /// `.accessibilityElement(children: .contain)`.
    func test_newTabButton_isExposedByAccessibilityIdentifier_andCreatesTab() {
        let initialTabCount = countTabBarTabs()

        let newTabButton = app.buttons["calyx.tabBar.newTabButton"]
        XCTAssertTrue(waitFor(newTabButton), "New tab '+' button should be exposed by its accessibility identifier")

        newTabButton.click()

        let observedCount = waitForCount({ self.countTabBarTabs() }, toEqual: initialTabCount + 1, timeout: 3)
        XCTAssertEqual(
            observedCount, initialTabCount + 1,
            "Clicking the '+' button should create exactly one new tab"
        )
    }

    private func emptyHeaderCoordinate(in window: XCUIElement) -> XCUICoordinate? {
        guard let lastTab = tabBarTabsQuery().allElementsBoundByIndex.max(by: { $0.frame.maxX < $1.frame.maxX }) else {
            XCTFail("Should find at least one tab element")
            return nil
        }
        let newTabButton = app.buttons["calyx.tabBar.newTabButton"]
        XCTAssertTrue(waitFor(newTabButton), "New tab '+' button should exist")
        let lastTabFrame = lastTab.frame
        let newTabButtonFrame = newTabButton.frame
        let targetX = (lastTabFrame.maxX + newTabButtonFrame.minX) / 2
        let targetY = lastTabFrame.midY
        XCTAssertGreaterThan(newTabButtonFrame.minX - lastTabFrame.maxX, 16, "There must be empty header space between the last tab and '+'")
        let windowFrame = window.frame
        return window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: targetX - windowFrame.minX, dy: targetY - windowFrame.minY))
    }

    private func waitForWindowFrame(_ window: XCUIElement, toDifferFrom frame: CGRect, timeout: TimeInterval = 3) -> CGRect {
        let deadline = Date().addingTimeInterval(timeout)
        var observed = window.frame
        while observed == frame, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            observed = window.frame
        }
        return observed
    }

    private func waitForWindowFrame(_ window: XCUIElement, toEqual frame: CGRect, timeout: TimeInterval = 3) -> CGRect {
        let deadline = Date().addingTimeInterval(timeout)
        var observed = window.frame
        while observed != frame, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            observed = window.frame
        }
        return observed
    }

    func test_doubleClickEmptyTabStripArea_zoomsWindow() {
        XCTAssertEqual(countTabBarTabs(), 1, "Should start with exactly one tab")
        let window = app.windows.firstMatch
        XCTAssertTrue(waitFor(window), "App window should exist")
        let initialWindowFrame = window.frame

        guard let target = emptyHeaderCoordinate(in: window) else { return }
        target.doubleClick()

        let zoomedFrame = waitForWindowFrame(window, toDifferFrom: initialWindowFrame)
        XCTAssertNotEqual(zoomedFrame, initialWindowFrame, "Double-clicking the empty header must zoom the window")
        XCTAssertEqual(countTabBarTabs(), 1, "Double-clicking the empty header must not create a tab")

        guard let restoreTarget = emptyHeaderCoordinate(in: window) else { return }
        restoreTarget.doubleClick()

        let restoredFrame = waitForWindowFrame(window, toEqual: initialWindowFrame)
        XCTAssertEqual(restoredFrame, initialWindowFrame, "Double-clicking again must restore the window frame")
        XCTAssertEqual(countTabBarTabs(), 1)
    }

    func test_doubleClickTabBarTab_startsRename_withoutZoomingWindow() {
        let window = app.windows.firstMatch
        XCTAssertTrue(waitFor(window), "App window should exist")
        let initialWindowFrame = window.frame
        let tab = tabBarTabsQuery().firstMatch
        XCTAssertTrue(waitFor(tab), "A tab bar tab should exist")

        tab.doubleClick()

        let textField = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "calyx.tabBar.tabNameTextField."))
            .firstMatch
        XCTAssertTrue(waitFor(textField), "Double-clicking a tab must start renaming it")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(window.frame, initialWindowFrame, "Double-clicking a tab must not zoom the window")
    }

    func test_dragEmptyHeaderSpot_movesWindow() {
        let window = app.windows.firstMatch
        XCTAssertTrue(waitFor(window), "App window should exist")
        let initialWindowFrame = window.frame

        guard let start = emptyHeaderCoordinate(in: window) else { return }
        start.click(forDuration: 0.2, thenDragTo: start.withOffset(CGVector(dx: 60, dy: 40)))

        let movedFrame = waitForWindowFrame(window, toDifferFrom: initialWindowFrame)
        XCTAssertNotEqual(movedFrame.origin, initialWindowFrame.origin, "Dragging the empty header must move the window")
        XCTAssertEqual(movedFrame.size, initialWindowFrame.size, "Dragging the header must not resize the window")
    }
}
