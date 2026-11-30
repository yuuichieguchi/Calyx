import XCTest
@testable import Calyx

final class ShellPathQuotingTests: XCTestCase {
    private static let safeScalars: [Unicode.Scalar] =
        (0x41...0x5A).map { Unicode.Scalar(UInt8($0)) }
        + (0x61...0x7A).map { Unicode.Scalar(UInt8($0)) }
        + (0x30...0x39).map { Unicode.Scalar(UInt8($0)) }
        + ["/", ".", "_", "-", "+", ",", ":", "@"]

    private static let unsafeAsciiScalars: [Unicode.Scalar] =
        (0x01...0x7F).map { Unicode.Scalar(UInt8($0)) }.filter { !safeScalars.contains($0) }

    private static let unsafeNonAsciiScalars: [Unicode.Scalar] =
        ["\u{A0}", "\u{E9}", "\u{3000}", "\u{301}", "\u{200D}", "\u{FE0F}", "\u{1F600}"]

    private static let requiredResults: [(input: String, output: String)] = [
        ("/Users/me/notes.txt", "/Users/me/notes.txt"),
        ("/Users/me/my file.txt", "'/Users/me/my file.txt'"),
        ("/tmp/it's", "'/tmp/it'\\''s'"),
        ("/tmp/a^b", "'/tmp/a^b'"),
        ("/tmp/a\\b", "'/tmp/a'\\\\'b'"),
        ("/tmp/end\\", "'/tmp/end'\\\\''"),
        ("/tmp/it'\u{301}s", "'/tmp/it'\\''\u{301}s'"),
        ("/tmp/a\nb", "'/tmp/a\nb'"),
        ("/Users/me/書類/a.txt", "'/Users/me/書類/a.txt'"),
        ("", "''"),
    ]

    private static func string(_ scalars: [Unicode.Scalar]) -> String {
        String(String.UnicodeScalarView(scalars))
    }

    private static func quotedBody(_ scalar: Unicode.Scalar) -> [Unicode.Scalar] {
        switch scalar {
        case "'": return ["'", "\\", "'", "'"]
        case "\\": return ["'", "\\", "\\", "'"]
        default: return [scalar]
        }
    }

    private func assertQuote(_ input: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        let actual = ShellPathQuoting.quote(input)
        XCTAssertEqual(
            actual.unicodeScalars.map(\.value), expected.unicodeScalars.map(\.value),
            "quoting \(input.debugDescription) gave \(actual.debugDescription), not \(expected.debugDescription)",
            file: file, line: line)
    }

    func test_safeSetHasSeventyScalars() {
        XCTAssertEqual(Self.safeScalars.count, 70)
        XCTAssertEqual(Self.unsafeAsciiScalars.count, 57)
    }

    func test_requiredResults() {
        for (input, output) in Self.requiredResults {
            assertQuote(input, output)
        }
    }

    func test_everySafeScalar_aloneAndInAPath_staysUnquoted() {
        for scalar in Self.safeScalars {
            let alone = Self.string([scalar])
            assertQuote(alone, alone)
            let inPath = Self.string(Array("/tmp/a".unicodeScalars) + [scalar] + ["b"])
            assertQuote(inPath, inPath)
        }
    }

    func test_everyUnsafeScalar_aloneAndInAPath_isQuoted() {
        for scalar in Self.unsafeAsciiScalars + Self.unsafeNonAsciiScalars {
            let body = Self.quotedBody(scalar)
            assertQuote(Self.string([scalar]), Self.string(["'"] + body + ["'"]))
            assertQuote(
                Self.string(Array("/tmp/a".unicodeScalars) + [scalar] + ["b"]),
                Self.string(Array("'/tmp/a".unicodeScalars) + body + ["b", "'"]))
        }
    }

    func test_quoteAndBackslashFollowedByCombiningOrJoiningScalars_areReplacedPerScalar() {
        for special: Unicode.Scalar in ["'", "\\"] {
            for following: Unicode.Scalar in ["\u{301}", "\u{20DD}", "\u{FE0F}", "\u{200D}"] {
                assertQuote(Self.string([special, following]), Self.string(["'"] + Self.quotedBody(special) + [following, "'"]))
            }
        }
    }

    func test_precomposedAndDecomposedInputs_keepTheirOwnScalars() {
        assertQuote("/tmp/caf\u{E9}", "'/tmp/caf\u{E9}'")
        assertQuote("/tmp/cafe\u{301}", "'/tmp/cafe\u{301}'")
    }

    private static let roundTripInputs: [String] = {
        var inputs = requiredResults.map(\.input)
        for scalar in unsafeAsciiScalars {
            inputs.append(string(Array("/tmp/a".unicodeScalars) + [scalar] + ["b"]))
        }
        for special: Unicode.Scalar in ["'", "\\"] {
            for following: Unicode.Scalar in ["\u{301}", "\u{20DD}", "\u{FE0F}", "\u{200D}"] {
                inputs.append(string(Array("/tmp/".unicodeScalars) + [special, following, "x"]))
            }
        }
        inputs += [
            "/tmp/a\nb\nc", "/tmp/a\rb", "/tmp/a\r\nb", "/tmp/a\tb", "/tmp/a^b", "/tmp/^a", "/tmp/a~b", "/tmp/a=b",
            "/tmp/a%b", "/tmp/a!b", "/tmp/!!", "/tmp/a!$", "/tmp/a#b", "/tmp/a*b", "/tmp/a?b", "/tmp/a[b",
            "/tmp/end\\", "~", "~/x", "~root", "=ls", "=", "/tmp/caf\u{E9}", "/tmp/cafe\u{301}", "/tmp/\u{1F600}",
            "/Users/me/日本語のファイル名.txt", "/tmp/it's a \"test\" $HOME `id` $(id) {a,b} <x> | y & z ; w",
            "/tmp/'\\'\\\\''", "-n", "--",
        ]
        return inputs
    }()

    private func runScript(shell: String, arguments: [String], script: String, home: String, stdin: Bool = false) throws -> Data {
        let scriptURL = URL(fileURLWithPath: home).appendingPathComponent("script-\(UUID().uuidString).sh")
        try Data(script.utf8).write(to: scriptURL)
        defer { try? FileManager.default.removeItem(at: scriptURL) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        if stdin {
            process.arguments = arguments
            process.standardInput = try FileHandle(forReadingFrom: scriptURL)
        } else {
            process.arguments = arguments + [scriptURL.path]
            process.standardInput = FileHandle.nullDevice
        }
        process.currentDirectoryURL = URL(fileURLWithPath: home)
        process.environment = [
            "HOME": home,
            "XDG_CONFIG_HOME": home + "/.config",
            "XDG_DATA_HOME": home + "/.local/share",
            "PATH": "/usr/bin:/bin",
            "LC_ALL": "en_US.UTF-8",
        ]
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = DispatchWorkItem { [process] in
            if process.isRunning { process.interrupt(); process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.childShellTimeout, execute: deadline)
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()
        if process.terminationReason == .uncaughtSignal {
            throw ChildShellTimedOut(shell: shell, arguments: arguments)
        }
        return data
    }

    private static let childShellTimeout: TimeInterval = 20

    private struct ChildShellTimedOut: Error, CustomStringConvertible {
        let shell: String
        let arguments: [String]
        var description: String { "\(shell) \(arguments) was killed by a signal or did not finish within \(childShellTimeout)s" }
    }

    private func placedInHome(_ input: String, home: String) -> String {
        input.hasPrefix("/tmp/") ? home + "/" + input.dropFirst("/tmp/".count) : input
    }

    private func makeHome() throws -> String {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShellPathQuotingTests-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        for name in ["ab", "a^b", "a~b", "a=b", "a%b", "a-b", "ac", "x", "a\nb", "!-1", "!#"] {
            FileManager.default.createFile(atPath: home + "/" + name, contents: nil)
        }
        return home
    }

    private func assertRoundTrip(shell: String, arguments: [String], prelude: String = "", file: StaticString = #filePath, line: UInt = #line) throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(atPath: home) }
        for input in Self.roundTripInputs.map({ placedInHome($0, home: home) }) {
            let quoted = ShellPathQuoting.quote(input)
            let output = try runScript(shell: shell, arguments: arguments, script: prelude + "printf %s " + quoted, home: home)
            XCTAssertEqual(
                Array(output), Array(input.utf8),
                "\(shell) \(arguments) read \(quoted.debugDescription) back as \(String(decoding: output, as: UTF8.self).debugDescription), not \(input.debugDescription)",
                file: file, line: line)
        }
    }

    private func locateFish() -> String? {
        let inherited = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in ["/opt/homebrew/bin", "/usr/local/bin"] + inherited.split(separator: ":").map(String.init) {
            let candidate = dir + "/fish"
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    func test_zshReadsTheQuotedPathBackAsTheInput() throws {
        try assertRoundTrip(shell: "/bin/zsh", arguments: ["-f"])
    }

    func test_zshWithExtendedGlobReadsTheQuotedPathBackAsTheInput() throws {
        try assertRoundTrip(shell: "/bin/zsh", arguments: ["-f"], prelude: "setopt extendedglob\n")
    }

    func test_bashReadsTheQuotedPathBackAsTheInput() throws {
        try assertRoundTrip(shell: "/bin/bash", arguments: ["--norc", "--noprofile"])
    }

    func test_fishReadsTheQuotedPathBackAsTheInput() throws {
        guard let fish = locateFish() else { throw XCTSkip("fish is not installed on this host") }
        try assertRoundTrip(shell: fish, arguments: ["--no-config"])
    }

    private static let bangPaths = ["/tmp/a!b", "/tmp/!!", "/tmp/a!$", "/tmp/!-1", "/tmp/a!'b", "/tmp/!#"]

    private func assertBangStaysLiteralWithHistoryExpansion(shell: String, arguments: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(atPath: home) }
        let historyProbe = "echo first\nprintf '%s|' \"x!!y\"\n"
        let expectedProbe = Array("first\nxecho firsty|".utf8)
        for path in Self.bangPaths.map({ placedInHome($0, home: home) }) {
            let quoted = ShellPathQuoting.quote(path)
            let output = try runScript(
                shell: shell, arguments: arguments, script: historyProbe + "printf %s " + quoted + "\n", home: home, stdin: true)
            XCTAssertEqual(
                Array(output), expectedProbe + Array(path.utf8),
                "\(shell) -i with history expansion read \(quoted.debugDescription) as \(String(decoding: output, as: UTF8.self).debugDescription)",
                file: file, line: line)
        }
    }

    func test_interactiveZshWithHistoryExpansion_keepsBangLiteral() throws {
        try assertBangStaysLiteralWithHistoryExpansion(shell: "/bin/zsh", arguments: ["-f", "-i"])
    }

    func test_interactiveBashWithHistoryExpansion_keepsBangLiteral() throws {
        try assertBangStaysLiteralWithHistoryExpansion(shell: "/bin/bash", arguments: ["--norc", "--noprofile", "-i"])
    }
}

final class TerminalDropDelegateInsertionTextTests: XCTestCase {
    private func assertInsertion(_ paths: [String], _ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(
            TerminalDropDelegate.insertionText(forPaths: paths).unicodeScalars.map(\.value),
            expected.unicodeScalars.map(\.value), file: file, line: line)
    }

    func test_plainPath_isInsertedUnchanged() {
        assertInsertion(["/Users/me/notes.txt"], "/Users/me/notes.txt")
    }

    func test_pathsAreQuotedAndJoinedWithOneSpace_inTheGivenOrder() {
        assertInsertion(["/tmp/my file", "/tmp/it's"], "'/tmp/my file' '/tmp/it'\\''s'")
        assertInsertion(["/tmp/it's", "/tmp/my file"], "'/tmp/it'\\''s' '/tmp/my file'")
    }

    func test_noPaths_givesEmptyText() {
        assertInsertion([], "")
    }
}
