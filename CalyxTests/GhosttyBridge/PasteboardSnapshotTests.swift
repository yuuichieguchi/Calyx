import XCTest
import AppKit
@testable import Calyx

final class PasteboardSnapshotTests: XCTestCase {
    private var itemReads = 0
    private var dataReads: [String] = []

    override func setUp() {
        super.setUp()
        itemReads = 0
        dataReads = []
    }

    private func snapshot(
        items: [PasteboardItemFacts] = [],
        types: [PasteboardTypeFacts] = [],
        data: [String: Data] = [:]
    ) -> PasteboardSnapshot {
        PasteboardSnapshot(
            items: { [unowned self] in
                self.itemReads += 1
                return items
            },
            types: types,
            readData: { [unowned self] mime in
                self.dataReads.append(mime)
                return data[mime]
            }
        )
    }

    private let spacedFile = URL(string: "file:///tmp/a%20b.txt")!
    private let plainFile = URL(string: "file:///tmp/c.txt")!

    func test_opinionatedString_quotesFilePaths_andJoinsItemsWithASpace() {
        let pasteboard = snapshot(items: [
            PasteboardItemFacts(fileURL: spacedFile, string: nil),
            PasteboardItemFacts(fileURL: nil, string: "hello"),
        ])

        XCTAssertEqual(Array(pasteboard.opinionatedString()?.unicodeScalars ?? "".unicodeScalars), Array("'/tmp/a b.txt' hello".unicodeScalars))
    }

    func test_textPlain_quotesQuotesAndCaretsInFilePaths_withShellPathQuoting() {
        let pasteboard = snapshot(items: [PasteboardItemFacts(fileURL: URL(fileURLWithPath: "/tmp/it's^x"), string: nil)])

        XCTAssertEqual(pasteboard.data(forMime: "text/plain"), Data("'/tmp/it'\\''s^x'".utf8))
    }

    func test_opinionatedString_prefersTheFilePathOverTheItemString() {
        let pasteboard = snapshot(items: [PasteboardItemFacts(fileURL: plainFile, string: "ignored")])

        XCTAssertEqual(pasteboard.opinionatedString(), "/tmp/c.txt")
    }

    func test_opinionatedString_dropsItemsWithNeitherFileNorString() {
        let pasteboard = snapshot(items: [
            PasteboardItemFacts(fileURL: nil, string: nil),
            PasteboardItemFacts(fileURL: nil, string: "x"),
        ])

        XCTAssertEqual(pasteboard.opinionatedString(), "x")
    }

    func test_opinionatedString_isNil_whenNoItemYieldsText() {
        XCTAssertNil(snapshot(items: []).opinionatedString())
        XCTAssertNil(snapshot(items: [PasteboardItemFacts(fileURL: nil, string: nil)]).opinionatedString())
    }

    func test_textPlain_isTheOpinionatedStringAsUTF8_withoutReadingRawData() {
        let pasteboard = snapshot(items: [
            PasteboardItemFacts(fileURL: spacedFile, string: nil),
            PasteboardItemFacts(fileURL: plainFile, string: nil),
        ])

        XCTAssertEqual(pasteboard.data(forMime: "text/plain"), Data("'/tmp/a b.txt' /tmp/c.txt".utf8))
        XCTAssertEqual(dataReads, [])
    }

    func test_textPlain_isNil_whenThereIsNoText() {
        XCTAssertNil(snapshot(items: []).data(forMime: "text/plain"))
    }

    func test_uriList_listsEveryCopiedFile_eachEndingInCRLF() {
        let pasteboard = snapshot(items: [
            PasteboardItemFacts(fileURL: spacedFile, string: nil),
            PasteboardItemFacts(fileURL: nil, string: "not a file"),
            PasteboardItemFacts(fileURL: plainFile, string: nil),
        ])

        XCTAssertEqual(
            pasteboard.data(forMime: "text/uri-list"),
            Data("file:///tmp/a%20b.txt\r\nfile:///tmp/c.txt\r\n".utf8))
    }

    func test_uriList_isNil_withoutCopiedFiles() {
        let pasteboard = snapshot(items: [PasteboardItemFacts(fileURL: nil, string: "text")])

        XCTAssertNil(pasteboard.data(forMime: "text/uri-list"))
    }

    func test_otherMimes_readTheRawData_forThatMime() {
        let png = Data([0x89, 0x50])
        let pasteboard = snapshot(data: ["image/png": png])

        XCTAssertEqual(pasteboard.data(forMime: "image/png"), png)
        XCTAssertNil(pasteboard.data(forMime: "text/html"))
        XCTAssertEqual(dataReads, ["image/png", "text/html"])
        XCTAssertEqual(itemReads, 0)
    }

    func test_availableMimes_putsTextThenUriListFirst_thenTheRestDeduplicated() {
        let pasteboard = snapshot(
            items: [PasteboardItemFacts(fileURL: plainFile, string: nil)],
            types: [
                PasteboardTypeFacts(isFileURL: false, mime: "image/png"),
                PasteboardTypeFacts(isFileURL: false, mime: "text/plain;charset=utf-8"),
                PasteboardTypeFacts(isFileURL: true, mime: nil),
                PasteboardTypeFacts(isFileURL: false, mime: nil),
                PasteboardTypeFacts(isFileURL: false, mime: "image/png"),
                PasteboardTypeFacts(isFileURL: false, mime: "text/html"),
            ])

        XCTAssertEqual(pasteboard.availableMimes(), ["text/plain", "text/uri-list", "image/png", "text/html"])
    }

    func test_availableMimes_neverReadsItemsOrData() {
        let pasteboard = snapshot(
            items: [PasteboardItemFacts(fileURL: plainFile, string: "x")],
            types: [PasteboardTypeFacts(isFileURL: true, mime: nil), PasteboardTypeFacts(isFileURL: false, mime: "image/png")],
            data: ["image/png": Data([1])])

        _ = pasteboard.availableMimes()

        XCTAssertEqual(itemReads, 0)
        XCTAssertEqual(dataReads, [])
    }

    func test_availableMimes_plainTextWithoutFiles_hasNoUriList() {
        let pasteboard = snapshot(types: [
            PasteboardTypeFacts(isFileURL: false, mime: "text/html"),
            PasteboardTypeFacts(isFileURL: false, mime: "text/plain"),
        ])

        XCTAssertEqual(pasteboard.availableMimes(), ["text/plain", "text/html"])
    }

    func test_availableMimes_copiedFileAlone_reportsTextAndUriList() {
        let pasteboard = snapshot(types: [PasteboardTypeFacts(isFileURL: true, mime: nil)])

        XCTAssertEqual(pasteboard.availableMimes(), ["text/plain", "text/uri-list"])
    }

    func test_availableMimes_isEmpty_forAnEmptyPasteboard() {
        XCTAssertEqual(snapshot().availableMimes(), [])
    }

    func test_availableMimes_withoutText_doesNotInventTextPlain() {
        let pasteboard = snapshot(types: [PasteboardTypeFacts(isFileURL: false, mime: "image/png")])

        XCTAssertEqual(pasteboard.availableMimes(), ["image/png"])
    }
}

@MainActor
final class PasteboardSnapshotLiveTests: XCTestCase {
    private var pasteboard: NSPasteboard!
    private let html = Data("<b>x</b>".utf8)

    override func setUp() {
        super.setUp()
        pasteboard = NSPasteboard(name: NSPasteboard.Name("com.calyx.tests.PasteboardSnapshotLiveTests.\(UUID().uuidString)"))
        pasteboard.clearContents()
        let file = NSPasteboardItem()
        file.setString("file:///tmp/a%20b.txt", forType: .fileURL)
        let text = NSPasteboardItem()
        text.setString("hello", forType: .string)
        let markup = NSPasteboardItem()
        markup.setData(html, forType: .html)
        XCTAssertTrue(pasteboard.writeObjects([file, text, markup]))
    }

    override func tearDown() {
        pasteboard.releaseGlobally()
        pasteboard = nil
        super.tearDown()
    }

    func test_live_textPlain_quotesTheFileAndJoinsTheString_skippingTheMarkupItem() {
        let snapshot = PasteboardSnapshot.live(pasteboard)

        XCTAssertEqual(snapshot.opinionatedString(), "'/tmp/a b.txt' hello")
        XCTAssertEqual(snapshot.data(forMime: "text/plain"), Data("'/tmp/a b.txt' hello".utf8))
    }

    func test_live_uriList_listsOnlyTheCopiedFile() {
        XCTAssertEqual(
            PasteboardSnapshot.live(pasteboard).data(forMime: "text/uri-list"),
            Data("file:///tmp/a%20b.txt\r\n".utf8))
    }

    func test_live_otherMime_readsThatTypesData() {
        let snapshot = PasteboardSnapshot.live(pasteboard)

        XCTAssertEqual(snapshot.data(forMime: "text/html"), html)
        XCTAssertNil(snapshot.data(forMime: "image/png"))
    }

    func test_live_availableMimes_areTextThenUriListThenTheMarkup() {
        XCTAssertEqual(PasteboardSnapshot.live(pasteboard).availableMimes(), ["text/plain", "text/uri-list", "text/html"])
    }
}
