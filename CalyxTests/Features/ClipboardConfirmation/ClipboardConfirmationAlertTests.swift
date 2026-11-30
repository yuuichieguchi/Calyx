import XCTest
import AppKit
@testable import Calyx

@MainActor
final class ClipboardConfirmationAlertTests: XCTestCase {
    private static let escapeKeyCode: UInt16 = 53
    private static let returnKeyCode: UInt16 = 36

    private var actions: [ClipboardConfirmationAction] = []

    override func setUp() {
        super.setUp()
        actions = []
    }

    private func makeAlert(
        _ kind: ClipboardRequest = .paste,
        contents: String = "echo hi\n",
        canRemember: Bool = false,
        previewImage: NSImage? = nil
    ) -> NSAlert {
        ClipboardConfirmationAlert.makeAlert(
            kind: kind, contents: contents, canRemember: canRemember, previewImage: previewImage
        ) { [unowned self] action in
            self.actions.append(action)
        }
    }

    private func subviews<T: NSView>(of type: T.Type, in view: NSView?) -> [T] {
        guard let view else { return [] }
        return ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { subviews(of: type, in: $0) }
    }

    private func textView(in alert: NSAlert) throws -> NSTextView {
        try XCTUnwrap(subviews(of: NSTextView.self, in: alert.accessoryView).first)
    }

    private func press(_ characters: String, keyCode: UInt16, in alert: NSAlert, focusingText: Bool) throws {
        alert.layout()
        let window = alert.window
        if focusingText {
            XCTAssertTrue(window.makeFirstResponder(try textView(in: alert)))
        }
        XCTAssertFalse(window.isVisible)
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
        window.sendEvent(event)
        XCTAssertFalse(window.isVisible)
    }

    func test_alert_isAWarningTitledByTheKind_withTheDescriptionAsInformativeText() {
        for kind in [ClipboardRequest.paste, .osc52Read, .osc52Write, .kittyRead, .kittyWrite] {
            let alert = makeAlert(kind)

            XCTAssertEqual(alert.alertStyle, .warning, "\(kind)")
            XCTAssertEqual(alert.messageText, kind.windowTitle, "\(kind)")
            XCTAssertEqual(alert.informativeText, kind.descriptionText, "\(kind)")
        }
    }

    func test_buttons_areConfirmThenCancel_withReturnOnConfirmAndEscapeOnCancel() {
        for kind in [ClipboardRequest.paste, .osc52Read, .osc52Write, .kittyRead, .kittyWrite] {
            let alert = makeAlert(kind)

            XCTAssertEqual(alert.buttons.map(\.title), [kind.confirmButtonTitle, kind.cancelButtonTitle], "\(kind)")
            XCTAssertEqual(alert.buttons.first?.keyEquivalent, "\r", "\(kind)")
            XCTAssertEqual(alert.buttons.first?.keyEquivalentModifierMask, [], "\(kind)")
            XCTAssertEqual(alert.buttons.last?.keyEquivalent, "\u{1b}", "\(kind)")
            XCTAssertEqual(alert.buttons.last?.keyEquivalentModifierMask, [], "\(kind)")
        }
    }

    func test_accessoryText_isTheContents_readOnly_selectable_monospaced_andScrollable() throws {
        let contents = "1. ペインで cat を実行します。\n2. 改行を含む文字\n3. Ctrl-C"
        let alert = makeAlert(contents: contents)
        let text = try textView(in: alert)

        XCTAssertEqual(text.string, contents)
        XCTAssertFalse(text.isEditable)
        XCTAssertTrue(text.isSelectable)
        XCTAssertFalse(text.isRichText)
        XCTAssertEqual(text.font?.isFixedPitch, true)
        XCTAssertEqual(text.enclosingScrollView?.hasVerticalScroller, true)
    }

    func test_accessoryText_isShownEvenForEmptyContents() throws {
        let text = try textView(in: makeAlert(contents: ""))

        XCTAssertEqual(text.string, "")
    }

    func test_accessory_isNoTallerForLongContents_whichScrollInstead() throws {
        let short = makeAlert(contents: "one line")
        let long = makeAlert(contents: (1...200).map { "line \($0)" }.joined(separator: "\n"))

        XCTAssertEqual(long.accessoryView?.frame.size, short.accessoryView?.frame.size)
        XCTAssertEqual(try textView(in: long).string.split(separator: "\n").count, 200)
    }

    func test_previewImage_isShownInTheAccessory_scaledProportionally() throws {
        let image = NSImage(size: NSSize(width: 40, height: 20))
        let alert = makeAlert(.kittyRead, previewImage: image)

        let imageView = try XCTUnwrap(subviews(of: NSImageView.self, in: alert.accessoryView).first)
        XCTAssertTrue(imageView.image === image)
        XCTAssertEqual(imageView.imageScaling, .scaleProportionallyUpOrDown)
        XCTAssertNoThrow(try textView(in: alert))
    }

    func test_withoutPreviewImage_thereIsNoImageInTheAccessory() {
        XCTAssertTrue(subviews(of: NSImageView.self, in: makeAlert().accessoryView).isEmpty)
    }

    func test_suppressionButton_isShownExactlyWhenTheRequestCanRemember_withTheRememberTitle() {
        XCTAssertTrue(makeAlert(canRemember: true).showsSuppressionButton)
        XCTAssertFalse(makeAlert(canRemember: false).showsSuppressionButton)
        XCTAssertEqual(
            makeAlert(canRemember: true).suppressionButton?.title,
            ClipboardConfirmationAlert.rememberToggleTitle)
    }

    func test_confirm_passesTheSuppressionCheckAsRemember() {
        let checked = makeAlert(canRemember: true)
        checked.suppressionButton?.state = .on
        checked.buttons[0].performClick(nil)

        let unchecked = makeAlert(canRemember: true)
        unchecked.buttons[0].performClick(nil)

        XCTAssertEqual(actions, [.allow(rememberToggle: true), .allow(rememberToggle: false)])
    }

    func test_cancel_isACancelEvenWithTheSuppressionChecked() {
        let alert = makeAlert(canRemember: true)
        alert.suppressionButton?.state = .on
        alert.buttons[1].performClick(nil)

        XCTAssertEqual(actions, [.cancel])
    }

    func test_return_confirms_andEscape_cancels_withoutShowingTheAlert() throws {
        for focusingText in [false, true] {
            actions = []
            try press("\r", keyCode: Self.returnKeyCode, in: makeAlert(), focusingText: focusingText)
            try press("\u{1b}", keyCode: Self.escapeKeyCode, in: makeAlert(), focusingText: focusingText)

            XCTAssertEqual(actions, [.allow(rememberToggle: false), .cancel], "focusingText: \(focusingText)")
        }
    }

    private func assertShowsTheFirstLine(
        _ alert: NSAlert, focusingText: Bool = false, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        alert.layout()
        if focusingText {
            XCTAssertTrue(alert.window.makeFirstResponder(try textView(in: alert)), file: file, line: line)
        }
        alert.window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertFalse(alert.window.isVisible, file: file, line: line)
        let text = try textView(in: alert)
        let clip = try XCTUnwrap(text.enclosingScrollView?.contentView, file: file, line: line)
        XCTAssertEqual(clip.bounds.origin.y, 0, file: file, line: line)
        let layoutManager = try XCTUnwrap(text.layoutManager, file: file, line: line)
        let container = try XCTUnwrap(text.textContainer, file: file, line: line)
        let firstLine = layoutManager.boundingRect(
            forGlyphRange: layoutManager.glyphRange(forCharacterRange: NSRange(location: 0, length: 1), actualCharacterRange: nil),
            in: container
        ).offsetBy(dx: text.textContainerOrigin.x, dy: text.textContainerOrigin.y)
        XCTAssertTrue(text.visibleRect.contains(firstLine), "\(text.visibleRect) \(firstLine)", file: file, line: line)
    }

    private var twoHundredLines: String {
        (1...200).map { "line \($0): りを頼んだプログラムは、返事が来るまで待ちます。" }.joined(separator: "\n")
    }

    func test_longContents_areShownFromTheFirstLine() throws {
        try assertShowsTheFirstLine(makeAlert(.osc52Read, contents: twoHundredLines))
    }

    func test_longContents_withAnImageAndRemember_areShownFromTheFirstLine() throws {
        try assertShowsTheFirstLine(makeAlert(
            .kittyRead, contents: twoHundredLines, canRemember: true,
            previewImage: NSImage(size: NSSize(width: 40, height: 20))))
    }

    func test_longContents_stayAtTheFirstLine_whenTheTextTakesFocus() throws {
        try assertShowsTheFirstLine(makeAlert(.osc52Read, contents: twoHundredLines), focusingText: true)
    }

    func test_replacingTheContents_showsTheNewContentsFromTheFirstLine() throws {
        let view = SurfaceView(frame: .zero)
        let originalFree = GhosttySurfaceController.surfaceFreeFunction
        GhosttySurfaceController.surfaceFreeFunction = { _ in }
        let surface = GhosttySurfaceController(
            surfaceForTesting: UnsafeMutableRawPointer(bitPattern: 0x4000)!, view: view)
        defer {
            surface.freeSurface()
            GhosttySurfaceController.surfaceFreeFunction = originalFree
        }
        let sheet = ClipboardConfirmationSheet()
        sheet.present(
            ClipboardConfirmationToken(pasteboardWriteText: "first", surfaceController: surface) { _ in },
            in: nil) { _ in }
        let replacement = "second\n" + twoHundredLines

        sheet.replace(with: ClipboardConfirmationToken(
            pasteboardWriteText: replacement, surfaceController: surface) { _ in })

        let alert = try XCTUnwrap(sheet.shownAlert)
        XCTAssertEqual(try textView(in: alert).string, replacement)
        try assertShowsTheFirstLine(alert)
        try assertShowsTheFirstLine(alert, focusingText: true)
    }
}
