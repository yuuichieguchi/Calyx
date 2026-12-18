import AppKit
import XCTest

final class AdaptiveHorizontalPaddingE2ETests: MCPAppsE2ETestCaseBase {

    struct PaddingMeasurement {
        let left: CGFloat
        let right: CGFloat
        let paneWidth: CGFloat
        let headerWidth: CGFloat
    }

    private lazy var xdgConfigHome: String = {
        let dir = NSTemporaryDirectory() + "CalyxUITests-xdg-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: dir + "/ghostty", withIntermediateDirectories: true)
        return dir
    }()

    private var ghosttyConfigPath: String {
        xdgConfigHome + "/ghostty/config"
    }

    override var additionalLaunchArguments: [String] {
        super.additionalLaunchArguments + ["--demo-window-frame=1440x900"]
    }

    override var additionalLaunchEnvironment: [String: String] {
        ["XDG_CONFIG_HOME": xdgConfigHome]
    }

    override func setUp() async throws {
        writeGhosttyConfig("window-padding-x = 310\n")
        try await super.setUp()
    }

    override func tearDown() async throws {
        defer { try? FileManager.default.removeItem(atPath: xdgConfigHome) }
        try await super.tearDown()
    }

    private func writeGhosttyConfig(_ contents: String) {
        let ghosttyDir = xdgConfigHome + "/ghostty"
        try? FileManager.default.createDirectory(atPath: ghosttyDir, withIntermediateDirectories: true)
        do {
            try contents.write(toFile: ghosttyConfigPath, atomically: true, encoding: .utf8)
        } catch {
            XCTFail("failed to write test Ghostty config at \(ghosttyConfigPath): \(error)")
        }
    }

    private func headerElement(for surfaceID: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: "calyx.paneHeader.\(surfaceID)")
            .firstMatch
    }

    private func paneElement(for surfaceID: String) -> XCUIElement {
        app.textViews
            .matching(identifier: "calyx.terminal.pane.\(surfaceID)")
            .firstMatch
    }

    private func allTerminalPanes() -> XCUIElementQuery {
        app.textViews.matching(NSPredicate(format: "identifier BEGINSWITH %@", "calyx.terminal.pane."))
    }

    private func measurePadding(for surfaceID: String) -> PaddingMeasurement? {
        let header = headerElement(for: surfaceID)
        let pane = paneElement(for: surfaceID)
        guard header.exists, pane.exists else { return nil }
        let headerFrame = header.frame
        let paneFrame = pane.frame
        guard headerFrame.width > 0, paneFrame.width > 0 else { return nil }
        return PaddingMeasurement(
            left: paneFrame.minX - headerFrame.minX,
            right: headerFrame.maxX - paneFrame.maxX,
            paneWidth: paneFrame.width,
            headerWidth: headerFrame.width
        )
    }

    @discardableResult
    private func waitForPadding(
        for surfaceID: String,
        timeout: TimeInterval = 10,
        where predicate: (PaddingMeasurement) -> Bool
    ) -> PaddingMeasurement? {
        let deadline = Date().addingTimeInterval(timeout)
        var last: PaddingMeasurement?
        while Date() < deadline {
            if let current = measurePadding(for: surfaceID) {
                last = current
                if predicate(current) {
                    return current
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return last
    }

    private func waitForPaneCount(_ expected: Int, timeout: TimeInterval = 10) -> Bool {
        waitForCount({ allTerminalPanes().count }, toEqual: expected, timeout: timeout) == expected
    }

    private func waitForNonExistence(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while element.exists, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return !element.exists
    }

    func test_adaptiveHorizontalPadding_dockSplitZoomAndHotReload() throws {
        waitForIPCActivation()
        let surfaceID = mcpPaneExec("echo $CALYX_SURFACE_ID")
        XCTAssertFalse(surfaceID.isEmpty, "$CALYX_SURFACE_ID must be set for every ghostty-spawned pane")
        waitForFixtureReady(surfaceID: surfaceID)

        // 1. Full-width tab keeps configured 310pt horizontal padding on both sides.
        let full = try XCTUnwrap(waitForPadding(for: surfaceID) {
            abs($0.left - 310) <= 3 && abs($0.right - 310) <= 3
        }, "full-width pane did not apply configured 310pt horizontal padding; last=\(String(describing: measurePadding(for: surfaceID)))")

        // 2. Open MCP App dock: padding shrinks so text width stays close to full-width.
        let envelope = mcpAppsCallSync(
            method: "tools/call",
            paramsJSON: toolCallParamsJSON(name: "\(Self.fixtureAlias)-show_counter", argumentsJSON: "{\"action\": \"none\"}"),
            surfaceID: surfaceID,
            timeoutAttempts: 30
        )
        XCTAssertNil((envelope["result"] as? [String: Any])?["isError"], "show_counter returned error: \(envelope)")

        let dock = dockElement(surfaceID: surfaceID)
        XCTAssertTrue(waitFor(dock, timeout: 20), "MCP Apps dock did not appear")

        let docked = try XCTUnwrap(waitForPadding(for: surfaceID) {
            $0.headerWidth < full.headerWidth - 100 && $0.left < 150 && $0.right < 150
        }, "docked pane did not shrink horizontal padding; last=\(String(describing: measurePadding(for: surfaceID)))")
        XCTAssertLessThan(docked.headerWidth, full.headerWidth - 100)
        XCTAssertLessThan(docked.left, 150)
        XCTAssertLessThan(docked.right, 150)
        XCTAssertTrue(
            abs(docked.paneWidth - full.paneWidth) <= 6 || docked.left <= 10,
            "docked pane should preserve text width or hit adaptive floor; full=\(full), docked=\(docked)"
        )

        // 3. Close MCP App dock: restores full 310pt padding.
        let dockCloseButton = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'calyx.mcpApps.view.' AND identifier ENDSWITH '.closeButton'"
        )).firstMatch
        XCTAssertTrue(waitFor(dockCloseButton, timeout: 10), "dock close button not found")
        dockCloseButton.click()
        XCTAssertTrue(waitForNonExistence(dock, timeout: 10), "MCP Apps dock did not close")

        let restoredAfterDock = waitForPadding(for: surfaceID) {
            abs($0.left - 310) <= 3 && abs($0.right - 310) <= 3
        }
        XCTAssertNotNil(restoredAfterDock)
        XCTAssertEqual(restoredAfterDock?.left ?? -1, 310, accuracy: 3)
        XCTAssertEqual(restoredAfterDock?.right ?? -1, 310, accuracy: 3)

        // 4. Horizontal split (Split Right): padding shrinks to 8pt floor; Zoom restores 310pt.
        let splitRightButton = app.descendants(matching: .any)
            .matching(identifier: "calyx.paneHeader.\(surfaceID).splitRightButton")
            .firstMatch
        XCTAssertTrue(waitFor(splitRightButton, timeout: 10), "splitRightButton not found")
        splitRightButton.click()
        XCTAssertTrue(waitForPaneCount(2, timeout: 10), "horizontal split did not create a second pane")

        let splitRight = waitForPadding(for: surfaceID) {
            abs($0.left - 8) <= 3 && abs($0.right - 8) <= 3
        }
        XCTAssertEqual(splitRight?.left ?? -1, 8, accuracy: 3, "horizontal split must floor left padding at 8pt")
        XCTAssertEqual(splitRight?.right ?? -1, 8, accuracy: 3, "horizontal split must floor right padding at 8pt")

        // Focus original pane, zoom it, verify 310pt returns, then unzoom back to 8pt.
        paneElement(for: surfaceID).click()
        app.typeKey(.return, modifierFlags: [.command, .shift])

        let zoomed = waitForPadding(for: surfaceID) {
            abs($0.left - 310) <= 3 && abs($0.right - 310) <= 3
        }
        XCTAssertEqual(zoomed?.left ?? -1, 310, accuracy: 3, "zoomed pane must restore 310pt left padding")
        XCTAssertEqual(zoomed?.right ?? -1, 310, accuracy: 3, "zoomed pane must restore 310pt right padding")

        app.typeKey(.return, modifierFlags: [.command, .shift])
        let unzoomed = waitForPadding(for: surfaceID) {
            abs($0.left - 8) <= 3 && abs($0.right - 8) <= 3
        }
        XCTAssertEqual(unzoomed?.left ?? -1, 8, accuracy: 3)
        XCTAssertEqual(unzoomed?.right ?? -1, 8, accuracy: 3)

        // Close the second pane to return to single-pane full width.
        let secondHorizontalPane = allTerminalPanes()
            .matching(NSPredicate(format: "identifier != %@", "calyx.terminal.pane.\(surfaceID)"))
            .firstMatch
        XCTAssertTrue(waitFor(secondHorizontalPane, timeout: 5))
        secondHorizontalPane.click()
        app.typeKey("w", modifierFlags: [.command])
        XCTAssertTrue(waitForPaneCount(1, timeout: 10), "closing second horizontal pane failed")

        let restoredAfterHorizontal = waitForPadding(for: surfaceID) {
            abs($0.left - 310) <= 3 && abs($0.right - 310) <= 3
        }
        XCTAssertEqual(restoredAfterHorizontal?.left ?? -1, 310, accuracy: 3)
        XCTAssertEqual(restoredAfterHorizontal?.right ?? -1, 310, accuracy: 3)

        // 5. Vertical split (Split Down): pane keeps full tab width, so 310pt padding stays intact.
        let splitDownButton = app.descendants(matching: .any)
            .matching(identifier: "calyx.paneHeader.\(surfaceID).splitDownButton")
            .firstMatch
        XCTAssertTrue(waitFor(splitDownButton, timeout: 10), "splitDownButton not found")
        splitDownButton.click()
        XCTAssertTrue(waitForPaneCount(2, timeout: 10), "vertical split did not create a second pane")

        let splitDown = waitForPadding(for: surfaceID) {
            abs($0.left - 310) <= 3 && abs($0.right - 310) <= 3
        }
        XCTAssertEqual(splitDown?.left ?? -1, 310, accuracy: 3)
        XCTAssertEqual(splitDown?.right ?? -1, 310, accuracy: 3)

        let secondVerticalPane = allTerminalPanes()
            .matching(NSPredicate(format: "identifier != %@", "calyx.terminal.pane.\(surfaceID)"))
            .firstMatch
        XCTAssertTrue(waitFor(secondVerticalPane, timeout: 5))
        secondVerticalPane.click()
        app.typeKey("w", modifierFlags: [.command])
        XCTAssertTrue(waitForPaneCount(1, timeout: 10), "closing second vertical pane failed")

        // 6. Live hot-reload with asymmetric window-padding-x = 200, 40.
        writeGhosttyConfig("window-padding-x = 200, 40\n")
        let reloaded = waitForPadding(for: surfaceID, timeout: 10) {
            abs($0.left - 200) <= 3 && abs($0.right - 40) <= 3
        }
        XCTAssertEqual(reloaded?.left ?? -1, 200, accuracy: 3, "hot-reload must apply new left padding 200pt")
        XCTAssertEqual(reloaded?.right ?? -1, 40, accuracy: 3, "hot-reload must apply new right padding 40pt")
    }
}
