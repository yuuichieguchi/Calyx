import AppKit
import XCTest

final class ClipboardAndLinkConfirmationE2ETests: CalyxUITestCase {

    private static let pasteTitle = "Warning: Potentially Unsafe Paste"
    private static let pasteDescription = "The terminal is requesting to paste the following content. This may be dangerous if the content contains commands that could be executed."
    private static let readTitle = "Authorize Clipboard Access"
    private static let readDescription = "An application in the terminal is requesting to read your clipboard contents."
    private static let linkConfirmTitle = "Open a Link Printed in the Terminal?"
    private static let linkBlockTitle = "Calyx Did Not Open This Link"
    private static let linkBlockUnsafeFileMessage = "Opening the local item this link points to could run code."

    private static let pasteLines = (1...12).map { "CALYXPASTELINE\($0)X" }
    private static var pasteText: String { pasteLines.joined(separator: "\n") + "\n" }

    func test_multilinePaste_showsConfirmationWithContentsFromFirstLine() {
        let sheet = pasteIntoCatAndAwaitConfirmation()
        assertPasteSheetLayout(sheet)
    }

    func test_multilinePaste_cancel_dismissesAndDeliversNothing() {
        let sheet = pasteIntoCatAndAwaitConfirmation()
        sheet.buttons["Cancel"].click()

        waitForNonExistence(sheet, timeout: 5)
        assertNoSheetAppears(for: 2)

        let value = focusedPaneValue()
        for line in Self.pasteLines {
            XCTAssertFalse(value.contains(line), "cancelled paste reached the terminal: \(line) in \(value.debugDescription)")
        }
    }

    func test_multilinePaste_paste_dismissesAndDeliversText() {
        let sheet = pasteIntoCatAndAwaitConfirmation()
        sheet.buttons["Paste"].click()

        waitForNonExistence(sheet, timeout: 5)
        XCTAssertTrue(
            waitForPaneValue { value in Self.pasteLines.allSatisfy(value.contains) },
            "pasted text never reached the terminal: \(focusedPaneValue().debugDescription)")
        assertNoSheetAppears(for: 2)
    }

    func test_osc52ReadPending_whenPaneExits_closesPaneAndSheet() {
        awaitMainWindow()
        XCTAssertEqual(waitForCount(paneCount, toEqual: 1, timeout: 10), 1)

        app.typeKey("d", modifierFlags: .command)
        XCTAssertEqual(waitForCount(paneCount, toEqual: 2, timeout: 10), 2, "Cmd-D did not split the pane")

        runZshInFocusedPane("printf '\\e]52;c;?\\a'; sleep 3; exit", replacingShell: true)

        let sheet = confirmationSheet(titled: Self.readTitle)
        XCTAssertTrue(waitFor(sheet, timeout: 10), "OSC 52 read confirmation did not appear")

        let start = Date()
        XCTAssertEqual(waitForCount(paneCount, toEqual: 1, timeout: 8), 1, "the exiting pane did not close")
        let remaining = max(0, 5 - Date().timeIntervalSince(start))
        RunLoop.current.run(until: Date().addingTimeInterval(remaining))

        XCTAssertEqual(paneCount(), 1)
        XCTAssertFalse(sheet.exists, "the confirmation outlived its pane")
        XCTAssertEqual(app.sheets.count, 0, "a confirmation sheet remained after the pane closed")
        XCTAssertEqual(app.dialogs.count, 0, "a confirmation dialog remained after the pane closed")
        XCTAssertEqual(app.state, .runningForeground, "the app stopped running")
        XCTAssertTrue(app.windows.firstMatch.exists, "the main window disappeared")
    }

    func test_osc52ReadFromBackgroundTab_waitsUntilTabIsSelected() {
        awaitMainWindow()
        let firstPane = waitForSingleVisiblePane()

        createNewTabViaMenu()
        XCTAssertTrue(waitForTabCount(2, timeout: 10))
        let tabs = orderedTabs()
        XCTAssertEqual(tabs.count, 2)

        tabs[0].click()
        XCTAssertTrue(waitForVisiblePane(firstPane), "first tab did not become selected")

        runZshInFocusedPane("sleep 4; printf '\\e]52;c;?\\a'", replacingShell: false, settle: 0)
        orderedTabs()[1].click()
        let secondPane = waitForSingleVisiblePane(excluding: firstPane)

        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            XCTAssertEqual(app.sheets.count, 0, "a confirmation appeared for a background tab")
            XCTAssertEqual(visiblePaneIdentifiers(), [secondPane], "the selected tab changed on its own")
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }

        orderedTabs()[0].click()
        let sheet = confirmationSheet(titled: Self.readTitle)
        XCTAssertTrue(waitFor(sheet, timeout: 5), "confirmation did not appear after selecting the requesting tab")
        XCTAssertEqual(visiblePaneIdentifiers(), [firstPane])
        sheet.buttons["Deny"].click()
        waitForNonExistence(sheet, timeout: 5)
    }

    func test_osc52Read_deny_repliesWithEmptyPayload() {
        let sheet = startOSC52ReadProbe()
        XCTAssertTrue(staticText(in: sheet, Self.readDescription).exists)
        XCTAssertTrue(sheet.buttons["Allow"].exists)
        assertSheetLayout(sheet, primary: "Allow", secondary: "Deny")
        sheet.buttons["Deny"].click()

        waitForNonExistence(sheet, timeout: 5)
        let expected = "GOT:$'\\C-[]52;c;\\C-['"
        XCTAssertTrue(
            waitForPaneValue { $0.components(separatedBy: "\n").contains(expected) },
            "expected the line \(expected): \(focusedPaneValue().debugDescription)")
    }

    func test_osc52Read_allow_repliesWithBase64OfClipboard() {
        let sheet = startOSC52ReadProbe()
        sheet.buttons["Allow"].click()

        waitForNonExistence(sheet, timeout: 5)
        let expected = "GOT:$'\\C-[]52;c;" + Data(Self.osc52Clipboard.utf8).base64EncodedString() + "\\C-['"
        XCTAssertTrue(
            waitForPaneValue { $0.components(separatedBy: "\n").contains(expected) },
            "expected the line \(expected): \(focusedPaneValue().debugDescription)")
    }

    func test_osc8CustomSchemeLink_confirms_andEscapeOpensNothing() {
        let url = URL(string: "vscode://x")!
        let handlerBundleID = NSWorkspace.shared.urlForApplication(toOpen: url)
            .flatMap { Bundle(url: $0)?.bundleIdentifier }
        let handlerWasRunning = handlerBundleID.map { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty } ?? false

        let sheet = clickPrintedLink("vscode://x", expectingTitle: Self.linkConfirmTitle)
        XCTAssertTrue(sheet.buttons["Cancel"].exists)
        XCTAssertTrue(sheet.buttons["Open"].exists)
        XCTAssertEqual(sheet.textViews.firstMatch.value as? String, "vscode://x")
        assertSheetLayout(sheet, primary: "Cancel", secondary: "Open")

        app.typeKey(.escape, modifierFlags: [])
        waitForNonExistence(sheet, timeout: 5)

        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            XCTAssertEqual(app.sheets.count, 0)
            if let handlerBundleID, !handlerWasRunning {
                XCTAssertTrue(
                    NSRunningApplication.runningApplications(withBundleIdentifier: handlerBundleID).isEmpty,
                    "\(handlerBundleID) was launched although the link was cancelled")
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertEqual(app.state, .runningForeground)
    }

    func test_osc8ExecutableFileLink_isBlocked() {
        let sheet = clickPrintedLink("file:///bin/ls", expectingTitle: Self.linkBlockTitle)
        XCTAssertTrue(staticText(in: sheet, Self.linkBlockUnsafeFileMessage).exists, "block reason was not the unsafe-file message")
        XCTAssertTrue(sheet.buttons["OK"].exists)
        XCTAssertTrue(sheet.buttons["Copy Link"].exists)
        XCTAssertFalse(sheet.buttons["Open"].exists)
        XCTAssertEqual(sheet.textViews.firstMatch.value as? String, "/bin/ls")

        sheet.buttons["OK"].click()
        waitForNonExistence(sheet, timeout: 5)
    }

    private static let osc52Clipboard = "CalyxOSC52Probe"

    private func startOSC52ReadProbe() -> XCUIElement {
        awaitMainWindow()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(Self.osc52Clipboard, forType: .string)

        runZshInFocusedPane(
            "printf '\\e]52;c;?\\a'; read -rs -d '\\' r; print -r -- \"GOT:${(q+)r}\"",
            replacingShell: false)

        let sheet = confirmationSheet(titled: Self.readTitle)
        XCTAssertTrue(waitFor(sheet, timeout: 10), "OSC 52 read confirmation did not appear")
        return sheet
    }

    private func pasteIntoCatAndAwaitConfirmation() -> XCUIElement {
        awaitMainWindow()
        runZshInFocusedPane("print -r -- CATREADY; cat", replacingShell: false)
        XCTAssertTrue(
            waitForPaneValue { $0.components(separatedBy: "\n").contains("CATREADY") },
            "cat did not start in the pane")

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(Self.pasteText, forType: .string)
        app.typeKey("v", modifierFlags: .command)

        let sheet = confirmationSheet(titled: Self.pasteTitle)
        XCTAssertTrue(waitFor(sheet, timeout: 10), "paste confirmation did not appear")
        return sheet
    }

    private func assertPasteSheetLayout(_ sheet: XCUIElement) {
        XCTAssertTrue(staticText(in: sheet, Self.pasteTitle).exists)
        XCTAssertTrue(staticText(in: sheet, Self.pasteDescription).exists)
        XCTAssertTrue(sheet.buttons["Paste"].exists)
        XCTAssertTrue(sheet.buttons["Cancel"].exists)
        XCTAssertEqual(sheet.buttons.matching(NSPredicate(format: "title IN %@", ["Paste", "Cancel"])).count, 2)

        let contents = sheet.textViews.firstMatch
        XCTAssertTrue(contents.exists, "contents box missing")
        XCTAssertEqual(contents.value as? String, Self.pasteText)

        let scroller = sheet.scrollViews.firstMatch
        XCTAssertTrue(scroller.exists, "contents scroll view missing")
        XCTAssertLessThan(scroller.frame.height, contents.frame.height, "contents must overflow the box for the scroll check to mean anything")
        assertSheetLayout(sheet, primary: "Paste", secondary: "Cancel")
    }

    private static let sameRowTolerance: CGFloat = 2
    private static let minContentsSideInset: CGFloat = 12
    private static let maxTextToContentsGap: CGFloat = 40
    private static let firstLineTolerance: CGFloat = 3

    private func assertSheetLayout(_ sheet: XCUIElement, primary: String, secondary: String) {
        let sheetFrame = sheet.frame
        let primaryFrame = sheet.buttons[primary].frame
        let secondaryFrame = sheet.buttons[secondary].frame
        let layout = "sheet \(sheetFrame), \(primary) \(primaryFrame), \(secondary) \(secondaryFrame)"

        XCTAssertGreaterThan(
            primaryFrame.minX, secondaryFrame.maxX - 1,
            "\(primary) is not to the right of \(secondary): \(layout)")
        XCTAssertEqual(
            primaryFrame.minY, secondaryFrame.minY, accuracy: Self.sameRowTolerance,
            "\(primary) and \(secondary) are not on the same row: \(layout)")

        let scroller = sheet.scrollViews.firstMatch
        XCTAssertTrue(scroller.exists, "contents scroll view missing")
        let box = scroller.frame
        XCTAssertGreaterThanOrEqual(
            box.minX - sheetFrame.minX, Self.minContentsSideInset,
            "contents box touches the left edge: sheet \(sheetFrame), box \(box)")
        XCTAssertGreaterThanOrEqual(
            sheetFrame.maxX - box.maxX, Self.minContentsSideInset,
            "contents box touches the right edge: sheet \(sheetFrame), box \(box)")
        XCTAssertTrue(sheetFrame.contains(box), "contents box is not inside the sheet: sheet \(sheetFrame), box \(box)")

        let textBottoms = sheet.staticTexts.allElementsBoundByIndex
            .map(\.frame)
            .filter { !$0.isEmpty && $0.maxY <= box.minY + 1 }
            .map(\.maxY)
        if let textBottom = textBottoms.max() {
            XCTAssertLessThanOrEqual(
                box.minY - textBottom, Self.maxTextToContentsGap,
                "gap below the text is too large: text bottom \(textBottom), box \(box)")
        } else {
            XCTFail("no text above the contents box: box \(box)")
        }

        let contents = sheet.textViews.firstMatch
        XCTAssertTrue(contents.exists, "contents text missing")
        XCTAssertEqual(
            contents.frame.minY, box.minY, accuracy: Self.firstLineTolerance,
            "contents box is not scrolled to the first line: contents \(contents.frame), box \(box)")
    }

    private func clickPrintedLink(_ target: String, expectingTitle title: String) -> XCUIElement {
        awaitMainWindow()
        let label = String(repeating: "LINK", count: 80)
        runZshInFocusedPane(
            "printf '\\e[H\\e[2J'; repeat 200 printf '\\e]8;;\(target)\\e\\\\\(label)\\e]8;;\\e\\\\\\n'; cat",
            replacingShell: false)
        XCTAssertTrue(waitForPaneValue { $0.contains("LINKLINKLINK") }, "link text was not printed")

        let pane = focusedPane()
        let center = pane.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.hover()
        XCUIElement.perform(withKeyModifiers: .command) {
            center.click()
        }

        let sheet = confirmationSheet(titled: title)
        XCTAssertTrue(waitFor(sheet, timeout: 10), "\(title) did not appear for \(target)")
        return sheet
    }

    private func confirmationSheet(titled title: String) -> XCUIElement {
        app.sheets.containing(Self.labelOrValue(title)).firstMatch
    }

    private static func labelOrValue(_ text: String) -> NSPredicate {
        NSPredicate(format: "label == %@ OR value == %@", text, text)
    }

    private func staticText(in sheet: XCUIElement, _ text: String) -> XCUIElement {
        sheet.staticTexts.matching(Self.labelOrValue(text)).firstMatch
    }

    private func assertNoSheetAppears(for seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            XCTAssertEqual(app.sheets.count, 0, "a confirmation sheet reappeared")
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
    }

    private func awaitMainWindow() {
        XCTAssertTrue(waitFor(app.windows.firstMatch, timeout: 10), "main window did not appear")
        XCTAssertTrue(waitFor(focusedPane(), timeout: 10), "terminal pane did not appear")
    }

    private func panesQuery() -> XCUIElementQuery {
        app.textViews.matching(NSPredicate(format: "identifier BEGINSWITH %@", "calyx.terminal.pane."))
    }

    private func paneCount() -> Int {
        panesQuery().count
    }

    private func focusedPane() -> XCUIElement {
        let focused = panesQuery().matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
        return focused.exists ? focused : panesQuery().firstMatch
    }

    private func focusedPaneValue() -> String {
        (focusedPane().value as? String) ?? ""
    }

    private func visiblePaneIdentifiers() -> Set<String> {
        Set(panesQuery().allElementsBoundByIndex.map(\.identifier))
    }

    private func waitForSingleVisiblePane(excluding excluded: String? = nil) -> String {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            let ids = visiblePaneIdentifiers()
            if ids.count == 1, let id = ids.first, id != excluded { return id }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTFail("expected exactly one visible pane other than \(excluded ?? "none"), got \(visiblePaneIdentifiers())")
        return ""
    }

    private func waitForVisiblePane(_ id: String) -> Bool {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if visiblePaneIdentifiers() == [id] { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return false
    }

    private func orderedTabs() -> [XCUIElement] {
        tabBarTabsQuery().allElementsBoundByIndex.sorted { $0.frame.minX < $1.frame.minX }
    }

    private func waitForPaneValue(timeout: TimeInterval = 10, _ satisfied: (String) -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if satisfied(focusedPaneValue()) { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return satisfied(focusedPaneValue())
    }

    private func runZshInFocusedPane(_ body: String, replacingShell: Bool, settle: TimeInterval = 1) {
        let scriptPath = FileManager.default.temporaryDirectory
            .appendingPathComponent("calyx-e2e-\(ProcessInfo.processInfo.processIdentifier)-confirm-\(UUID().uuidString).zsh")
            .path
        do {
            try "\(body)\n".write(toFile: scriptPath, atomically: true, encoding: .utf8)
        } catch {
            XCTFail("failed to write pane script \(scriptPath): \(error)")
            return
        }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789/._-")
        guard scriptPath.unicodeScalars.allSatisfy(allowed.contains) else {
            XCTFail("pane script path contains a character requiring quoting: \(scriptPath)")
            return
        }
        if settle > 0 {
            RunLoop.current.run(until: Date().addingTimeInterval(settle))
        }
        app.typeText("\(replacingShell ? "exec zsh" : "zsh") \(scriptPath)\n")
    }
}
