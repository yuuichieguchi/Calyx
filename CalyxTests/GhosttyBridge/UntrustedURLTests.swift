import XCTest
import UniformTypeIdentifiers
@testable import Calyx

final class UntrustedURLTests: XCTestCase {
    private var sandbox: URL!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("UntrustedURLTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        sandbox = base.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        if let sandbox { try? FileManager.default.removeItem(at: sandbox) }
        sandbox = nil
    }

    private func decide(_ string: String) -> UntrustedURL.Decision {
        UntrustedURL(string).decision
    }

    @discardableResult
    private func makeFile(_ name: String, contents: String = "hello", executable: Bool = false) throws -> URL {
        let url = sandbox.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        try FileManager.default.setAttributes(
            [.posixPermissions: executable ? 0o755 : 0o644], ofItemAtPath: url.path)
        return url
    }

    @discardableResult
    private func makeDirectory(_ name: String) throws -> URL {
        let url = sandbox.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func fileURLString(_ url: URL) -> String {
        URL(fileURLWithPath: url.path).absoluteString
    }

    func testEmptyStringIsMalformed() {
        XCTAssertEqual(decide(""), .deny(.malformedURL))
    }

    func testUnsafeScalarWinsOverEveryLaterCheck() {
        XCTAssertEqual(decide("https://example.com/\u{200B}"), .deny(.unsafeCharacters))
        XCTAssertEqual(decide("no scheme\u{0}"), .deny(.unsafeCharacters))
        XCTAssertEqual(decide("https://\u{7F}"), .deny(.unsafeCharacters))
    }

    func testMissingSchemeIsMalformed() {
        XCTAssertEqual(decide("example.com/path"), .deny(.malformedURL))
        XCTAssertEqual(decide("/tmp/file.txt"), .deny(.malformedURL))
    }

    func testUnparsableStringIsMalformed() {
        XCTAssertEqual(decide("http://exa mple.com"), .deny(.malformedURL))
    }

    func testHttpAndHttpsWithHostAreAllowedAsParsed() {
        XCTAssertEqual(decide("https://example.com/a?b=c#d"), .allow(URL(string: "https://example.com/a?b=c#d")!))
        XCTAssertEqual(decide("http://example.com"), .allow(URL(string: "http://example.com")!))
        XCTAssertEqual(decide("HTTPS://example.com/x"), .allow(URL(string: "HTTPS://example.com/x")!))
    }

    func testWebURLWithoutHostIsInvalidWebURL() {
        XCTAssertEqual(decide("https:///path"), .deny(.invalidWebURL))
        XCTAssertEqual(decide("http:example"), .deny(.invalidWebURL))
        XCTAssertEqual(decide("HTTP:///"), .deny(.invalidWebURL))
    }

    func testMailtoWithAddressIsAllowed() {
        XCTAssertEqual(decide("mailto:someone@example.com"), .allow(URL(string: "mailto:someone@example.com")!))
        XCTAssertEqual(decide("MAILTO:a@b.c"), .allow(URL(string: "MAILTO:a@b.c")!))
    }

    func testMailtoWithoutAddressIsMalformed() {
        XCTAssertEqual(decide("mailto:"), .deny(.malformedURL))
        XCTAssertEqual(decide("mailto:?subject=hi"), .deny(.malformedURL))
    }

    func testOtherSchemesAreConfirmedAsParsed() {
        XCTAssertEqual(decide("ftp://example.com/x"), .confirm(URL(string: "ftp://example.com/x")!))
        XCTAssertEqual(decide("vscode://file/a"), .confirm(URL(string: "vscode://file/a")!))
        XCTAssertEqual(decide("javascript:alert(1)"), .confirm(URL(string: "javascript:alert(1)")!))
    }

    func testFileURLWithQueryOrFragmentIsMalformed() throws {
        let file = try makeFile("plain.txt")
        XCTAssertEqual(decide(fileURLString(file) + "?q=1"), .deny(.malformedURL))
        XCTAssertEqual(decide(fileURLString(file) + "#frag"), .deny(.malformedURL))
    }

    func testFileURLWithForeignHostIsMalformed() throws {
        let file = try makeFile("plain.txt")
        XCTAssertEqual(decide("file://example.com" + file.path), .deny(.malformedURL))
    }

    func testFileURLWithLocalhostHostIsAllowed() throws {
        let file = try makeFile("plain.txt")
        XCTAssertEqual(decide("file://localhost" + file.path), .allow(file.standardizedFileURL.resolvingSymlinksInPath()))
        XCTAssertEqual(decide("file://LocalHost" + file.path), .allow(file.standardizedFileURL.resolvingSymlinksInPath()))
    }

    func testMissingFileIsInaccessible() {
        let missing = sandbox.appendingPathComponent("does-not-exist.txt")
        XCTAssertEqual(decide(fileURLString(missing)), .deny(.inaccessibleFile))
    }

    func testFIFOIsInaccessible() {
        let fifo = sandbox.appendingPathComponent("pipe")
        XCTAssertEqual(mkfifo(fifo.path, 0o644), 0)
        XCTAssertEqual(decide(fileURLString(fifo)), .deny(.inaccessibleFile))
    }

    func testEveryUnsafeExtensionIsUnsafe() throws {
        let extensions = [
            "action", "app", "applescript", "class", "command", "desktop", "inetloc", "jar",
            "mobileconfig", "mpkg", "pkg", "scpt", "terminal", "tool", "url", "webloc", "workflow",
        ]
        for ext in extensions {
            let lower = try makeFile("lower.\(ext)")
            XCTAssertEqual(decide(fileURLString(lower)), .deny(.unsafeFile), ext)
            let upper = try makeFile("upper.\(ext.uppercased())")
            XCTAssertEqual(decide(fileURLString(upper)), .deny(.unsafeFile), ext.uppercased())
        }
    }

    func testAppBundleDirectoryIsUnsafe() throws {
        let app = try makeDirectory("Bundle.app")
        try makeDirectory("Bundle.app/Contents")
        XCTAssertEqual(decide(fileURLString(app)), .deny(.unsafeFile))
        let upperApp = try makeDirectory("Other.APP")
        XCTAssertEqual(decide(fileURLString(upperApp)), .deny(.unsafeFile))
    }

    func testUnsafeExtensionDirectoryOtherThanAppIsUnsafe() throws {
        let workflow = try makeDirectory("Thing.workflow")
        XCTAssertEqual(decide(fileURLString(workflow)), .deny(.unsafeFile))
    }

    func testShellScriptContentTypeIsUnsafe() throws {
        let script = try makeFile("run.sh", contents: "echo hi\n")
        XCTAssertEqual(decide(fileURLString(script)), .deny(.unsafeFile))
    }

    func testExecutableRegularFileIsUnsafe() throws {
        let exe = try makeFile("notes.txt", contents: "data", executable: true)
        XCTAssertEqual(decide(fileURLString(exe)), .deny(.unsafeFile))
    }

    func testSymlinkToUnsafeTargetIsUnsafe() throws {
        let target = try makeFile("target.command")
        let link = sandbox.appendingPathComponent("innocent.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertEqual(decide(fileURLString(link)), .deny(.unsafeFile))
    }

    func testSymlinkToSafeTargetIsAllowedWithResolvedURL() throws {
        let target = try makeFile("target.txt")
        let link = sandbox.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        guard case .allow(let url) = decide(fileURLString(link)) else {
            return XCTFail("expected allow")
        }
        XCTAssertEqual(url.path, target.path)
    }

    func testRegularFileIsAllowedWithCanonicalURL() throws {
        let file = try makeFile("readme.txt")
        let dotted = sandbox.appendingPathComponent("sub").path + "/../readme.txt"
        try makeDirectory("sub")
        guard case .allow(let url) = decide("file://" + dotted) else {
            return XCTFail("expected allow")
        }
        XCTAssertTrue(url.isFileURL)
        XCTAssertEqual(url.path, file.path)
    }

    func testDirectoryIsAllowedEvenThoughSearchable() throws {
        let dir = try makeDirectory("folder")
        guard case .allow(let url) = decide(fileURLString(dir)) else {
            return XCTFail("expected allow")
        }
        XCTAssertTrue(url.isFileURL)
        XCTAssertEqual(url.standardizedFileURL.path, dir.path)
    }

    func testUnsafeScalarRangeBoundaries() {
        let unsafe: [UInt32] = [
            0x00, 0x1F, 0x7F, 0x9F, 0x061C, 0x200B, 0x200F, 0x202A, 0x202E,
            0x2066, 0x2069, 0x2028, 0x2029, 0x2060, 0xFEFF,
        ]
        let safe: [UInt32] = [
            0x20, 0x7E, 0xA0, 0x061B, 0x061D, 0x200A, 0x2010, 0x2027,
            0x202F, 0x2065, 0x206A, 0x205F, 0x2061, 0xFEFE, 0xFF00,
        ]
        for value in unsafe {
            let text = "a" + String(Character(Unicode.Scalar(value)!)) + "b"
            XCTAssertTrue(UntrustedURL.containsUnsafeCharacters(text), String(value, radix: 16))
            XCTAssertEqual(decide("https://example.com/" + text), .deny(.unsafeCharacters), String(value, radix: 16))
        }
        for value in safe {
            let text = "a" + String(Character(Unicode.Scalar(value)!)) + "b"
            XCTAssertFalse(UntrustedURL.containsUnsafeCharacters(text), String(value, radix: 16))
        }
    }

    func testPlainTextHasNoUnsafeCharacters() {
        XCTAssertFalse(UntrustedURL.containsUnsafeCharacters("https://example.com/日本語?x=1"))
        XCTAssertFalse(UntrustedURL.containsUnsafeCharacters(""))
    }

    func testDisplayStringOfFileURLIsCanonicalPath() throws {
        let file = try makeFile("shown.txt")
        try makeDirectory("sub")
        let link = sandbox.appendingPathComponent("alias.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertEqual(UntrustedURL(fileURLString(link)).displayString, file.path)
        XCTAssertEqual(UntrustedURL("file://" + sandbox.path + "/sub/../shown.txt").displayString, file.path)
    }

    func testDisplayStringOfNonFileURLIsUnchanged() {
        XCTAssertEqual(UntrustedURL("HTTPS://Example.com/a/../b?q=1#f").displayString, "HTTPS://Example.com/a/../b?q=1#f")
        XCTAssertEqual(UntrustedURL("mailto:a@b.c").displayString, "mailto:a@b.c")
    }

    func testDisplayStringOfSchemelessInputIsStandardizedPath() {
        XCTAssertEqual(UntrustedURL("/usr/local/../bin/./tool").displayString, "/usr/bin/tool")
    }

    func testDisplayStringEscapesUnsafeScalars() {
        XCTAssertEqual(
            UntrustedURL("https://a.com/x\u{202E}y\u{0}z\u{FEFF}\n").displayString,
            "https://a.com/x\\u{202E}y\\u{0}z\\u{FEFF}\\u{A}")
        XCTAssertEqual(UntrustedURL("https://a.com/\u{9F}\u{7F}").displayString, "https://a.com/\\u{9F}\\u{7F}")
    }

    func testDisplayStringKeepsSafeNonASCII() {
        XCTAssertEqual(UntrustedURL("https://a.com/é\u{A0}").displayString, "https://a.com/é\u{A0}")
    }

    func testFileURLWithPercentEncodedLocalhostHostIsAllowed() {
        XCTAssertEqual(decide("file://%6Cocalhost/etc/hosts"), .allow(URL(string: "file:///etc/hosts")!))
        XCTAssertEqual(decide("file://%4C%4F%43%41%4C%48%4F%53%54/etc/hosts"), .allow(URL(string: "file:///etc/hosts")!))
    }

    func testBareFileSchemeIsInaccessibleWithEmptyDisplayString() {
        XCTAssertEqual(decide("file://"), .deny(.inaccessibleFile))
        XCTAssertEqual(decide("FILE://"), .deny(.inaccessibleFile))
        XCTAssertEqual(UntrustedURL("file://").displayString, "")
        XCTAssertEqual(UntrustedURL("FILE://").displayString, "")
    }

    func testWebURLWithUndecodableHostIsInvalidWebURL() {
        XCTAssertEqual(decide("https://%80/"), .deny(.invalidWebURL))
    }

    func testDisplayStringOfSchemelessInputCollapsesC1ComponentAndRepeatedSlashes() {
        XCTAssertEqual(UntrustedURL("/tmp/preview\u{85}////../payload.command////").displayString, "/tmp/payload.command")
    }

    private static let codeRunningExtensions = [
        "action", "app", "applescript", "class", "command", "desktop", "inetloc", "jar",
        "mobileconfig", "mpkg", "pkg", "scpt", "terminal", "tool", "url", "webloc", "workflow",
    ]

    func testRunsCodeForEachCodeRunningExtensionEvenWhenTheContentTypeIsHarmless() {
        XCTAssertEqual(Self.codeRunningExtensions.count, 17)
        for ext in Self.codeRunningExtensions {
            XCTAssertTrue(UntrustedURL.runsCode(pathExtension: ext, contentType: .data, isDirectory: false, isExecutable: false), ext)
            XCTAssertTrue(UntrustedURL.runsCode(pathExtension: ext, contentType: nil, isDirectory: false, isExecutable: false), ext)
            XCTAssertTrue(UntrustedURL.runsCode(pathExtension: ext.uppercased(), contentType: .data, isDirectory: false, isExecutable: false), ext.uppercased())
            XCTAssertTrue(UntrustedURL.runsCode(pathExtension: ext, contentType: .folder, isDirectory: true, isExecutable: true), "\(ext) directory")
        }
    }

    func testRunsCodeIsFalseForHarmlessExtensionsTypesAndModes() {
        for ext in ["", "txt", "html", "apps", "ap", "pkgx", "urls", "sh"] {
            XCTAssertFalse(UntrustedURL.runsCode(pathExtension: ext, contentType: .data, isDirectory: false, isExecutable: false), ext)
        }
        XCTAssertFalse(UntrustedURL.runsCode(pathExtension: "txt", contentType: .plainText, isDirectory: false, isExecutable: false))
        XCTAssertFalse(UntrustedURL.runsCode(pathExtension: "", contentType: .folder, isDirectory: true, isExecutable: true))
        XCTAssertFalse(UntrustedURL.runsCode(pathExtension: "", contentType: nil, isDirectory: true, isExecutable: false))
    }

    func testRunsCodeForCodeRunningContentTypesAndTheirSubtypes() {
        for type in [UTType.application, .executable, .script, .shellScript, .pythonScript, .applicationBundle, .unixExecutable] {
            XCTAssertTrue(UntrustedURL.runsCode(pathExtension: "txt", contentType: type, isDirectory: false, isExecutable: false), type.identifier)
            XCTAssertTrue(UntrustedURL.runsCode(pathExtension: "", contentType: type, isDirectory: true, isExecutable: false), "\(type.identifier) directory")
        }
    }

    func testRunsCodeForExecutableFilesButNotExecutableDirectories() {
        XCTAssertTrue(UntrustedURL.runsCode(pathExtension: "txt", contentType: .plainText, isDirectory: false, isExecutable: true))
        XCTAssertTrue(UntrustedURL.runsCode(pathExtension: "", contentType: nil, isDirectory: false, isExecutable: true))
        XCTAssertFalse(UntrustedURL.runsCode(pathExtension: "txt", contentType: .folder, isDirectory: true, isExecutable: true))
    }
}
