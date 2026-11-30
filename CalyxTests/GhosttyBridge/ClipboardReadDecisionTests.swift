import XCTest
import GhosttyKit
@testable import Calyx

final class RecordingPasteboardSource: ClipboardPasteboardSource {
    var dataByMime: [String: Data]
    var available: [String]
    private(set) var dataRequests: [String] = []
    private(set) var availableRequestCount = 0

    init(dataByMime: [String: Data] = [:], available: [String] = []) {
        self.dataByMime = dataByMime
        self.available = available
    }

    func data(forMime mime: String) -> Data? {
        dataRequests.append(mime)
        return dataByMime[mime]
    }

    func availableMimes() -> [String] {
        availableRequestCount += 1
        return available
    }
}

final class ClipboardReadDecisionTests: XCTestCase {
    private let text = Data("hello".utf8)
    private let png = Data([0x89, 0x50, 0x4E, 0x47])

    private func fullSource() -> RecordingPasteboardSource {
        RecordingPasteboardSource(
            dataByMime: ["text/plain": text, "image/png": png],
            available: ["text/plain", "image/png"]
        )
    }

    func test_noLiveSurface_isUnsupported_andReadsNothing() {
        let source = fullSource()

        let decision = ClipboardPolicy.decideRead(
            surfaceAlive: false, location: .standard, requestedMimes: ["text/plain"], list: true, source: source)

        XCTAssertEqual(decision, .unsupported)
        XCTAssertEqual(source.dataRequests, [])
        XCTAssertEqual(source.availableRequestCount, 0)
    }

    func test_primaryLocation_isUnsupported_andReadsNothing() {
        let source = fullSource()

        let decision = ClipboardPolicy.decideRead(
            surfaceAlive: true, location: .primary, requestedMimes: ["text/plain"], list: true, source: source)

        XCTAssertEqual(decision, .unsupported)
        XCTAssertEqual(source.dataRequests, [])
        XCTAssertEqual(source.availableRequestCount, 0)
    }

    func test_unknownLocation_isUnsupported() {
        let source = fullSource()

        let decision = ClipboardPolicy.decideRead(
            surfaceAlive: true, location: .unknown, requestedMimes: ["text/plain"], list: false, source: source)

        XCTAssertEqual(decision, .unsupported)
        XCTAssertEqual(source.dataRequests, [])
    }

    func test_selectionLocation_isServed() {
        let source = fullSource()

        let decision = ClipboardPolicy.decideRead(
            surfaceAlive: true, location: .selection, requestedMimes: ["text/plain"], list: false, source: source)

        XCTAssertEqual(decision, .complete(contents: [ClipboardContent(mime: "text/plain", data: text)], available: []))
    }

    func test_duplicateMimes_areReadAndServedOnce_inRequestOrder() {
        let source = fullSource()

        let decision = ClipboardPolicy.decideRead(
            surfaceAlive: true,
            location: .standard,
            requestedMimes: ["image/png", "text/plain", "image/png", "text/plain"],
            list: false,
            source: source)

        XCTAssertEqual(decision, .complete(
            contents: [
                ClipboardContent(mime: "image/png", data: png),
                ClipboardContent(mime: "text/plain", data: text),
            ],
            available: []))
        XCTAssertEqual(source.dataRequests, ["image/png", "text/plain"])
    }

    func test_imageIsServed_whenPresent() {
        let source = fullSource()

        let decision = ClipboardPolicy.decideRead(
            surfaceAlive: true, location: .standard, requestedMimes: ["image/png"], list: false, source: source)

        XCTAssertEqual(decision, .complete(contents: [ClipboardContent(mime: "image/png", data: png)], available: []))
    }

    func test_mimesThePasteboardCannotServe_areSkipped() {
        let source = RecordingPasteboardSource(dataByMime: ["text/plain": text])

        let decision = ClipboardPolicy.decideRead(
            surfaceAlive: true,
            location: .standard,
            requestedMimes: ["text/html", "text/plain"],
            list: false,
            source: source)

        XCTAssertEqual(decision, .complete(contents: [ClipboardContent(mime: "text/plain", data: text)], available: []))
        XCTAssertEqual(source.dataRequests, ["text/html", "text/plain"])
    }

    func test_nothingServed_withoutList_isUnavailable_andNeverLists() {
        let source = RecordingPasteboardSource(available: ["text/plain"])

        let decision = ClipboardPolicy.decideRead(
            surfaceAlive: true, location: .standard, requestedMimes: ["image/png"], list: false, source: source)

        XCTAssertEqual(decision, .unavailable)
        XCTAssertEqual(source.availableRequestCount, 0)
    }

    func test_noMimesRequested_withoutList_isUnavailable() {
        let source = fullSource()

        let decision = ClipboardPolicy.decideRead(
            surfaceAlive: true, location: .standard, requestedMimes: [], list: false, source: source)

        XCTAssertEqual(decision, .unavailable)
    }

    func test_nothingServed_withList_completesWithListingOnly() {
        let source = RecordingPasteboardSource(available: ["text/plain", "text/uri-list"])

        let decision = ClipboardPolicy.decideRead(
            surfaceAlive: true, location: .standard, requestedMimes: ["image/png"], list: true, source: source)

        XCTAssertEqual(decision, .complete(contents: [], available: ["text/plain", "text/uri-list"]))
    }

    func test_listingOnly_neverReadsData() {
        let source = fullSource()

        let decision = ClipboardPolicy.decideRead(
            surfaceAlive: true, location: .standard, requestedMimes: [], list: true, source: source)

        XCTAssertEqual(decision, .complete(contents: [], available: ["text/plain", "image/png"]))
        XCTAssertEqual(source.dataRequests, [])
        XCTAssertEqual(source.availableRequestCount, 1)
    }

    func test_servedWithList_carriesBothContentsAndListing() {
        let source = fullSource()

        let decision = ClipboardPolicy.decideRead(
            surfaceAlive: true, location: .standard, requestedMimes: ["text/plain"], list: true, source: source)

        XCTAssertEqual(decision, .complete(
            contents: [ClipboardContent(mime: "text/plain", data: text)],
            available: ["text/plain", "image/png"]))
    }

    func test_servedWithoutList_neverQueriesAvailableTypes() {
        let source = fullSource()

        _ = ClipboardPolicy.decideRead(
            surfaceAlive: true, location: .standard, requestedMimes: ["text/plain"], list: false, source: source)

        XCTAssertEqual(source.availableRequestCount, 0)
    }
}

final class ClipboardLocationTests: XCTestCase {
    func test_mapsEveryHeaderLocation() {
        XCTAssertEqual(ClipboardLocation(GHOSTTY_CLIPBOARD_STANDARD), .standard)
        XCTAssertEqual(ClipboardLocation(GHOSTTY_CLIPBOARD_SELECTION), .selection)
        XCTAssertEqual(ClipboardLocation(GHOSTTY_CLIPBOARD_PRIMARY), .primary)
        XCTAssertEqual(ClipboardLocation(ghostty_clipboard_e(rawValue: 99)), .unknown)
    }
}

final class ClipboardContentCopyTests: XCTestCase {
    func test_copiesDataByLength_keepingEmbeddedNulBytes() {
        let fixture = ClipboardCStructFixture()
        let pointer = fixture.contents([.init(mime: "text/plain", bytes: [0x61, 0x62, 0x00, 0x63, 0x64])])

        let copied = ClipboardContent.array(from: pointer, count: 1)

        XCTAssertEqual(copied, [ClipboardContent(mime: "text/plain", data: Data([0x61, 0x62, 0x00, 0x63, 0x64]))])
    }

    func test_readsExactlyLenBytes_notUpToATerminator() {
        let fixture = ClipboardCStructFixture()
        let data = fixture.bytes([0x61, 0x62, 0x63, 0x64])
        let pointer = fixture.rawContents([
            ghostty_clipboard_content_s(mime: fixture.cString("text/plain"), data: data, len: 2),
        ])

        XCTAssertEqual(ClipboardContent.array(from: pointer, count: 1), [ClipboardContent(mime: "text/plain", data: Data("ab".utf8))])
    }

    func test_skipsEntriesWithNullMimeOrNullData_keepingOrder() {
        let fixture = ClipboardCStructFixture()
        let pointer = fixture.rawContents([
            ghostty_clipboard_content_s(mime: nil, data: fixture.bytes([0x41]), len: 1),
            ghostty_clipboard_content_s(mime: fixture.cString("image/png"), data: fixture.bytes([0x01, 0x02]), len: 2),
            ghostty_clipboard_content_s(mime: fixture.cString("text/html"), data: nil, len: 0),
            ghostty_clipboard_content_s(mime: fixture.cString("text/plain"), data: fixture.bytes([0x7A]), len: 1),
        ])

        XCTAssertEqual(ClipboardContent.array(from: pointer, count: 4), [
            ClipboardContent(mime: "image/png", data: Data([0x01, 0x02])),
            ClipboardContent(mime: "text/plain", data: Data("z".utf8)),
        ])
    }

    func test_zeroLength_withData_isEmptyData() {
        let fixture = ClipboardCStructFixture()
        let pointer = fixture.rawContents([
            ghostty_clipboard_content_s(mime: fixture.cString("text/plain"), data: fixture.bytes([0x41]), len: 0),
        ])

        XCTAssertEqual(ClipboardContent.array(from: pointer, count: 1), [ClipboardContent(mime: "text/plain", data: Data())])
    }

    func test_nullArray_isEmpty() {
        XCTAssertEqual(ClipboardContent.array(from: nil, count: 3), [])
    }

    func test_stringDecodesUTF8_andIsNilForInvalidUTF8() {
        XCTAssertEqual(ClipboardContent(mime: "text/plain", data: Data("héllo".utf8)).string, "héllo")
        XCTAssertNil(ClipboardContent(mime: "text/plain", data: Data([0xFF, 0xFE])).string)
    }
}
