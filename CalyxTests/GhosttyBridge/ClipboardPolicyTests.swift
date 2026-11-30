import XCTest
import AppKit
import GhosttyKit
@testable import Calyx

final class ClipboardWriteDecisionTests: XCTestCase {
    private let text = ClipboardContent(mime: "text/plain", data: Data("hi".utf8))
    private let html = ClipboardContent(mime: "text/html", data: Data("<b>hi</b>".utf8))
    private let png = ClipboardContent(mime: "image/png", data: Data([0x89, 0x50]))

    func test_primary_isDropped_withOrWithoutConfirm() {
        XCTAssertEqual(ClipboardPolicy.decideWrite(location: .primary, contents: [text], confirm: false), .drop)
        XCTAssertEqual(ClipboardPolicy.decideWrite(location: .primary, contents: [text], confirm: true), .drop)
    }

    func test_unknownLocation_isDropped() {
        XCTAssertEqual(ClipboardPolicy.decideWrite(location: .unknown, contents: [text], confirm: false), .drop)
    }

    func test_emptyContents_areDropped() {
        XCTAssertEqual(ClipboardPolicy.decideWrite(location: .standard, contents: [], confirm: false), .drop)
        XCTAssertEqual(ClipboardPolicy.decideWrite(location: .standard, contents: [], confirm: true), .drop)
    }

    func test_withoutConfirm_writesEveryRepresentation_inOrder() {
        XCTAssertEqual(
            ClipboardPolicy.decideWrite(location: .standard, contents: [html, text, png], confirm: false),
            .write([html, text, png]))
    }

    func test_withoutConfirm_writesNonTextRepresentations_too() {
        XCTAssertEqual(ClipboardPolicy.decideWrite(location: .standard, contents: [png], confirm: false), .write([png]))
    }

    func test_selectionLocation_isWritten() {
        XCTAssertEqual(ClipboardPolicy.decideWrite(location: .selection, contents: [text], confirm: false), .write([text]))
    }

    func test_withConfirm_asksWithTheTextPlainText() {
        XCTAssertEqual(
            ClipboardPolicy.decideWrite(location: .standard, contents: [html, text, png], confirm: true),
            .confirm(text: "hi"))
    }

    func test_withConfirm_andNoTextPlain_isDropped() {
        XCTAssertEqual(ClipboardPolicy.decideWrite(location: .standard, contents: [html, png], confirm: true), .drop)
    }

    func test_withConfirm_andUndecodableTextPlain_isDropped() {
        let broken = ClipboardContent(mime: "text/plain", data: Data([0xFF, 0xFE]))

        XCTAssertEqual(ClipboardPolicy.decideWrite(location: .standard, contents: [broken], confirm: true), .drop)
    }

    func test_withConfirm_dropsALeadingUTF8ByteOrderMark() {
        let text = ClipboardContent(mime: "text/plain", data: Data([0xEF, 0xBB, 0xBF, 0x41]))

        XCTAssertEqual(ClipboardPolicy.decideWrite(location: .standard, contents: [text], confirm: true), .confirm(text: "A"))
    }

    func test_withConfirm_byteOrderMarkAlone_isEmptyText() {
        let text = ClipboardContent(mime: "text/plain", data: Data([0xEF, 0xBB, 0xBF]))

        XCTAssertEqual(ClipboardPolicy.decideWrite(location: .standard, contents: [text], confirm: true), .confirm(text: ""))
    }

    func test_withConfirm_twoLeadingByteOrderMarks_keepExactlyOne() {
        let text = ClipboardContent(mime: "text/plain", data: Data([0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF, 0x41]))

        XCTAssertEqual(ClipboardPolicy.decideWrite(location: .standard, contents: [text], confirm: true), .confirm(text: "\u{FEFF}A"))
    }

    func test_withoutConfirm_keepsTheByteOrderMarkBytes() {
        let text = ClipboardContent(mime: "text/plain", data: Data([0xEF, 0xBB, 0xBF, 0x41]))

        XCTAssertEqual(ClipboardPolicy.decideWrite(location: .standard, contents: [text], confirm: false), .write([text]))
    }

    func test_withConfirm_keepsEmbeddedNulInTheText() {
        let withNul = ClipboardContent(mime: "text/plain", data: Data([0x61, 0x00, 0x62]))

        XCTAssertEqual(
            ClipboardPolicy.decideWrite(location: .standard, contents: [withNul], confirm: true),
            .confirm(text: "a\u{0}b"))
    }
}

final class ClipboardRequestKindTests: XCTestCase {
    func test_mapsEveryPromptableRequest() {
        XCTAssertEqual(ClipboardRequest.from(GHOSTTY_CLIPBOARD_REQUEST_PASTE), .paste)
        XCTAssertEqual(ClipboardRequest.from(GHOSTTY_CLIPBOARD_REQUEST_OSC_52_READ), .osc52Read)
        XCTAssertEqual(ClipboardRequest.from(GHOSTTY_CLIPBOARD_REQUEST_OSC_52_WRITE), .osc52Write)
        XCTAssertEqual(ClipboardRequest.from(GHOSTTY_CLIPBOARD_REQUEST_KITTY_READ), .kittyRead)
        XCTAssertEqual(ClipboardRequest.from(GHOSTTY_CLIPBOARD_REQUEST_KITTY_WRITE), .kittyWrite)
    }

    func test_listAndUnknownRequests_haveNoKind() {
        XCTAssertNil(ClipboardRequest.from(GHOSTTY_CLIPBOARD_REQUEST_LIST))
        XCTAssertNil(ClipboardRequest.from(ghostty_clipboard_request_e(rawValue: 42)))
    }
}

final class ClipboardConfirmPlanTests: XCTestCase {
    func test_listRequest_isDeniedNow() {
        let fixture = ClipboardCStructFixture()
        let confirm = fixture.confirm([.init(mime: "text/plain", bytes: Array("x".utf8))])

        XCTAssertEqual(ClipboardPolicy.planConfirm(request: GHOSTTY_CLIPBOARD_REQUEST_LIST, confirm: confirm), .denyNow)
    }

    func test_unknownRequest_isDeniedNow() {
        let fixture = ClipboardCStructFixture()
        let confirm = fixture.confirm([.init(mime: "text/plain", bytes: Array("x".utf8))])

        XCTAssertEqual(
            ClipboardPolicy.planConfirm(request: ghostty_clipboard_request_e(rawValue: 42), confirm: confirm),
            .denyNow)
    }

    func test_nullPayload_isDeniedNow() {
        XCTAssertEqual(ClipboardPolicy.planConfirm(request: GHOSTTY_CLIPBOARD_REQUEST_PASTE, confirm: nil), .denyNow)
    }

    func test_paste_copiesTheTextAndShowsIt() {
        let fixture = ClipboardCStructFixture()
        let confirm = fixture.confirm([.init(mime: "text/plain", bytes: Array("echo hi\n".utf8))])

        XCTAssertEqual(
            ClipboardPolicy.planConfirm(request: GHOSTTY_CLIPBOARD_REQUEST_PASTE, confirm: confirm),
            .request(ClipboardConfirmPayload(
                kind: .paste,
                contents: [ClipboardContent(mime: "text/plain", data: Data("echo hi\n".utf8))],
                available: [],
                canRemember: false,
                displayText: "echo hi\n")))
    }

    func test_kittyRead_carriesAvailableSkippingNulls_canRemember_andSummary() {
        let fixture = ClipboardCStructFixture()
        let confirm = fixture.confirm(
            [.init(mime: "image/png", bytes: [1, 2, 3])],
            available: ["text/plain", nil, "image/png"],
            name: "attacker text",
            canRemember: true)

        XCTAssertEqual(
            ClipboardPolicy.planConfirm(request: GHOSTTY_CLIPBOARD_REQUEST_KITTY_READ, confirm: confirm),
            .request(ClipboardConfirmPayload(
                kind: .kittyRead,
                contents: [ClipboardContent(mime: "image/png", data: Data([1, 2, 3]))],
                available: ["text/plain", "image/png"],
                canRemember: true,
                displayText: "image/png (3 bytes)")))
    }

    func test_copiesByLength_keepingEmbeddedNul() {
        let fixture = ClipboardCStructFixture()
        let confirm = fixture.confirm([.init(mime: "text/plain", bytes: [0x61, 0x00, 0x62])])

        guard case .request(let payload) = ClipboardPolicy.planConfirm(request: GHOSTTY_CLIPBOARD_REQUEST_OSC_52_READ, confirm: confirm) else {
            return XCTFail("expected a request")
        }
        XCTAssertEqual(payload.contents, [ClipboardContent(mime: "text/plain", data: Data([0x61, 0x00, 0x62]))])
        XCTAssertEqual(payload.displayText, "a\u{0}b")
        XCTAssertEqual(payload.kind, .osc52Read)
    }

    func test_nullDataEntry_isKeptAsEmptyData() {
        let fixture = ClipboardCStructFixture()
        let confirm = fixture.confirm([.init(mime: "image/png", bytes: nil)])

        guard case .request(let payload) = ClipboardPolicy.planConfirm(request: GHOSTTY_CLIPBOARD_REQUEST_KITTY_WRITE, confirm: confirm) else {
            return XCTFail("expected a request")
        }
        XCTAssertEqual(payload.contents, [ClipboardContent(mime: "image/png", data: Data())])
        XCTAssertEqual(payload.displayText, "image/png (0 bytes)")
        XCTAssertEqual(payload.kind, .kittyWrite)
    }

    func test_emptyPayload_isARequestWithEmptyDisplay() {
        let fixture = ClipboardCStructFixture()
        let confirm = fixture.confirm([], available: ["text/plain"])

        XCTAssertEqual(
            ClipboardPolicy.planConfirm(request: GHOSTTY_CLIPBOARD_REQUEST_KITTY_WRITE, confirm: confirm),
            .request(ClipboardConfirmPayload(
                kind: .kittyWrite, contents: [], available: ["text/plain"], canRemember: false, displayText: "")))
    }

    func test_osc52Write_kindIsKept() {
        let fixture = ClipboardCStructFixture()
        let confirm = fixture.confirm([.init(mime: "text/plain", bytes: Array("w".utf8))])

        guard case .request(let payload) = ClipboardPolicy.planConfirm(request: GHOSTTY_CLIPBOARD_REQUEST_OSC_52_WRITE, confirm: confirm) else {
            return XCTFail("expected a request")
        }
        XCTAssertEqual(payload.kind, .osc52Write)
    }
}

final class ClipboardDisplayTextTests: XCTestCase {
    func test_showsTheTextPlainText_whenPresentAnywhere() {
        let contents = [
            ClipboardContent(mime: "image/png", data: Data([1])),
            ClipboardContent(mime: "text/plain", data: Data("hello".utf8)),
        ]

        XCTAssertEqual(ClipboardPolicy.displayText(for: contents), "hello")
    }

    func test_summarizesEveryRepresentation_whenThereIsNoText() {
        let contents = [
            ClipboardContent(mime: "image/png", data: Data([1, 2, 3])),
            ClipboardContent(mime: "text/html", data: Data("<b>x</b>".utf8)),
        ]

        XCTAssertEqual(ClipboardPolicy.displayText(for: contents), "image/png (3 bytes)\ntext/html (8 bytes)")
    }

    func test_undecodableText_fallsBackToTheSummaryOfAll() {
        let contents = [
            ClipboardContent(mime: "text/plain", data: Data([0xFF, 0xFE])),
            ClipboardContent(mime: "image/png", data: Data([1])),
        ]

        XCTAssertEqual(ClipboardPolicy.displayText(for: contents), "text/plain (2 bytes)\nimage/png (1 bytes)")
    }

    func test_dropsALeadingUTF8ByteOrderMark() {
        let contents = [ClipboardContent(mime: "text/plain", data: Data([0xEF, 0xBB, 0xBF, 0x41]))]

        XCTAssertEqual(ClipboardPolicy.displayText(for: contents), "A")
    }

    func test_emptyText_isEmpty_notASummary() {
        let contents = [
            ClipboardContent(mime: "text/plain", data: Data()),
            ClipboardContent(mime: "image/png", data: Data([1])),
        ]

        XCTAssertEqual(ClipboardPolicy.displayText(for: contents), "")
    }

    func test_noContents_isEmpty() {
        XCTAssertEqual(ClipboardPolicy.displayText(for: []), "")
    }
}

final class ClipboardPreviewImageTests: XCTestCase {
    private func pngData(width: Int, height: Int) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0))
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    func test_picksTheFirstDecodableImage_skippingUndecodableOnes() throws {
        let contents = [
            ClipboardContent(mime: "image/png", data: Data([0x00, 0x01, 0x02])),
            ClipboardContent(mime: "text/plain", data: Data("x".utf8)),
            ClipboardContent(mime: "image/png", data: try pngData(width: 2, height: 3)),
            ClipboardContent(mime: "image/tiff", data: try pngData(width: 5, height: 5)),
        ]

        let image = try XCTUnwrap(ClipboardPolicy.previewImage(for: contents))
        XCTAssertEqual(image.size, NSSize(width: 2, height: 3))
    }

    func test_ignoresDecodableBytesUnderANonImageMime() throws {
        let contents = [ClipboardContent(mime: "application/octet-stream", data: try pngData(width: 2, height: 2))]

        XCTAssertNil(ClipboardPolicy.previewImage(for: contents))
    }

    func test_isNil_whenNoImageDecodes() {
        XCTAssertNil(ClipboardPolicy.previewImage(for: [ClipboardContent(mime: "image/png", data: Data([9]))]))
        XCTAssertNil(ClipboardPolicy.previewImage(for: []))
    }
}

final class ClipboardResolutionTests: XCTestCase {
    func test_allow_completes_rememberingOnlyWhenToggledAndAllowed() {
        XCTAssertEqual(ClipboardPolicy.resolution(for: .allow(rememberToggle: true), canRemember: true), .complete(remember: true))
        XCTAssertEqual(ClipboardPolicy.resolution(for: .allow(rememberToggle: true), canRemember: false), .complete(remember: false))
        XCTAssertEqual(ClipboardPolicy.resolution(for: .allow(rememberToggle: false), canRemember: true), .complete(remember: false))
        XCTAssertEqual(ClipboardPolicy.resolution(for: .allow(rememberToggle: false), canRemember: false), .complete(remember: false))
    }

    func test_everyOtherEnding_denies() {
        let endings: [ClipboardConfirmationAction] = [.cancel, .escape, .sheetClosed, .superseded, .teardown]
        for ending in endings {
            XCTAssertEqual(ClipboardPolicy.resolution(for: ending, canRemember: true), .deny, "\(ending)")
            XCTAssertEqual(ClipboardPolicy.resolution(for: ending, canRemember: false), .deny, "\(ending)")
        }
    }
}

final class ClipboardPresentationDecisionTests: XCTestCase {
    private let requester = UUID()
    private let otherSurface = UUID()
    private let activeTab = UUID()
    private let backgroundTab = UUID()
    private let token = UUID()
    private let olderToken = UUID()

    private func input(
        delivered: ClipboardPresentationInput.Delivered? = nil,
        slot: UUID?? = .none,
        sheet: ClipboardPresentationInput.Sheet? = nil,
        requesterTab: UUID? = nil,
        focused: Bool = true,
        presenterFocused: Bool = true,
        ringing: Bool = false
    ) -> ClipboardPresentationInput {
        ClipboardPresentationInput(
            delivered: delivered ?? .token(token),
            slotTokenID: slot ?? token,
            sheet: sheet,
            requesterSurfaceID: requester,
            requesterTabID: requesterTab ?? activeTab,
            requesterFocused: focused,
            requesterIsPresenterFocusedSurface: presenterFocused,
            requesterBellRinging: ringing)
    }

    private func decide(_ value: ClipboardPresentationInput) -> ClipboardPresentationAction {
        ClipboardPolicy.decidePresentation(value)
    }

    func test_cleared_dismissesTheRequestersSheet_whenTheSlotIsStillEmpty() {
        let sheet = ClipboardPresentationInput.Sheet(tokenID: token, surfaceID: requester, tabID: activeTab)

        XCTAssertEqual(decide(input(delivered: .cleared, slot: .some(nil), sheet: sheet)), .dismissSheet)
    }

    func test_cleared_leavesAnotherSurfacesSheet() {
        let sheet = ClipboardPresentationInput.Sheet(tokenID: token, surfaceID: otherSurface, tabID: activeTab)

        XCTAssertEqual(decide(input(delivered: .cleared, slot: .some(nil), sheet: sheet)), .nothing)
    }

    func test_cleared_doesNothing_whenANewerTokenAlreadyFillsTheSlot() {
        let sheet = ClipboardPresentationInput.Sheet(tokenID: olderToken, surfaceID: requester, tabID: activeTab)

        XCTAssertEqual(decide(input(delivered: .cleared, slot: .some(token), sheet: sheet)), .nothing)
    }

    func test_cleared_withoutASheet_doesNothing() {
        XCTAssertEqual(decide(input(delivered: .cleared, slot: .some(nil))), .nothing)
    }

    func test_staleToken_isIgnored() {
        XCTAssertEqual(decide(input(delivered: .token(olderToken), slot: .some(token))), .ignore)
        XCTAssertEqual(decide(input(delivered: .token(olderToken), slot: .some(nil))), .ignore)
    }

    func test_tokenAlreadyShown_doesNothing() {
        let sheet = ClipboardPresentationInput.Sheet(tokenID: token, surfaceID: requester, tabID: activeTab)

        XCTAssertEqual(decide(input(sheet: sheet)), .nothing)
    }

    func test_sheetOfTheSameSurface_isReplacedInPlace() {
        let sheet = ClipboardPresentationInput.Sheet(tokenID: olderToken, surfaceID: requester, tabID: activeTab)

        XCTAssertEqual(decide(input(sheet: sheet)), .replaceSheet)
        XCTAssertEqual(decide(input(sheet: sheet, focused: false, presenterFocused: false)), .replaceSheet)
    }

    func test_sheetOfAnotherPaneInTheSameTab_deniesTheRequester_evenWhenUnfocused() {
        let sheet = ClipboardPresentationInput.Sheet(tokenID: olderToken, surfaceID: otherSurface, tabID: activeTab)

        XCTAssertEqual(decide(input(sheet: sheet, focused: false, presenterFocused: false)), .denyRequester)
        XCTAssertEqual(decide(input(sheet: sheet)), .denyRequester)
    }

    func test_sheetInAnotherTab_waitsAndRings_neverDenies() {
        let sheet = ClipboardPresentationInput.Sheet(tokenID: olderToken, surfaceID: otherSurface, tabID: activeTab)

        XCTAssertEqual(
            decide(input(sheet: sheet, requesterTab: backgroundTab, focused: false, presenterFocused: false)),
            .wait(ringBell: true))
        XCTAssertEqual(
            decide(input(sheet: sheet, requesterTab: backgroundTab, focused: false, presenterFocused: false, ringing: true)),
            .wait(ringBell: false))
    }

    func test_noSheet_unfocusedRequester_waitsAndRingsOnlyIfNotAlreadyRinging() {
        XCTAssertEqual(decide(input(requesterTab: backgroundTab, focused: false, presenterFocused: false)), .wait(ringBell: true))
        XCTAssertEqual(decide(input(focused: false, presenterFocused: true)), .wait(ringBell: true))
        XCTAssertEqual(decide(input(focused: false, presenterFocused: false, ringing: true)), .wait(ringBell: false))
    }

    func test_noSheet_focusedButNotThePresentersFocusedSurface_isDenied() {
        XCTAssertEqual(decide(input(focused: true, presenterFocused: false)), .denyRequester)
    }

    func test_noSheet_focusedAndPresentersFocusedSurface_presents() {
        XCTAssertEqual(decide(input(focused: true, presenterFocused: true)), .present)
        XCTAssertEqual(decide(input(focused: true, presenterFocused: true, ringing: true)), .present)
    }
}
