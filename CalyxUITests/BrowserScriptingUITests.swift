import XCTest

final class BrowserScriptingUITests: CalyxUITestCase {

    private static let fixtureHost = "127.0.0.1"
    private static let fixtureTitle = "Calyx Fixture Page"
    private static let fixtureHeading = "Calyx Fixture Heading"
    private static let fixtureNextPage = "fixture-next.html"
    private static let fixtureFormPage = "fixture-form.html"

    private var cmdCounter = 0
    private let runID = UUID().uuidString

    private func paletteRun(_ query: String, buttonTitle: String = "OK") {
        openCommandPaletteViaMenu()
        let sf = app.descendants(matching: .any)
            .matching(identifier: "calyx.commandPalette.searchField").firstMatch
        XCTAssertTrue(waitFor(sf), "palette search field not found")
        sf.typeText(query)
        Thread.sleep(forTimeInterval: 0.5)
        sf.typeKey(.enter, modifierFlags: [])
        let dlg = app.dialogs.firstMatch
        if dlg.waitForExistence(timeout: 5) {
            dlg.buttons[buttonTitle].click()
        }
        Thread.sleep(forTimeInterval: 0.5)
    }

    /// Types a command into the terminal, run it, read output from file. The command itself is
    /// written to a script file under the runner's own sandboxed container tmp (`/tmp` itself is
    /// not writable by the sandboxed test runner) and only `sh <scriptPath>` followed by Return is
    /// typed into the pane, directly via `app.typeText` (not `typeIntoPane` -- see
    /// `PaneCLIExec.swift` for why: `typeIntoPane`'s layout-invariance constraint on a typed line
    /// applies to literal command text, not to a script path, which is typed under its own guard
    /// here). `scriptFile` is checked here against `[A-Za-z0-9/._-]` before typing: this guard
    /// exists to catch a character that would require quoting (a space or a shell metacharacter),
    /// since `FileManager.default.temporaryDirectory` is OS-generated and can contain `_`.
    private func terminalExec(_ command: String) -> String {
        cmdCounter += 1
        let outFile = "/tmp/calyx-e2e-\(runID)-\(cmdCounter).txt"
        let scriptFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("calyx-e2e-\(runID)-\(cmdCounter).sh").path
        do {
            try "\(command) > \(outFile) 2>&1\n".write(toFile: scriptFile, atomically: true, encoding: .utf8)
        } catch {
            XCTFail("failed to write pane script \(scriptFile): \(error)")
        }

        let allowedScriptPathCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789/._-")
        guard scriptFile.unicodeScalars.allSatisfy(allowedScriptPathCharacters.contains) else {
            XCTFail("pane script path contains a character requiring quoting: \(scriptFile)")
            return "(no output)"
        }

        Thread.sleep(forTimeInterval: 1)
        app.typeText("sh \(scriptFile)\n")

        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.5)
            if FileManager.default.fileExists(atPath: outFile),
               let content = try? String(contentsOfFile: outFile, encoding: .utf8),
               !content.isEmpty {
                return content.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return (try? String(contentsOfFile: outFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "(no output)"
    }

    private func startFixtureSite() -> String {
        let siteID = UUID().uuidString
        let siteDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("calyx-e2e-site-\(siteID)")
        let serverScript = siteDir.appendingPathComponent("serve.py").path
        let portFile = "/tmp/calyx-e2e-site-\(siteID).port"
        let pidFile = "/tmp/calyx-e2e-site-\(siteID).pid"
        let pages = [
            "index.html": "<!doctype html><html><head><title>\(Self.fixtureTitle)</title></head><body><h1>\(Self.fixtureHeading)</h1><p>Fixture body</p><a href=\"/\(Self.fixtureNextPage)\">Next fixture page</a></body></html>",
            Self.fixtureNextPage: "<!doctype html><html><head><title>Calyx Fixture Next</title></head><body><p>Next</p></body></html>",
            Self.fixtureFormPage: "<!doctype html><html><head><title>Calyx Fixture Form</title></head><body><form><input type=\"text\" name=\"name\"><input type=\"checkbox\" name=\"agree\"></form></body></html>",
            "serve.py": """
            import functools, http.server, sys
            handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=sys.argv[1])
            server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
            print(server.server_address[1], flush=True)
            server.serve_forever()
            """,
        ]
        do {
            try FileManager.default.createDirectory(at: siteDir, withIntermediateDirectories: true)
            for (name, content) in pages {
                try content.write(to: siteDir.appendingPathComponent(name), atomically: true, encoding: .utf8)
            }
        } catch {
            XCTFail("failed to write fixture site \(siteDir.path): \(error)")
        }

        _ = terminalExec(
            "python3 '\(serverScript)' '\(siteDir.path)' > '\(portFile)' 2>/dev/null & echo $! > '\(pidFile)'; echo started"
        )
        addTeardownBlock { [weak self] in
            _ = self?.terminalExec("kill $(cat '\(pidFile)'); rm -f '\(pidFile)' '\(portFile)'; echo stopped")
        }
        let port = waitForPort(inFile: portFile, timeout: 10)
        XCTAssertNotNil(port, "fixture server should write its port to \(portFile)")
        return "http://\(Self.fixtureHost):\(port ?? 0)/index.html"
    }

    private func waitForPort(inFile portFile: String, timeout: TimeInterval) -> Int? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let content = try? String(contentsOfFile: portFile, encoding: .utf8),
               let port = Int(content.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return port
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return nil
    }

    func test_mcpToolsWorkEndToEnd() {
        let fixtureURL = startFixtureSite()

        menuAction("File", item: "New Browser Tab")
        let dlg = app.dialogs.firstMatch
        XCTAssertTrue(dlg.waitForExistence(timeout: 5), "URL dialog missing")
        let tf = dlg.textFields.firstMatch
        if tf.waitForExistence(timeout: 2) {
            tf.click()
            tf.typeKey("a", modifierFlags: .command)
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(fixtureURL, forType: .string)
            tf.typeKey("v", modifierFlags: .command)
        }
        dlg.buttons["Open"].click()

        let toolbar = app.descendants(matching: .any)
            .matching(identifier: "calyx.browser.toolbar").firstMatch
        XCTAssertTrue(waitFor(toolbar, timeout: 15), "browser toolbar missing")
        Thread.sleep(forTimeInterval: 3)

        app.typeKey("1", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 1)

        let list = terminalExec("calyx browser list")
        XCTAssertTrue(list.contains(Self.fixtureHost), "browser list should contain \(Self.fixtureHost), got: \(list)")

        let tabId: String = {
            guard let data = list.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tabs = json["tabs"] as? [[String: Any]],
                  let first = tabs.first,
                  let id = first["id"] as? String else { return "" }
            return id
        }()
        XCTAssertFalse(tabId.isEmpty, "should extract tab_id from list output")

        let getText = terminalExec("calyx browser get-text h1 --tab-id \(tabId)")
        XCTAssertTrue(getText.contains(Self.fixtureHeading), "get-text should contain \(Self.fixtureHeading), got: \(getText)")

        let snap = terminalExec("calyx browser snapshot --tab-id \(tabId)")
        XCTAssertFalse(snap.isEmpty, "snapshot should not be empty")

        let getHTML = terminalExec("calyx browser get-html h1 --tab-id \(tabId)")
        XCTAssertTrue(getHTML.contains("<h1"), "get-html should contain h1 tag, got: \(getHTML.prefix(200))")

        let eval = terminalExec("calyx browser eval \"document.title\" --tab-id \(tabId)")
        XCTAssertTrue(eval.contains(Self.fixtureTitle), "eval should return '\(Self.fixtureTitle)', got: [\(eval)]")

        let click = terminalExec("calyx browser click a --tab-id \(tabId)")
        XCTAssertTrue(click.contains("clicked"), "click should return 'clicked', got: \(click)")

        let nav = terminalExec("calyx browser navigate \(fixtureURL) --tab-id \(tabId)")
        XCTAssertTrue(nav.contains("Navigated"), "navigate should return 'Navigated', got: \(nav)")
        Thread.sleep(forTimeInterval: 3)

        let back = terminalExec("calyx browser back --tab-id \(tabId)")
        XCTAssertTrue(back.contains("back"), "back should return 'back', got: \(back)")

        let forward = terminalExec("calyx browser forward --tab-id \(tabId)")
        XCTAssertTrue(forward.contains("forward"), "forward should return 'forward', got: \(forward)")

        let reload = terminalExec("calyx browser reload --tab-id \(tabId)")
        XCTAssertTrue(reload.contains("Reloaded"), "reload should return 'Reloaded', got: \(reload)")
        Thread.sleep(forTimeInterval: 3)

        let screenshot = terminalExec("calyx browser screenshot --tab-id \(tabId)")
        XCTAssertTrue(screenshot.contains("/tmp/") || screenshot.contains("path"), "screenshot should return file path, got: \(screenshot)")

        let wait = terminalExec("calyx browser wait --selector h1 --tab-id \(tabId)")
        XCTAssertFalse(wait.contains("Error"), "wait should not error, got: \(wait)")

        let formURL = fixtureURL.replacingOccurrences(of: "index.html", with: Self.fixtureFormPage)
        let _ = terminalExec("calyx browser navigate \(formURL) --tab-id \(tabId)")
        Thread.sleep(forTimeInterval: 3)

        let fill = terminalExec("calyx browser fill input --value hello --tab-id \(tabId)")
        XCTAssertTrue(fill.contains("filled"), "fill should return 'filled', got: \(fill)")

        let typeCmd = terminalExec("calyx browser type world --tab-id \(tabId)")
        XCTAssertTrue(typeCmd.contains("typed"), "type should return 'typed', got: \(typeCmd)")

        let press = terminalExec("calyx browser press Tab --tab-id \(tabId)")
        XCTAssertTrue(press.contains("pressed"), "press should return 'pressed', got: \(press)")

        let check = terminalExec("calyx browser check 'input[type=checkbox]' --tab-id \(tabId)")
        XCTAssertTrue(check.contains("checked"), "check should return 'checked', got: \(check)")

        let uncheck = terminalExec("calyx browser uncheck 'input[type=checkbox]' --tab-id \(tabId)")
        XCTAssertTrue(uncheck.contains("unchecked"), "uncheck should return 'unchecked', got: \(uncheck)")

        let open = terminalExec("calyx browser open \(fixtureURL)")
        XCTAssertTrue(open.contains("tab_id"), "open should return tab_id, got: \(open)")
    }

    func test_newBrowserCommands() {
        let fixtureURL = startFixtureSite()
        menuAction("File", item: "New Browser Tab")
        let dlg = app.dialogs.firstMatch
        XCTAssertTrue(dlg.waitForExistence(timeout: 5), "URL dialog missing")
        let tf = dlg.textFields.firstMatch
        if tf.waitForExistence(timeout: 2) {
            tf.click()
            tf.typeKey("a", modifierFlags: .command)
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(fixtureURL, forType: .string)
            tf.typeKey("v", modifierFlags: .command)
        }
        dlg.buttons["Open"].click()

        let toolbar = app.descendants(matching: .any)
            .matching(identifier: "calyx.browser.toolbar").firstMatch
        XCTAssertTrue(waitFor(toolbar, timeout: 15), "browser toolbar missing")
        Thread.sleep(forTimeInterval: 3)

        app.typeKey("1", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 1)

        let list = terminalExec("calyx browser list")
        XCTAssertTrue(list.contains(Self.fixtureHost), "browser list should contain \(Self.fixtureHost), got: \(list)")
        let tabId: String = {
            guard let data = list.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tabs = json["tabs"] as? [[String: Any]],
                  let first = tabs.first,
                  let id = first["id"] as? String else { return "" }
            return id
        }()
        XCTAssertFalse(tabId.isEmpty, "should extract tab_id")

        let inject = terminalExec("calyx browser eval \"document.body.innerHTML += '<input id=\\\"test-input\\\" name=\\\"email\\\" placeholder=\\\"Enter email\\\" value=\\\"hello\\\"><a href=\\\"https://test.com\\\" id=\\\"test-link\\\">Test Link</a><div id=\\\"hidden-el\\\" style=\\\"display:none\\\">hidden</div><div id=\\\"scrollbox\\\" style=\\\"height:100px;overflow:scroll\\\"><div style=\\\"height:1000px\\\">tall</div></div>'\" --tab-id \(tabId)")
        XCTAssertFalse(inject.contains("Error"), "inject should not error, got: \(inject)")
        Thread.sleep(forTimeInterval: 1)

        let attr1 = terminalExec("calyx browser get-attribute '#test-link' href --tab-id \(tabId)")
        XCTAssertTrue(attr1.contains("test.com"), "get-attribute href should contain test.com, got: \(attr1)")

        let attr2 = terminalExec("calyx browser get-attribute '#test-input' name --tab-id \(tabId)")
        XCTAssertTrue(attr2.contains("email"), "get-attribute name should contain email, got: \(attr2)")

        let links = terminalExec("calyx browser get-links --tab-id \(tabId)")
        XCTAssertTrue(links.contains("test.com"), "get-links should contain test.com, got: \(links.prefix(300))")
        XCTAssertTrue(links.contains(Self.fixtureNextPage), "get-links should contain \(Self.fixtureNextPage), got: \(links.prefix(300))")

        let inputs = terminalExec("calyx browser get-inputs --tab-id \(tabId)")
        XCTAssertTrue(inputs.contains("test-input"), "get-inputs should contain test-input, got: \(inputs.prefix(300))")
        XCTAssertTrue(inputs.contains("email"), "get-inputs should contain email, got: \(inputs.prefix(300))")

        let vis1 = terminalExec("calyx browser is-visible h1 --tab-id \(tabId)")
        XCTAssertTrue(vis1.contains("true"), "is-visible h1 should be true, got: \(vis1)")

        let vis2 = terminalExec("calyx browser is-visible '#hidden-el' --tab-id \(tabId)")
        XCTAssertTrue(vis2.contains("false"), "is-visible hidden-el should be false, got: \(vis2)")

        let vis3 = terminalExec("calyx browser is-visible '#nonexistent' --tab-id \(tabId)")
        XCTAssertTrue(vis3.contains("false"), "is-visible nonexistent should be false, got: \(vis3)")

        let hover = terminalExec("calyx browser hover '#test-link' --tab-id \(tabId)")
        XCTAssertTrue(hover.contains("hovered"), "hover should return hovered, got: \(hover)")

        let scroll1 = terminalExec("calyx browser scroll down --tab-id \(tabId)")
        XCTAssertTrue(scroll1.contains("scrolled"), "scroll down should contain scrolled, got: \(scroll1)")
        XCTAssertTrue(scroll1.contains("window"), "scroll down should target window, got: \(scroll1)")

        let scroll2 = terminalExec("calyx browser scroll up --amount 100 --tab-id \(tabId)")
        XCTAssertTrue(scroll2.contains("scrolled"), "scroll up should contain scrolled, got: \(scroll2)")
    }

}
