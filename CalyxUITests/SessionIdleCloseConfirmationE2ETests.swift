import XCTest

final class SessionIdleCloseConfirmationE2ETests: CalyxUITestCase {

    private var homeDir: String!
    private var sessionDir: String!
    private var execCounter = 0

    override var additionalLaunchArguments: [String] {
        ["-calyx.session.persistentSessionsEnabled", "YES"]
    }

    override func setUp() async throws {
        continueAfterFailure = false

        let homeSuffix = String(UUID().uuidString.prefix(8))
        let sessionSuffix = String(UUID().uuidString.prefix(8))
        homeDir = "/tmp/cxe2e-\(homeSuffix)-h"
        sessionDir = "/tmp/cxe2e-\(sessionSuffix)-s"
        try? FileManager.default.createDirectory(atPath: homeDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(atPath: sessionDir, withIntermediateDirectories: true)

        launchApp()
    }

    override func tearDown() async throws {
        app?.terminate()
        if let homeDir {
            try? FileManager.default.removeItem(atPath: homeDir)
        }
        if let sessionDir {
            try? FileManager.default.removeItem(atPath: sessionDir)
        }
        try await super.tearDown()
    }

    private func launchApp() {
        app = XCUIApplication()
        app.launchArguments = ["--uitesting", "-AppleLanguages", "(en)"] + additionalLaunchArguments
        app.launchEnvironment["CALYX_UITEST_SESSION_DIR"] = sessionDir
        app.launchEnvironment["HOME"] = homeDir
        app.launchEnvironment["CALYX_SESSION_BIN"] = CalyxUITestCase.builtSessionBinaryPath
        terminateStaleAppUnderTestInstances()
        app.launch()
    }

    private var ledger: DaemonLedgerReader { DaemonLedgerReader(homeDir: homeDir) }

    private var sidebarTabRowsQuery: XCUIElementQuery {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@ AND NOT identifier ENDSWITH %@", "calyx.sidebar.tab.", ".closeButton"))
    }

    private func sidebarTabRowIdentifiers() -> Set<String> {
        let rows = sidebarTabRowsQuery
        guard rows.count > 0 else { return [] }
        return Set(rows.allElementsBoundByIndex.filter { $0.exists }.map { $0.identifier })
    }

    private func pollSidebarTabRowIdentifiers(timeout: Int, until isDone: (Set<String>) -> Bool) -> Set<String> {
        var ids = sidebarTabRowIdentifiers()
        for _ in 0..<timeout where !isDone(ids) {
            Thread.sleep(forTimeInterval: 1)
            ids = sidebarTabRowIdentifiers()
        }
        return ids
    }

    private func waitUntilFocusedShellIsIdle(_ label: String) {
        let marker = "calyx-idle-\(label)"
        let output = paneExec("echo \(marker)", counter: &execCounter)
        XCTAssertEqual(output, marker, "The \(label) pane's shell never ran a command, so it cannot be at an idle prompt.")
        Thread.sleep(forTimeInterval: 1)
    }

    private func waitForAttachedRunningSession(id: String, context: String) {
        let poll = ledger.poll(
            timeoutAttempts: 15,
            sleepInterval: 2,
            transform: { sessions -> Int in
                guard let session = ledger.session(withID: id, in: sessions), ledger.isRunning(session) else { return 0 }
                return ledger.attachedClients(of: session) ?? 0
            },
            until: { $0 >= 1 }
        )
        XCTAssertGreaterThanOrEqual(
            poll.value, 1,
            "Session \(id) was not Running with an attached client \(context). Last ledger contents: \(poll.raw)"
        )
    }

    private func leaveRestoredPaneUntouchedWhileItSettles() {
        Thread.sleep(forTimeInterval: 3)
    }

    private func assertNoConfirmationDialog(_ failureMeaning: String) {
        let dialog = app.dialogs.firstMatch
        guard dialog.waitForExistence(timeout: 3) else { return }
        let titles = ["Close Terminal?", "Close Tab?", "Close Window?"].filter { dialog.staticTexts[$0].exists }
        XCTFail("\(failureMeaning) Dialog titles seen: \(titles)")
    }

    func test_idleSessionPane_freshAndRestored_closeWithoutConfirmation() {
        XCTAssertTrue(waitFor(app.windows.firstMatch, timeout: 10), "App window did not appear after launch.")

        let initialPoll = ledger.poll(
            timeoutAttempts: 15,
            sleepInterval: 2,
            transform: { sessions in
                sessions.filter { ledger.isRunning($0) && (ledger.attachedClients(of: $0) ?? 0) >= 1 }
                    .compactMap { ledger.id(of: $0) }
            },
            until: { !$0.isEmpty }
        )
        guard initialPoll.value.count == 1, let initialSessionID = initialPoll.value.first else {
            XCTFail("Expected exactly one Running, attached session for the initial pane. Last ledger contents: \(initialPoll.raw)")
            return
        }

        let initialRowIDs = pollSidebarTabRowIdentifiers(timeout: 10) { $0.count == 1 }
        XCTAssertEqual(initialRowIDs.count, 1, "Expected exactly one sidebar tab row after launch, got \(initialRowIDs).")

        app.typeKey("t", modifierFlags: .command)
        let twoRowIDs = pollSidebarTabRowIdentifiers(timeout: 10) { $0.count == 2 }
        XCTAssertEqual(twoRowIDs.count, 2, "Cmd+T did not open a second tab.")
        waitUntilFocusedShellIsIdle("fresh")

        app.typeKey("w", modifierFlags: [.command, .option])
        assertNoConfirmationDialog("Closing an idle FRESH session tab prompted for confirmation: the shell-integration prompt mark is not seen through the calyx-session attach client.")
        let afterFreshClose = pollSidebarTabRowIdentifiers(timeout: 5) { $0 == initialRowIDs }
        XCTAssertEqual(afterFreshClose, initialRowIDs, "The idle fresh session tab did not close on Cmd+Opt+W.")

        waitUntilFocusedShellIsIdle("initial")

        menuAction("Calyx", item: "Quit Calyx")
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10), "App did not fully terminate within 10s of quitting via the menu.")
        launchApp()
        XCTAssertTrue(waitFor(app.windows.firstMatch, timeout: 10), "App window did not reappear after relaunch.")

        waitForAttachedRunningSession(id: initialSessionID, context: "within ~30s of relaunch: the restored pane never reattached")

        let restoredRowIDs = pollSidebarTabRowIdentifiers(timeout: 10) { $0.count == 1 }
        guard restoredRowIDs.count == 1, let restoredRowID = restoredRowIDs.first else {
            XCTFail("Expected exactly one restored sidebar tab row after relaunch, got \(restoredRowIDs).")
            return
        }

        leaveRestoredPaneUntouchedWhileItSettles()

        app.typeKey("t", modifierFlags: .command)
        let restoredPlusNew = pollSidebarTabRowIdentifiers(timeout: 10) { $0.count == 2 }
        XCTAssertEqual(restoredPlusNew.count, 2, "Cmd+T did not open a second tab after relaunch.")
        let newRowIDs = restoredPlusNew.subtracting([restoredRowID])
        waitUntilFocusedShellIsIdle("second")

        sidebarTabRowsQuery.matching(identifier: restoredRowID).firstMatch.click()
        Thread.sleep(forTimeInterval: 1)

        app.typeKey("w", modifierFlags: [.command, .option])
        assertNoConfirmationDialog("Idle RESTORED session pane prompted for confirmation: the prompt mark was lost across reattach/replay.")
        let afterRestoredClose = pollSidebarTabRowIdentifiers(timeout: 5) { $0 == newRowIDs }
        XCTAssertEqual(afterRestoredClose, newRowIDs, "The idle restored session tab did not close on Cmd+Opt+W (remaining rows: \(afterRestoredClose)).")
    }
}
