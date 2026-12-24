//
//  SurfaceViewIMEModeSwitchTests.swift
//  CalyxTests
//
//  Regression coverage for GitHub issue #63: IME mode-switch keys
//  (e.g. macSKK l, q, Ctrl-J) must not leak into the terminal when
//  interpretKeyEvents changes the active keyboard input source.
//

import AppKit
import Carbon
import GhosttyKit
import XCTest
@testable import Calyx

@MainActor
private final class IMEInterceptingSurfaceView: SurfaceView {
    var onInterpretKeyEvents: ((IMEInterceptingSurfaceView, [NSEvent]) -> Void)?

    override func interpretKeyEvents(_ eventArray: [NSEvent]) {
        onInterpretKeyEvents?(self, eventArray)
    }
}

@MainActor
final class SurfaceViewIMEModeSwitchTests: XCTestCase {

    private struct RecordedKey {
        let keycode: UInt32
        let mods: ghostty_input_mods_e
        let composing: Bool
        let text: String?
    }

    private var originalFree: ((ghostty_surface_t) -> Void)!
    private var originalKey: ((ghostty_surface_t, ghostty_input_key_s) -> Bool)!
    private var originalTranslationMods: ((ghostty_surface_t, ghostty_input_mods_e) -> ghostty_input_mods_e)!
    private var originalPreedit: ((ghostty_surface_t, UnsafePointer<CChar>?, UInt) -> Void)!

    private var recordedKeys: [RecordedKey] = []
    private var recordedPreedits: [String?] = []
    private var surfaceControllers: [GhosttySurfaceController] = []

    override func setUp() async throws {
        try await super.setUp()
        originalFree = GhosttySurfaceController.surfaceFreeFunction
        originalKey = GhosttySurfaceController.surfaceKeyFunction
        originalTranslationMods = GhosttySurfaceController.surfaceKeyTranslationModsFunction
        originalPreedit = GhosttySurfaceController.surfacePreeditFunction

        recordedKeys = []
        recordedPreedits = []

        GhosttySurfaceController.surfaceFreeFunction = { _ in }
        GhosttySurfaceController.surfaceKeyTranslationModsFunction = { _, mods in mods }
        GhosttySurfaceController.surfaceKeyFunction = { _, event in
            MainActor.assumeIsolated {
                let text = event.text.map { String(cString: $0) }
                self.recordedKeys.append(RecordedKey(
                    keycode: event.keycode,
                    mods: event.mods,
                    composing: event.composing,
                    text: text
                ))
            }
            return true
        }
        GhosttySurfaceController.surfacePreeditFunction = { _, ptr, _ in
            MainActor.assumeIsolated {
                let text = ptr.map { String(cString: $0) }
                self.recordedPreedits.append(text)
            }
        }
    }

    override func tearDown() async throws {
        surfaceControllers.forEach { $0.freeSurface() }
        surfaceControllers = []
        GhosttySurfaceController.surfaceFreeFunction = originalFree
        GhosttySurfaceController.surfaceKeyFunction = originalKey
        GhosttySurfaceController.surfaceKeyTranslationModsFunction = originalTranslationMods
        GhosttySurfaceController.surfacePreeditFunction = originalPreedit
        try await super.tearDown()
    }

    private func makeView(initialSourceID: String) -> (IMEInterceptingSurfaceView, () -> String, (String) -> Void) {
        let view = IMEInterceptingSurfaceView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        let controller = GhosttySurfaceController(
            surfaceForTesting: UnsafeMutableRawPointer(bitPattern: 0x2000)!,
            view: view
        )
        view.surfaceController = controller
        surfaceControllers.append(controller)

        var currentSourceID = initialSourceID
        view._inputSourceIDProviderForTesting = { currentSourceID }
        return (view, { currentSourceID }, { currentSourceID = $0 })
    }

    private func keyEvent(
        keyCode: Int,
        characters: String,
        ignoringModifiers: String,
        modifiers: NSEvent.ModifierFlags = []
    ) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 1.0,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: ignoringModifiers,
            isARepeat: false,
            keyCode: UInt16(keyCode)
        )!
    }

    // MARK: - Mode-switch suppression (macSKK: l, q, Ctrl-J)

    func test_keyDown_l_switchingHiraganaToASCII_isSuppressed() {
        let (view, _, setSource) = makeView(initialSourceID: "net.mtgto.inputmethod.macSKK.hiragana")
        view.onInterpretKeyEvents = { _, _ in
            setSource("net.mtgto.inputmethod.macSKK.ascii")
        }

        view.keyDown(with: keyEvent(keyCode: kVK_ANSI_L, characters: "l", ignoringModifiers: "l"))

        XCTAssertTrue(recordedKeys.isEmpty, "l switching Hiragana to ASCII must not leak to the terminal")
    }

    func test_keyDown_q_switchingHiraganaToKatakana_isSuppressed() {
        let (view, _, setSource) = makeView(initialSourceID: "net.mtgto.inputmethod.macSKK.hiragana")
        view.onInterpretKeyEvents = { _, _ in
            setSource("net.mtgto.inputmethod.macSKK.katakana")
        }

        view.keyDown(with: keyEvent(keyCode: kVK_ANSI_Q, characters: "q", ignoringModifiers: "q"))

        XCTAssertTrue(recordedKeys.isEmpty, "q switching Hiragana to Katakana must not leak to the terminal")
    }

    func test_keyDown_ctrlJ_switchingASCIIToHiragana_isSuppressed() {
        let (view, _, setSource) = makeView(initialSourceID: "net.mtgto.inputmethod.macSKK.ascii")
        view.onInterpretKeyEvents = { _, _ in
            setSource("net.mtgto.inputmethod.macSKK.hiragana")
        }
        let ctrlJ = keyEvent(keyCode: kVK_ANSI_J, characters: "\n", ignoringModifiers: "j", modifiers: [.control])

        XCTAssertFalse(view.performKeyEquivalent(with: ctrlJ), "First pass performKeyEquivalent must leave Ctrl-J for keyDown")
        view.keyDown(with: ctrlJ)

        XCTAssertTrue(recordedKeys.isEmpty, "Ctrl-J switching ASCII to Hiragana must not leak to the terminal")
    }

    // MARK: - Normal pass-through when input source does not change

    func test_keyDown_withoutInputSourceChange_forwardsKeysNormally() {
        let (view, _, _) = makeView(initialSourceID: "com.apple.keylayout.ABC")
        view.onInterpretKeyEvents = { _, _ in }

        view.keyDown(with: keyEvent(keyCode: kVK_ANSI_L, characters: "l", ignoringModifiers: "l"))
        view.keyDown(with: keyEvent(keyCode: kVK_ANSI_Q, characters: "q", ignoringModifiers: "q"))
        view.keyDown(with: keyEvent(keyCode: kVK_ANSI_J, characters: "\n", ignoringModifiers: "j", modifiers: [.control]))

        XCTAssertEqual(recordedKeys.count, 3)
        XCTAssertEqual(recordedKeys[0].keycode, UInt32(kVK_ANSI_L))
        XCTAssertEqual(recordedKeys[0].text, "l")
        XCTAssertEqual(recordedKeys[1].keycode, UInt32(kVK_ANSI_Q))
        XCTAssertEqual(recordedKeys[1].text, "q")
        XCTAssertEqual(recordedKeys[2].keycode, UInt32(kVK_ANSI_J))
        XCTAssertEqual(recordedKeys[2].mods.rawValue & GHOSTTY_MODS_CTRL.rawValue, GHOSTTY_MODS_CTRL.rawValue)
    }

    // MARK: - Composing / preedit commit edge cases

    func test_keyDown_l_whileComposing_commitsPreeditAndSuppressesLiteralL() {
        let (view, _, setSource) = makeView(initialSourceID: "net.mtgto.inputmethod.macSKK.hiragana")
        view.setMarkedText("▽あ", selectedRange: NSRange(location: 0, length: 2), replacementRange: NSRange(location: NSNotFound, length: 0))
        recordedPreedits.removeAll()

        view.onInterpretKeyEvents = { target, _ in
            target.insertText("あ", replacementRange: NSRange(location: NSNotFound, length: 0))
            setSource("net.mtgto.inputmethod.macSKK.ascii")
        }

        view.keyDown(with: keyEvent(keyCode: kVK_ANSI_L, characters: "l", ignoringModifiers: "l"))

        XCTAssertEqual(recordedKeys.count, 1)
        XCTAssertEqual(recordedKeys[0].keycode, 0)
        XCTAssertEqual(recordedKeys[0].mods.rawValue, GHOSTTY_MODS_NONE.rawValue)
        XCTAssertEqual(recordedKeys[0].text, "あ")
        XCTAssertFalse(recordedKeys[0].composing)
        XCTAssertTrue(recordedPreedits.contains { $0 == nil }, "Preedit must be cleared after commit")
    }

    func test_keyDown_ctrlJ_whileComposing_commitsTextWithoutCtrlModifier() {
        let (view, _, _) = makeView(initialSourceID: "net.mtgto.inputmethod.macSKK.hiragana")
        view.setMarkedText("▽かんじ", selectedRange: NSRange(location: 0, length: 4), replacementRange: NSRange(location: NSNotFound, length: 0))

        view.onInterpretKeyEvents = { target, _ in
            target.insertText("漢字", replacementRange: NSRange(location: NSNotFound, length: 0))
        }

        view.keyDown(with: keyEvent(keyCode: kVK_ANSI_J, characters: "\n", ignoringModifiers: "j", modifiers: [.control]))

        XCTAssertEqual(recordedKeys.count, 1)
        XCTAssertEqual(recordedKeys[0].keycode, 0)
        XCTAssertEqual(recordedKeys[0].mods.rawValue, GHOSTTY_MODS_NONE.rawValue)
        XCTAssertEqual(recordedKeys[0].text, "漢字")
    }

    func test_shouldSuppressComposingControlInput_matrixAndKeyDownSuppression() {
        let suppressedCases = ["\u{0008}", "\u{000A}", "\u{001F}"]
        for text in suppressedCases {
            XCTAssertTrue(SurfaceView.shouldSuppressComposingControlInput(text, composing: true), "Expected suppress for \(text.debugDescription)")
            XCTAssertFalse(SurfaceView.shouldSuppressComposingControlInput(text, composing: false))
        }
        let allowedCases: [String?] = ["\u{007F}", " ", "l", "", "\u{0009}x", nil]
        for text in allowedCases {
            XCTAssertFalse(SurfaceView.shouldSuppressComposingControlInput(text, composing: true))
        }

        let (view, _, _) = makeView(initialSourceID: "net.mtgto.inputmethod.macSKK.hiragana")
        view.setMarkedText("▽あ", selectedRange: NSRange(location: 0, length: 2), replacementRange: NSRange(location: NSNotFound, length: 0))
        view.onInterpretKeyEvents = { _, _ in }

        view.keyDown(with: keyEvent(keyCode: kVK_ANSI_G, characters: "\u{0007}", ignoringModifiers: "g", modifiers: [.control]))
        view.keyDown(with: keyEvent(keyCode: kVK_ANSI_H, characters: "\u{0008}", ignoringModifiers: "h", modifiers: [.control]))

        XCTAssertTrue(recordedKeys.isEmpty, "Bare C0 control keys during active composition must be suppressed")
    }

    // MARK: - Live Carbon TIS smoke test

    func test_systemKeyboardInputSourceID_returnsNonEmptyStringOnHost() {
        let sourceID = SurfaceView.systemKeyboardInputSourceID()
        XCTAssertNotNil(sourceID)
        XCTAssertFalse(sourceID?.isEmpty ?? true)
    }
}
