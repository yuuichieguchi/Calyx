import XCTest
import AppKit
import GhosttyKit
@testable import Calyx

final class OpenURLRoutingTests: XCTestCase {
    func test_osc8_isClassifiedRaw() {
        XCTAssertEqual(OpenURLRouting.route(kind: GHOSTTY_ACTION_OPEN_URL_KIND_OSC8, string: "https://example.com"), .untrusted("https://example.com"))
        XCTAssertEqual(OpenURLRouting.route(kind: GHOSTTY_ACTION_OPEN_URL_KIND_OSC8, string: "~/notes.txt"), .untrusted("~/notes.txt"))
        XCTAssertEqual(OpenURLRouting.route(kind: GHOSTTY_ACTION_OPEN_URL_KIND_OSC8, string: "/tmp/a b.txt"), .untrusted("/tmp/a b.txt"))
    }

    func test_unknownWithAScheme_isClassifiedRaw() {
        XCTAssertEqual(
            OpenURLRouting.route(kind: GHOSTTY_ACTION_OPEN_URL_KIND_UNKNOWN, string: "vscode://file/tmp/x.swift"),
            .untrusted("vscode://file/tmp/x.swift"))
    }

    func test_unknownWithUnsafeCharacters_isClassifiedRaw() {
        XCTAssertEqual(
            OpenURLRouting.route(kind: GHOSTTY_ACTION_OPEN_URL_KIND_UNKNOWN, string: "/tmp/a\u{202E}b.txt"),
            .untrusted("/tmp/a\u{202E}b.txt"))
    }

    func test_unknownAbsolutePath_becomesAFileURL() {
        XCTAssertEqual(
            OpenURLRouting.route(kind: GHOSTTY_ACTION_OPEN_URL_KIND_UNKNOWN, string: "/tmp/calyx missing.txt"),
            .untrusted("file:///tmp/calyx%20missing.txt"))
    }

    func test_unknownTildePath_isExpandedToTheHomeDirectory() {
        let name = "calyx-missing-\(UUID().uuidString).txt"
        let expected = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(name).absoluteString

        XCTAssertEqual(
            OpenURLRouting.route(kind: GHOSTTY_ACTION_OPEN_URL_KIND_UNKNOWN, string: "~/\(name)"),
            .untrusted(expected))
    }

    func test_unrecognisedKind_isRoutedLikeUnknown() {
        for raw: UInt32 in [4, 0xFFFF_FFFF] {
            let kind = ghostty_action_open_url_kind_e(rawValue: raw)
            XCTAssertEqual(OpenURLRouting.route(kind: kind, string: "vscode://x"), .untrusted("vscode://x"), "raw \(raw)")
            XCTAssertEqual(
                OpenURLRouting.route(kind: kind, string: "/tmp/calyx missing.txt"),
                .untrusted("file:///tmp/calyx%20missing.txt"), "raw \(raw)")
            let name = "calyx-missing-\(UUID().uuidString).txt"
            XCTAssertEqual(
                OpenURLRouting.route(kind: kind, string: "~/\(name)"),
                .untrusted(URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(name).absoluteString), "raw \(raw)")
        }
    }

    func test_text_opensInTheTextEditor() {
        XCTAssertEqual(
            OpenURLRouting.route(kind: GHOSTTY_ACTION_OPEN_URL_KIND_TEXT, string: "/tmp/config.txt"),
            .textEditor(URL(fileURLWithPath: "/tmp/config.txt")))
        XCTAssertEqual(
            OpenURLRouting.route(kind: GHOSTTY_ACTION_OPEN_URL_KIND_TEXT, string: "file:///tmp/config.txt"),
            .textEditor(URL(string: "file:///tmp/config.txt")!))
    }

    func test_html_opensDirectly() {
        XCTAssertEqual(
            OpenURLRouting.route(kind: GHOSTTY_ACTION_OPEN_URL_KIND_HTML, string: "https://example.com/a.html"),
            .open(URL(string: "https://example.com/a.html")!))
        XCTAssertEqual(
            OpenURLRouting.route(kind: GHOSTTY_ACTION_OPEN_URL_KIND_HTML, string: "/tmp/a.html"),
            .open(URL(fileURLWithPath: "/tmp/a.html")))
    }
}

@MainActor
final class UntrustedURLOpenerTests: XCTestCase {
    enum Effect: Equatable {
        case open(URL)
        case confirm(URL, String)
        case block(UntrustedURL.DenialReason, String)
    }

    final class RecordingEffects: UntrustedURLEffects {
        var effects: [Effect] = []
        func open(_ url: URL) { effects.append(.open(url)) }
        func presentConfirmation(for url: URL, displayString: String) { effects.append(.confirm(url, displayString)) }
        func presentBlock(reason: UntrustedURL.DenialReason, displayString: String) { effects.append(.block(reason, displayString)) }
    }

    func test_allowedTarget_opensDirectly_andIsHandled() {
        let recorder = RecordingEffects()

        XCTAssertTrue(UntrustedURLOpener.open("https://example.com", effects: recorder))
        XCTAssertEqual(recorder.effects, [.open(URL(string: "https://example.com")!)])
    }

    func test_customScheme_asksFirst_andIsHandled() {
        let recorder = RecordingEffects()

        XCTAssertTrue(UntrustedURLOpener.open("vscode://file/tmp/x", effects: recorder))
        XCTAssertEqual(recorder.effects, [.confirm(URL(string: "vscode://file/tmp/x")!, "vscode://file/tmp/x")])
    }

    func test_deniedTarget_isBlocked_neverOpened_andIsHandled() {
        let recorder = RecordingEffects()

        XCTAssertTrue(UntrustedURLOpener.open("/tmp/payload", effects: recorder))
        XCTAssertEqual(recorder.effects, [.block(.malformedURL, "/tmp/payload")])
    }

    func test_unsafeCharacters_areBlockedWithTheEscapedDisplay() {
        let recorder = RecordingEffects()

        XCTAssertTrue(UntrustedURLOpener.open("https://example.com/a\u{202E}b", effects: recorder))
        XCTAssertEqual(recorder.effects, [.block(.unsafeCharacters, "https://example.com/a\\u{202E}b")])
    }
}

@MainActor
final class UntrustedURLAlertSpecTests: XCTestCase {
    func test_confirmationSpec_namesTheHandler_andDefaultsToCancel() {
        XCTAssertEqual(UntrustedURLAlert.confirmationSpec(handlerName: "Visual Studio Code"), UntrustedURLAlertSpec(
            title: "Open a Link Printed in the Terminal?",
            informativeText: "Calyx will hand this link to \u{201c}Visual Studio Code\u{201d}. Go ahead only if you know where it leads and trust it.",
            buttons: ["Cancel", "Open"],
            defaultButtonIndex: 0))
    }

    func test_confirmationSpec_withoutAHandler_namesTheDefaultApplication() {
        XCTAssertEqual(
            UntrustedURLAlert.confirmationSpec(handlerName: nil).informativeText,
            "Calyx will hand this link to your default app for this kind of link. Go ahead only if you know where it leads and trust it.")
    }

    func test_blockSpec_isBrandedCalyx_explainsTheReason_andDefaultsToOK() {
        XCTAssertEqual(UntrustedURLAlert.blockSpec(reason: .unsafeFile), UntrustedURLAlertSpec(
            title: "Calyx Did Not Open This Link",
            informativeText: UntrustedURL.DenialReason.unsafeFile.message,
            buttons: ["OK", "Copy Link"],
            defaultButtonIndex: 0))
    }

    func test_confirmation_opensOnlyOnTheSecondButton() {
        let url = URL(string: "vscode://file/tmp/x")!
        var opened: [URL] = []

        UntrustedURLAlert.handleConfirmationResponse(.alertFirstButtonReturn, url: url) { opened.append($0) }
        UntrustedURLAlert.handleConfirmationResponse(.abort, url: url) { opened.append($0) }
        XCTAssertEqual(opened, [])

        UntrustedURLAlert.handleConfirmationResponse(.alertSecondButtonReturn, url: url) { opened.append($0) }
        XCTAssertEqual(opened, [url])
    }

    func test_block_copyLinkCopiesTheDisplayString_okCopiesNothing() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()

        UntrustedURLAlert.handleBlockResponse(.alertFirstButtonReturn, displayString: "/tmp/payload", pasteboard: pasteboard)
        XCTAssertNil(pasteboard.string(forType: .string))

        UntrustedURLAlert.handleBlockResponse(.alertSecondButtonReturn, displayString: "/tmp/payload", pasteboard: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "/tmp/payload")
    }
}

@MainActor
final class UntrustedURLAlertKeyTests: XCTestCase {
    private static let escapeKeyCode: UInt16 = 53
    private static let returnKeyCode: UInt16 = 36

    private final class ClickRecorder: NSObject {
        var clicked: [String] = []
        @objc func record(_ sender: NSButton) { clicked.append(sender.title) }
    }

    private func confirmationAlert() -> NSAlert {
        UntrustedURLAlert.makeAlert(
            from: UntrustedURLAlert.confirmationSpec(handlerName: "Example"), showing: "x-example://payload")
    }

    private func blockAlert() -> NSAlert {
        UntrustedURLAlert.makeAlert(from: UntrustedURLAlert.blockSpec(reason: .unsafeFile), showing: "/tmp/payload.app")
    }

    private func buttonsClicked(in alert: NSAlert, byPressing characters: String, keyCode: UInt16) -> [String] {
        alert.layout()
        let recorder = ClickRecorder()
        for button in alert.buttons {
            button.target = recorder
            button.action = #selector(ClickRecorder.record(_:))
        }
        let window = alert.window
        XCTAssertFalse(window.isVisible)
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode)!
        window.sendEvent(event)
        XCTAssertFalse(window.isVisible)
        return recorder.clicked
    }

    func test_confirmationAlert_buttonsAreCancelThenOpen_withReturnOnCancelOnly() {
        let alert = confirmationAlert()

        XCTAssertEqual(alert.buttons.map(\.title), ["Cancel", "Open"])
        XCTAssertEqual(alert.buttons[0].keyEquivalent, "\r")
        XCTAssertEqual(alert.buttons[0].keyEquivalentModifierMask, [])
        XCTAssertFalse(["\r", "\u{1b}"].contains(alert.buttons[1].keyEquivalent), "Open must not answer Return or Escape")
    }

    func test_blockAlert_buttonsAreOKThenCopyLink_withReturnOnOKOnly() {
        let alert = blockAlert()

        XCTAssertEqual(alert.buttons.map(\.title), ["OK", "Copy Link"])
        XCTAssertEqual(alert.buttons[0].keyEquivalent, "\r")
        XCTAssertEqual(alert.buttons[0].keyEquivalentModifierMask, [])
        XCTAssertFalse(["\r", "\u{1b}"].contains(alert.buttons[1].keyEquivalent), "Copy Link must not answer Return or Escape")
    }

    func test_confirmationAlert_escapeClicksCancel_withoutShowingTheAlert() {
        XCTAssertEqual(buttonsClicked(in: confirmationAlert(), byPressing: "\u{1b}", keyCode: Self.escapeKeyCode), ["Cancel"])
    }

    func test_confirmationAlert_returnClicksCancel_withoutShowingTheAlert() {
        XCTAssertEqual(buttonsClicked(in: confirmationAlert(), byPressing: "\r", keyCode: Self.returnKeyCode), ["Cancel"])
    }

    func test_blockAlert_escapeClicksOK_withoutShowingTheAlert() {
        XCTAssertEqual(buttonsClicked(in: blockAlert(), byPressing: "\u{1b}", keyCode: Self.escapeKeyCode), ["OK"])
    }

    func test_blockAlert_returnClicksOK_withoutShowingTheAlert() {
        XCTAssertEqual(buttonsClicked(in: blockAlert(), byPressing: "\r", keyCode: Self.returnKeyCode), ["OK"])
    }
}

final class UntrustedURLReasonWordingTests: XCTestCase {
    func test_malformedURLMessage_describesEveryInputMappedToIt() {
        XCTAssertEqual(
            UntrustedURL.DenialReason.malformedURL.message,
            "Calyx did not open this because it is not a complete link it can open.")
    }
}
