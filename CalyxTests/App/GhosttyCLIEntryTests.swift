import XCTest
@testable import Calyx

final class GhosttyCLIInvocationNameTests: XCTestCase {
    func test_bareGhostty_isCLIInvocation() {
        XCTAssertTrue(GhosttyCLIEntry.isGhosttyCLIInvocation(argv0: "ghostty"))
    }

    func test_absoluteGhosttyPath_isCLIInvocation() {
        XCTAssertTrue(GhosttyCLIEntry.isGhosttyCLIInvocation(argv0: "/a/b/ghostty"))
    }

    func test_bareCalyx_isNotCLIInvocation() {
        XCTAssertFalse(GhosttyCLIEntry.isGhosttyCLIInvocation(argv0: "Calyx"))
    }

    func test_bundledCalyxPath_isNotCLIInvocation() {
        XCTAssertFalse(GhosttyCLIEntry.isGhosttyCLIInvocation(argv0: "/x/Calyx.app/Contents/MacOS/Calyx"))
    }

    func test_ghosttyPrefixedName_isNotCLIInvocation() {
        XCTAssertFalse(GhosttyCLIEntry.isGhosttyCLIInvocation(argv0: "ghostty-foo"))
    }

    func test_empty_isNotCLIInvocation() {
        XCTAssertFalse(GhosttyCLIEntry.isGhosttyCLIInvocation(argv0: ""))
    }
}

final class GhosttyCLIBundledLinkTests: XCTestCase {
    private struct ChildResult {
        let exitCode: Int32
        let output: String
    }

    private struct LinkMissing: Error {
        let path: String
    }

    private var macOSFolder: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
    }

    private var ghosttyLinkURL: URL {
        macOSFolder.appendingPathComponent("ghostty")
    }

    func test_ghosttyLink_isRelativeSymlinkToAppExecutable() throws {
        let destination = try FileManager.default.destinationOfSymbolicLink(atPath: ghosttyLinkURL.path)
        let executableName = try XCTUnwrap(Bundle.main.executableURL).lastPathComponent
        XCTAssertEqual(destination, executableName)
    }

    func test_version_exitsZeroAndPrintsLibghosttyVersion() throws {
        let info = GhosttyFFI.info()
        let version = try XCTUnwrap(info.version.map { String(cString: $0) }).prefix(Int(info.version_len))
        let result = try runGhostty(["+version"])
        XCTAssertEqual(result.exitCode, 0, result.output)
        XCTAssertTrue(result.output.contains(String(version)), result.output)
    }

    func test_sshVersion_exitsZeroAndReportsOpenSSH() throws {
        let result = try runGhostty(["+ssh", "--forward-env=false", "--terminfo=false", "--", "-V"])
        XCTAssertEqual(result.exitCode, 0, result.output)
        XCTAssertTrue(result.output.contains("OpenSSH"), result.output)
    }

    func test_noArguments_exitsWithUsageCode() throws {
        let result = try runGhostty([])
        XCTAssertEqual(result.exitCode, 64, result.output)
    }

    private func runGhostty(_ arguments: [String]) throws -> ChildResult {
        let attributes = try FileManager.default.attributesOfItem(atPath: ghosttyLinkURL.path)
        guard attributes[.type] as? FileAttributeType == .typeSymbolicLink else {
            throw LinkMissing(path: ghosttyLinkURL.path)
        }

        let process = Process()
        process.executableURL = ghosttyLinkURL
        process.arguments = arguments
        // The test host's environment carries Claude session variables,
        // dyld injection (DYLD_INSERT_LIBRARIES, DYLD_FRAMEWORK_PATH) and
        // XCTest plumbing (XCTestBundlePath, XCTestConfigurationFilePath,
        // XCInjectBundle, XCInjectBundleInto). None of it belongs in the
        // child: the dyld and XCTest entries would load the test runtime
        // into the standalone ghostty binary.
        let hostOnlyPrefixes = ["CLAUDE", "DYLD_", "XCTest", "XCInject"]
        process.environment = ProcessInfo.processInfo.environment.filter { entry in
            !hostOnlyPrefixes.contains { entry.key.hasPrefix($0) }
        }
        let outputFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("ghostty-cli-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: outputFile.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: outputFile) }
        let handle = try FileHandle(forWritingTo: outputFile)
        process.standardOutput = handle
        process.standardError = handle
        process.standardInput = FileHandle.nullDevice

        let exited = expectation(description: "ghostty child exited")
        process.terminationHandler = { _ in exited.fulfill() }
        try process.run()
        let waitResult = XCTWaiter().wait(for: [exited], timeout: 5)
        if waitResult != .completed {
            kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
            try handle.close()
            XCTFail("ghostty \(arguments) did not exit within 5 seconds")
        } else {
            try handle.close()
        }
        let output = try String(contentsOf: outputFile, encoding: .utf8)
        return ChildResult(exitCode: process.terminationStatus, output: output)
    }
}
