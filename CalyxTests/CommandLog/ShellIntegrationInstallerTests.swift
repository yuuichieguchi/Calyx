import XCTest
@testable import Calyx

final class ShellIntegrationInstallerTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShellIntegrationInstallerTests-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        tempDir = nil
        super.tearDown()
    }

    private var installRoot: URL { tempDir.appendingPathComponent("shell-integration") }

    private var fishBodyWithTestMarker: String {
        ShellIntegrationInstaller.fishIntegrationBody(markerPath: ShellIntegrationInstaller.trackingMarkerPath(in: installRoot).path)
    }

    func test_install_writesThreeFilesWithExactBodiesAt0644() throws {
        _ = try ShellIntegrationInstaller.install(toDirectory: installRoot)

        let paths: [(URL, String)] = [
            (ShellIntegrationInstaller.zshenvPath(in: installRoot), ShellIntegrationInstaller.zshenvBody),
            (ShellIntegrationInstaller.calyxZshPath(in: installRoot), ShellIntegrationInstaller.calyxZshBody),
            (ShellIntegrationInstaller.fishIntegrationPath(in: installRoot), ShellIntegrationInstaller.fishIntegrationBody(markerPath: ShellIntegrationInstaller.trackingMarkerPath(in: installRoot).path)),
        ]

        for (path, expectedBody) in paths {
            let content = try String(contentsOf: path, encoding: .utf8)
            XCTAssertEqual(content, expectedBody, "\(path.lastPathComponent) must be written verbatim")

            let attrs = try FileManager.default.attributesOfItem(atPath: path.path)
            let permissions = (attrs[.posixPermissions] as? NSNumber)?.intValue
            XCTAssertEqual(
                permissions, 0o644,
                "\(path.lastPathComponent) is sourced, never executed directly -- 0644, not AgentHookScript's 0755"
            )
        }
    }

    func test_install_idempotent_reinstallOverwritesWithSameContent() throws {
        _ = try ShellIntegrationInstaller.install(toDirectory: installRoot)
        _ = try ShellIntegrationInstaller.install(toDirectory: installRoot)

        let content = try String(
            contentsOf: ShellIntegrationInstaller.zshenvPath(in: installRoot), encoding: .utf8
        )
        XCTAssertEqual(content, ShellIntegrationInstaller.zshenvBody,
                       "reinstalling must overwrite with the same fixed body, not append or duplicate")
    }

    func test_install_reinstallWithIdenticalContent_restoresDriftedMode() throws {
        _ = try ShellIntegrationInstaller.install(toDirectory: installRoot)

        let zshenvPath = ShellIntegrationInstaller.zshenvPath(in: installRoot)
        XCTAssertEqual(chmod(zshenvPath.path, 0o600), 0, "precondition: simulate mode drift outside install()")

        var statBefore = stat()
        XCTAssertEqual(stat(zshenvPath.path, &statBefore), 0)
        XCTAssertEqual(statBefore.st_mode & ~S_IFMT, 0o600, "precondition: mode must actually be drifted")

        _ = try ShellIntegrationInstaller.install(toDirectory: installRoot)

        var statAfter = stat()
        XCTAssertEqual(stat(zshenvPath.path, &statAfter), 0)
        XCTAssertEqual(statAfter.st_mode & ~S_IFMT, 0o644,
                       "a reinstall with byte-identical content must still restore the drifted mode to 0644")
    }

    func test_install_returnsTheRootDirectory() throws {
        let returned = try ShellIntegrationInstaller.install(toDirectory: installRoot)
        XCTAssertEqual(
            returned.path, installRoot.path,
            "install must return the root directory unchanged, so callers can chain straight into " +
            "CalyxShellIntegrationEnvironment.apply(rootDirectory:)"
        )
    }

    func test_isInstalled_reflectsInstallState() throws {
        XCTAssertFalse(ShellIntegrationInstaller.isInstalled(inDirectory: installRoot),
                       "nothing installed yet -- must not be reported as installed")

        _ = try ShellIntegrationInstaller.install(toDirectory: installRoot)

        XCTAssertTrue(ShellIntegrationInstaller.isInstalled(inDirectory: installRoot),
                      "after install, all three files exist -- must be reported as installed")

        try ShellIntegrationInstaller.remove(fromDirectory: installRoot)

        XCTAssertFalse(ShellIntegrationInstaller.isInstalled(inDirectory: installRoot),
                       "after remove, must no longer be reported as installed")
    }

    func test_remove_deletesAllThreeInstalledFiles() throws {
        _ = try ShellIntegrationInstaller.install(toDirectory: installRoot)

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: ShellIntegrationInstaller.zshenvPath(in: installRoot).path),
            "precondition: install must create zsh/.zshenv"
        )

        try ShellIntegrationInstaller.remove(fromDirectory: installRoot)

        for path in [
            ShellIntegrationInstaller.zshenvPath(in: installRoot),
            ShellIntegrationInstaller.calyxZshPath(in: installRoot),
            ShellIntegrationInstaller.fishIntegrationPath(in: installRoot),
        ] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: path.path),
                           "\(path.lastPathComponent) must be deleted by remove()")
        }
    }

    func test_install_symlinkAtZshenvDestination_followsAndOverwritesRealFileKeepingLinkIntact() throws {
        let zshDir = installRoot.appendingPathComponent("zsh")
        try FileManager.default.createDirectory(at: zshDir, withIntermediateDirectories: true)
        let realFile = tempDir.appendingPathComponent("real-zshenv")
        FileManager.default.createFile(atPath: realFile.path, contents: Data("# stale content".utf8))
        let destinationPath = zshDir.appendingPathComponent(".zshenv")
        try FileManager.default.createSymbolicLink(at: destinationPath, withDestinationURL: realFile)

        _ = try ShellIntegrationInstaller.install(toDirectory: installRoot)

        let realContent = try String(contentsOf: realFile, encoding: .utf8)
        XCTAssertEqual(realContent, ShellIntegrationInstaller.zshenvBody,
                       "install() must overwrite the real file reached through the symlink")

        let attrsAfter = try FileManager.default.attributesOfItem(atPath: destinationPath.path)
        XCTAssertEqual(attrsAfter[.type] as? FileAttributeType, .typeSymbolicLink,
                       "the symlink at .zshenv's destination path must survive the install")
    }

    func test_remove_symlinkAtZshenvDestination_removesRealFileKeepingLinkIntact() throws {
        let zshDir = installRoot.appendingPathComponent("zsh")
        try FileManager.default.createDirectory(at: zshDir, withIntermediateDirectories: true)
        let realFile = tempDir.appendingPathComponent("real-zshenv")
        FileManager.default.createFile(atPath: realFile.path, contents: Data(ShellIntegrationInstaller.zshenvBody.utf8))
        let destinationPath = zshDir.appendingPathComponent(".zshenv")
        try FileManager.default.createSymbolicLink(at: destinationPath, withDestinationURL: realFile)

        try ShellIntegrationInstaller.remove(fromDirectory: installRoot)

        XCTAssertFalse(FileManager.default.fileExists(atPath: realFile.path),
                       "remove() must delete the real file reached through the symlink")
        let attrsAfter = try FileManager.default.attributesOfItem(atPath: destinationPath.path)
        XCTAssertEqual(attrsAfter[.type] as? FileAttributeType, .typeSymbolicLink,
                       "the symlink itself must survive remove() (now dangling)")
    }

    private func syntaxCheckExitCode(interpreter: String, body: String) throws -> Int32 {
        let scriptFile = tempDir.appendingPathComponent("syntax-check-\(UUID().uuidString)")
        try body.write(to: scriptFile, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: scriptFile) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: interpreter)
        process.arguments = ["-n", scriptFile.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    func test_zshenvBody_isNonEmptyAndPassesZshSyntaxCheck() throws {
        XCTAssertFalse(ShellIntegrationInstaller.zshenvBody.isEmpty,
                       "zshenvBody must contain the real ZDOTDIR-restore/source chain")

        let exitCode = try syntaxCheckExitCode(interpreter: "/bin/zsh", body: ShellIntegrationInstaller.zshenvBody)
        XCTAssertEqual(exitCode, 0, "zshenvBody must be syntactically valid zsh (`zsh -n`)")
    }

    func test_calyxZshBody_isNonEmptyAndPassesZshSyntaxCheck() throws {
        XCTAssertFalse(ShellIntegrationInstaller.calyxZshBody.isEmpty,
                       "calyxZshBody must contain the real preexec/precmd hook registration")

        let exitCode = try syntaxCheckExitCode(interpreter: "/bin/zsh", body: ShellIntegrationInstaller.calyxZshBody)
        XCTAssertEqual(exitCode, 0, "calyxZshBody must be syntactically valid zsh (`zsh -n`)")
    }

    func test_fishIntegrationBody_isNonEmptyAndPassesFishSyntaxCheck() throws {
        XCTAssertFalse(fishBodyWithTestMarker.isEmpty,
                       "fishIntegrationBody must contain the real fish integration")

        guard let fishPath = try locateExecutable(named: "fish") else {
            throw XCTSkip("fish is not installed on this host")
        }

        let exitCode = try syntaxCheckExitCode(interpreter: fishPath, body: fishBodyWithTestMarker)
        XCTAssertEqual(exitCode, 0, "fishIntegrationBody must be syntactically valid fish (`fish -n`)")
    }

    func test_calyxZshBody_readsEndpointPathFromCalyxEndpointFileWithLiteralFallback() {
        XCTAssertTrue(
            ShellIntegrationInstaller.calyxZshBody.contains(
                "local endpoint_file=\"${CALYX_ENDPOINT_FILE:-\(AgentEndpointFile.shellFallbackPath)}\""
            ),
            "calyxZshBody must read CALYX_ENDPOINT_FILE (injected by GhosttySurfaceController, scoped " +
            "to wherever Calyx actually wrote agent-endpoint.json), falling back to the literal " +
            "$HOME-relative path for a pane launched before that injection existed"
        )
    }

    func test_fishIntegrationBody_readsEndpointPathFromCalyxEndpointFileWithLiteralFallback() {
        let body = fishBodyWithTestMarker
        XCTAssertTrue(body.contains("set -l endpoint_file \"$CALYX_ENDPOINT_FILE\""),
                     "fishIntegrationBody must first try CALYX_ENDPOINT_FILE (injected by " +
                     "GhosttySurfaceController); fish has no ${VAR:-default}, so it needs its own " +
                     "explicit fallback step")
        XCTAssertTrue(
            body.contains(
                "test -n \"$endpoint_file\"; or set endpoint_file \"\(AgentEndpointFile.shellFallbackPath)\""
            ),
            "fishIntegrationBody must fall back to the literal $HOME-relative path when " +
            "CALYX_ENDPOINT_FILE is unset, mirroring the existing surface_id fallback shape"
        )
    }

    private func locateExecutable(named name: String) throws -> String? {
        let inheritedPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let widenedPath = (["/opt/homebrew/bin", "/usr/local/bin"] + inheritedPath.split(separator: ":").map(String.init))
            .joined(separator: ":")
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = widenedPath

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        process.arguments = [name]
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let path = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (path?.isEmpty ?? true) ? nil : path
    }

    private var curlLogPath: URL { tempDir.appendingPathComponent("curl.log") }

    private func installStubCurl() throws -> URL {
        let binDir = tempDir.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        let stub = """
        #!/bin/sh
        echo "$@" >> "\(curlLogPath.path)"
        exit 0
        """
        let stubPath = binDir.appendingPathComponent("curl")
        try stub.write(to: stubPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stubPath.path)
        return binDir
    }

    @discardableResult
    private func runInteractiveZsh(command: String, extraEnv: [String: String]) throws -> Int32 {
        let stubBinDir = try installStubCurl()
        let inheritedPath = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/local/bin"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-i"]
        var env: [String: String] = [
            "HOME": tempDir.path,
            "PATH": "\(stubBinDir.path):\(inheritedPath)",
            "ZDOTDIR": ShellIntegrationInstaller.zshenvPath(in: installRoot).deletingLastPathComponent().path,
        ]
        for (key, value) in extraEnv { env[key] = value }
        process.environment = env
        let stdinPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        try process.run()
        let stdinScript = stdinScript(forCommand: command)
        if let data = stdinScript.data(using: .utf8), !data.isEmpty {
            try stdinPipe.fileHandleForWriting.write(contentsOf: data)
        }
        try stdinPipe.fileHandleForWriting.close()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private func stdinScript(forCommand command: String) -> String {
        let exitSuffix = "; exit"
        if command == "exit" {
            return ""
        }
        if command.hasSuffix(exitSuffix) {
            return String(command.dropLast(exitSuffix.count)) + "\n"
        }
        return command + "\n"
    }

    private func waitForCurlLogLines(minCount: Int, timeout: TimeInterval = 2.0) async -> [String] {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let lines = currentCurlLogLines()
            if lines.count >= minCount { return lines }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return currentCurlLogLines()
    }

    private func currentCurlLogLines() -> [String] {
        guard let content = try? String(contentsOf: curlLogPath, encoding: .utf8) else { return [] }
        return content.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    private func jsonBody(fromCurlLogLine line: String) -> [String: Any]? {
        guard let start = line.firstIndex(of: "{"), let end = line.lastIndex(of: "}"), start < end else { return nil }
        guard let data = line[start...end].data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func writeFixtureEndpoint(port: Int, token: String) throws {
        let appSupportDir = tempDir.appendingPathComponent("Library/Application Support/Calyx")
        try writeTestEndpointFile(port: port, token: token, wakeProofKey: IPCWakeProofKey.random(), directory: appSupportDir.path)
    }

    func test_realZshSession_singleCommand_postsMatchingStartAndEndEvents() async throws {
        try installWithTrackingOn()
        let fixturePort = Int.random(in: 49_152...65_000)
        let fixtureToken = "shell-integration-test-token"
        try writeFixtureEndpoint(port: fixturePort, token: fixtureToken)
        let surfaceID = UUID()

        try runInteractiveZsh(command: "true; exit", extraEnv: ["CALYX_SURFACE_ID": surfaceID.uuidString])

        let lines = await waitForCurlLogLines(minCount: 2)
        XCTAssertGreaterThanOrEqual(
            lines.count, 2,
            "a single `true` command run interactively must post exactly a start and an end event -- " +
            "found \(lines.count)"
        )

        let startLine = try XCTUnwrap(lines.first { $0.contains("\"phase\":\"start\"") },
                                      "must log one curl invocation whose body has phase=start")
        let endLine = try XCTUnwrap(lines.first { $0.contains("\"phase\":\"end\"") },
                                    "must log one curl invocation whose body has phase=end")

        XCTAssertTrue(startLine.contains("Bearer \(fixtureToken)"),
                     "the start POST's Authorization header must carry the fixture token")
        XCTAssertTrue(startLine.contains("http://127.0.0.1:\(fixturePort)/command-event"),
                     "the start POST must target the fixture endpoint's own port")
        XCTAssertTrue(startLine.contains("X-Calyx-Surface-ID: \(surfaceID.uuidString)"),
                     "the start POST must carry the CALYX_SURFACE_ID as X-Calyx-Surface-ID")

        let startBody = try XCTUnwrap(jsonBody(fromCurlLogLine: startLine), "start POST body must be valid JSON")
        let endBody = try XCTUnwrap(jsonBody(fromCurlLogLine: endLine), "end POST body must be valid JSON")

        let startCmdID = try XCTUnwrap(startBody["cmd_id"] as? String)
        let endCmdID = try XCTUnwrap(endBody["cmd_id"] as? String)
        XCTAssertEqual(startCmdID, endCmdID, "the start and end events for one command must share the same cmd_id")

        let commandB64 = try XCTUnwrap(startBody["command_b64"] as? String)
        let decodedCommand = try XCTUnwrap(Data(base64Encoded: commandB64).flatMap { String(data: $0, encoding: .utf8) })
        XCTAssertEqual(decodedCommand, "true", "command_b64 must decode to the exact command text")

        let exitCode = try XCTUnwrap(endBody["exit_code"] as? Int)
        XCTAssertEqual(exitCode, 0, "`true` exits 0")

        let nowMillis = Date().timeIntervalSince1970 * 1000
        for body in [startBody, endBody] {
            let ts = try XCTUnwrap((body["ts"] as? NSNumber)?.doubleValue, "ts must be present and numeric")
            XCTAssertTrue(
                ts > nowMillis - 60_000 && ts < nowMillis + 5_000,
                "ts must be a plausible epoch-millisecond value close to \"now\", got \(ts) vs now \(nowMillis)"
            )
        }
    }

    func test_realZshSession_nonZeroExitCommand_postsMatchingExitCode() async throws {
        try installWithTrackingOn()
        try writeFixtureEndpoint(port: Int.random(in: 49_152...65_000), token: "unused-token")
        let surfaceID = UUID()

        try runInteractiveZsh(command: "(exit 3); exit", extraEnv: ["CALYX_SURFACE_ID": surfaceID.uuidString])

        let lines = await waitForCurlLogLines(minCount: 2)
        let endLine = try XCTUnwrap(lines.first { $0.contains("\"phase\":\"end\"") },
                                    "must log one curl invocation whose body has phase=end")
        let endBody = try XCTUnwrap(jsonBody(fromCurlLogLine: endLine), "end POST body must be valid JSON")
        let exitCode = try XCTUnwrap(endBody["exit_code"] as? Int)
        XCTAssertEqual(exitCode, 3, "the end event's exit_code must be the command's real, non-zero exit status")
    }

    func test_realZshSession_emptyInteraction_postsNothing() async throws {
        try installWithTrackingOn()
        try writeFixtureEndpoint(port: Int.random(in: 49_152...65_000), token: "unused-token")
        let sanitySurfaceID = UUID()

        try runInteractiveZsh(command: "true; exit", extraEnv: ["CALYX_SURFACE_ID": sanitySurfaceID.uuidString])
        let sanityLines = await waitForCurlLogLines(minCount: 2)
        guard sanityLines.count >= 2 else {
            XCTFail("precondition: a real command must post both a start and an end event")
            return
        }

        try FileManager.default.removeItem(at: curlLogPath)
        let surfaceID = UUID()

        try runInteractiveZsh(command: "exit", extraEnv: ["CALYX_SURFACE_ID": surfaceID.uuidString])

        let lines = await waitForCurlLogLines(minCount: 1, timeout: 0.5)
        XCTAssertTrue(lines.isEmpty,
                     "an empty Enter (no preexec fired) must never post an end event -- found \(lines.count)")
    }

    func test_realZshSession_surfaceAndSessionIDBothUnset_postsNothing() async throws {
        try installWithTrackingOn()
        try writeFixtureEndpoint(port: Int.random(in: 49_152...65_000), token: "unused-token")
        let sanitySurfaceID = UUID()

        try runInteractiveZsh(command: "true; exit", extraEnv: ["CALYX_SURFACE_ID": sanitySurfaceID.uuidString])
        let sanityLines = await waitForCurlLogLines(minCount: 2)
        guard sanityLines.count >= 2 else {
            XCTFail("precondition: a real command must post both a start and an end event")
            return
        }

        try FileManager.default.removeItem(at: curlLogPath)

        try runInteractiveZsh(command: "true; exit", extraEnv: [:])

        let lines = await waitForCurlLogLines(minCount: 1, timeout: 0.5)
        XCTAssertTrue(lines.isEmpty,
                     "with both CALYX_SURFACE_ID and CALYX_SESSION_ID unset (a plain, non-Calyx zsh), " +
                     "the hooks must never post -- found \(lines.count)")
    }

    func test_realZshSession_restoresOriginalZdotdirAndSourcesItsZshenv() async throws {
        try installWithTrackingOn()

        let userZdotdir = tempDir.appendingPathComponent("user-zdotdir")
        try FileManager.default.createDirectory(at: userZdotdir, withIntermediateDirectories: true)
        let markerLog = tempDir.appendingPathComponent("marker.log")
        let zdotdirLog = tempDir.appendingPathComponent("zdotdir.log")
        let markerZshenv = """
        echo MARKER_SOURCED >> "\(markerLog.path)"
        """
        try markerZshenv.write(to: userZdotdir.appendingPathComponent(".zshenv"), atomically: true, encoding: .utf8)

        try runInteractiveZsh(
            command: "echo \"$ZDOTDIR\" > \"\(zdotdirLog.path)\"; exit",
            extraEnv: ["CALYX_ZSH_ZDOTDIR": userZdotdir.path]
        )

        let loggedZdotdir = (try? String(contentsOf: zdotdirLog, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(
            loggedZdotdir, userZdotdir.path,
            "Calyx's own .zshenv must restore ZDOTDIR to the user's original value from CALYX_ZSH_ZDOTDIR " +
            "before anything else runs"
        )

        let markerContent = try? String(contentsOf: markerLog, encoding: .utf8)
        XCTAssertEqual(
            markerContent?.trimmingCharacters(in: .whitespacesAndNewlines), "MARKER_SOURCED",
            "once ZDOTDIR is restored, the user's own real .zshenv (at the restored ZDOTDIR) must be sourced"
        )
    }

    @discardableResult
    private func runFishDirectPreexec(
        fishPath: String, command: String, extraEnv: [String: String]
    ) throws -> (stdout: String, stderr: String) {
        try installWithTrackingOn()
        let stubBinDir = try installStubCurl()
        let inheritedPath = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/local/bin"
        let fishIntegrationFile = ShellIntegrationInstaller.fishIntegrationPath(in: installRoot)

        let script = """
        source \(fishIntegrationFile.path)
        emit fish_preexec "\(command)"
        echo "ACTIVE=$_calyx_cmd_active"
        sleep 1
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: fishPath)
        process.arguments = ["-i", "-c", script]
        var env: [String: String] = [
            "HOME": tempDir.path,
            "PATH": "\(stubBinDir.path):\(inheritedPath)",
        ]
        for (key, value) in extraEnv { env[key] = value }
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return (
            String(data: stdoutData, encoding: .utf8) ?? "",
            String(data: stderrData, encoding: .utf8) ?? ""
        )
    }

    func test_realFishSession_multiLineCommand_setsTrackingStateAndPostsStartWithoutError() async throws {
        guard let fishPath = try locateExecutable(named: "fish") else {
            throw XCTSkip("fish is not installed on this host")
        }
        try writeFixtureEndpoint(port: Int.random(in: 49_152...65_000), token: "unused-token")

        let (stdout, stderr) = try runFishDirectPreexec(
            fishPath: fishPath,
            command: "echo hello\necho world",
            extraEnv: ["CALYX_SESSION_ID": UUID().uuidString]
        )

        XCTAssertFalse(
            stderr.contains("unexpected argument"),
            "a multi-line $argv[1] must not trip the whitespace-only guard's `test` call -- stderr: \(stderr)"
        )
        XCTAssertTrue(
            stdout.contains("ACTIVE=1"),
            "a real (non-whitespace) multi-line command must still set _calyx_cmd_active -- stdout: \(stdout)"
        )

        let lines = await waitForCurlLogLines(minCount: 1)
        XCTAssertTrue(
            lines.contains { $0.contains("\"phase\":\"start\"") },
            "the multi-line command must still post a start event -- curl log: \(lines)"
        )
    }

    func test_realFishSession_whitespaceOnlyCommand_postsNothingAndLeavesTrackingInactive() async throws {
        guard let fishPath = try locateExecutable(named: "fish") else {
            throw XCTSkip("fish is not installed on this host")
        }
        try writeFixtureEndpoint(port: Int.random(in: 49_152...65_000), token: "unused-token")

        let (stdout, stderr) = try runFishDirectPreexec(
            fishPath: fishPath,
            command: "   ",
            extraEnv: ["CALYX_SESSION_ID": UUID().uuidString]
        )

        XCTAssertFalse(stderr.contains("unexpected argument"), "stderr: \(stderr)")
        XCTAssertFalse(
            stdout.contains("ACTIVE=1"),
            "a whitespace-only $argv[1] must return before setting _calyx_cmd_active -- stdout: \(stdout)"
        )

        let lines = await waitForCurlLogLines(minCount: 1, timeout: 0.5)
        XCTAssertTrue(lines.isEmpty, "a whitespace-only $argv[1] must never post an event -- found \(lines)")
    }

    private func fishPostexecFunctionBody() throws -> String {
        let body = fishBodyWithTestMarker
        let pattern = #"function _calyx_postexec --on-event fish_postexec\n(.*?)\nend"#
        let regex = try NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
        let range = NSRange(body.startIndex..., in: body)
        let match = try XCTUnwrap(
            regex.firstMatch(in: body, range: range),
            "fishIntegrationBody must define `function _calyx_postexec --on-event fish_postexec ... end`"
        )
        let bodyRange = try XCTUnwrap(Range(match.range(at: 1), in: body))
        return String(body[bodyRange])
    }

    private func zshPrecmdFunctionBody() throws -> String {
        let body = ShellIntegrationInstaller.calyxZshBody
        let pattern = #"_calyx_precmd\(\) \{\n(.*?)\n\}"#
        let regex = try NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
        let range = NSRange(body.startIndex..., in: body)
        let match = try XCTUnwrap(
            regex.firstMatch(in: body, range: range),
            "calyxZshBody must define `_calyx_precmd() { ... }`"
        )
        let bodyRange = try XCTUnwrap(Range(match.range(at: 1), in: body))
        return String(body[bodyRange])
    }

    func test_fishIntegrationBody_postexec_consultsJobsForAStoppedState() throws {
        let postexecBody = try fishPostexecFunctionBody()

        XCTAssertTrue(
            postexecBody.contains("jobs"),
            "_calyx_postexec must consult fish's own `jobs` builtin to detect a merely-suspended " +
            "(not exited) job -- fish has no --stopped filter, so jobs' own output must be inspected directly"
        )
        XCTAssertTrue(
            postexecBody.contains("stopped"),
            "_calyx_postexec must check jobs' own State column for its literal `stopped` value -- " +
            "the only value that distinguishes a suspended job from a running or absent one"
        )
    }

    func test_fishIntegrationBody_postexec_postsSuspendedFlagAndNeverOverwritesStatus() throws {
        let postexecBody = try fishPostexecFunctionBody()

        XCTAssertTrue(
            postexecBody.contains("suspended"),
            "_calyx_postexec must post a separate suspended flag when a stopped job is detected -- fish's own " +
            "$status cannot itself distinguish a suspend from the previous command's real exit code"
        )
        XCTAssertFalse(
            postexecBody.contains("146"),
            "_calyx_postexec must never substitute a stop-signal number into exit_code -- the real $status is " +
            "always posted as-is, with a suspend reported separately"
        )
    }

    func test_calyxZshBody_precmd_keepsRelayingRawStatusWithNoRedundantJobStateCheck() throws {
        let precmdBody = try zshPrecmdFunctionBody()

        XCTAssertTrue(
            precmdBody.contains("local code=$?"),
            "_calyx_precmd must keep relaying the shell's own raw $? unconditionally -- zsh already " +
            "reports 128 + signal natively for a suspended job (measured on a real pty), so it needs " +
            "no job-state check of its own"
        )
        XCTAssertFalse(
            precmdBody.contains("jobs"),
            "_calyx_precmd must not grow fish's own stopped-job detection -- that would duplicate " +
            "zsh's native 128+signal reporting for no benefit"
        )
    }

    @discardableResult
    private func runFishPostexecWithBackgroundJob(
        fishPath: String, stopJob: Bool, extraEnv: [String: String]
    ) throws -> (stdout: String, stderr: String) {
        try installWithTrackingOn()
        let stubBinDir = try installStubCurl()
        let inheritedPath = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/local/bin"
        let fishIntegrationFile = ShellIntegrationInstaller.fishIntegrationPath(in: installRoot)

        let stopStep = stopJob ? "kill -STOP $_calyx_test_job_pid" : "true"
        let script = """
        source \(fishIntegrationFile.path)
        emit fish_preexec "sleep 300"
        sleep 300 &
        set -g _calyx_test_job_pid $last_pid
        sleep 0.2
        \(stopStep)
        sleep 0.2
        emit fish_postexec "sleep 300"
        sleep 1
        kill -9 $_calyx_test_job_pid 2>/dev/null
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: fishPath)
        process.arguments = ["-i", "-c", script]
        var env: [String: String] = [
            "HOME": tempDir.path,
            "PATH": "\(stubBinDir.path):\(inheritedPath)",
        ]
        for (key, value) in extraEnv { env[key] = value }
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return (
            String(data: stdoutData, encoding: .utf8) ?? "",
            String(data: stderrData, encoding: .utf8) ?? ""
        )
    }

    func test_realFishSession_postexecWithStoppedJob_postsSuspendedFlagAndRawStatus() async throws {
        guard let fishPath = try locateExecutable(named: "fish") else {
            throw XCTSkip("fish is not installed on this host")
        }
        try writeFixtureEndpoint(port: Int.random(in: 49_152...65_000), token: "unused-token")

        let (_, stderr) = try runFishPostexecWithBackgroundJob(
            fishPath: fishPath, stopJob: true, extraEnv: ["CALYX_SESSION_ID": UUID().uuidString]
        )
        XCTAssertFalse(
            stderr.contains("Unknown command"), "stderr must not show a broken harness script -- stderr: \(stderr)"
        )

        let lines = await waitForCurlLogLines(minCount: 2)
        let endLine = try XCTUnwrap(
            lines.first { $0.contains("\"phase\":\"end\"") },
            "a stopped-job postexec must still post an end event -- curl log: \(lines)"
        )
        let endBody = try XCTUnwrap(jsonBody(fromCurlLogLine: endLine), "end POST body must be valid JSON")
        let exitCode = try XCTUnwrap(endBody["exit_code"] as? Int)
        XCTAssertEqual(
            exitCode, 0,
            "a stopped job must post the RAW $status (0, per emit's own reset -- see " +
            "runFishPostexecWithBackgroundJob's own doc comment), never a substituted stop-signal number"
        )
        XCTAssertEqual(
            endBody["suspended"] as? Bool, true,
            "a stopped (not exited) job must post a separate suspended:true flag -- fish's own $status cannot " +
            "itself distinguish a suspend from the previous command's real exit code"
        )
    }

    func test_realFishSession_postexecWithRunningJobOnly_postsRawExitCode() async throws {
        guard let fishPath = try locateExecutable(named: "fish") else {
            throw XCTSkip("fish is not installed on this host")
        }
        try writeFixtureEndpoint(port: Int.random(in: 49_152...65_000), token: "unused-token")

        let (_, stderr) = try runFishPostexecWithBackgroundJob(
            fishPath: fishPath, stopJob: false, extraEnv: ["CALYX_SESSION_ID": UUID().uuidString]
        )
        XCTAssertFalse(
            stderr.contains("Unknown command"), "stderr must not show a broken harness script -- stderr: \(stderr)"
        )

        let lines = await waitForCurlLogLines(minCount: 2)
        let endLine = try XCTUnwrap(
            lines.first { $0.contains("\"phase\":\"end\"") },
            "postexec must post an end event -- curl log: \(lines)"
        )
        let endBody = try XCTUnwrap(jsonBody(fromCurlLogLine: endLine), "end POST body must be valid JSON")
        let exitCode = try XCTUnwrap(endBody["exit_code"] as? Int)
        XCTAssertEqual(
            exitCode, 0,
            "a merely-backgrounded but still-RUNNING (never stopped) job must not trip the stop-signal " +
            "override -- only jobs' own `stopped` State should, not the mere presence of a background job"
        )
        XCTAssertNil(
            endBody["suspended"],
            "the suspended flag must be omitted entirely when nothing is stopped, not merely false -- only " +
            "jobs' own `stopped` State should ever add it"
        )
    }

    private func installWithTrackingOn() throws {
        _ = try ShellIntegrationInstaller.install(toDirectory: installRoot)
        try ShellIntegrationInstaller.createTrackingMarker(inDirectory: installRoot)
    }

    func test_trackingMarker_createThenRemove_togglesPresence() throws {
        _ = try ShellIntegrationInstaller.install(toDirectory: installRoot)
        XCTAssertFalse(ShellIntegrationInstaller.isTrackingMarkerPresent(inDirectory: installRoot), "install alone must not turn tracking on")

        try ShellIntegrationInstaller.createTrackingMarker(inDirectory: installRoot)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ShellIntegrationInstaller.trackingMarkerPath(in: installRoot).path))
        XCTAssertTrue(ShellIntegrationInstaller.isTrackingMarkerPresent(inDirectory: installRoot))

        try ShellIntegrationInstaller.removeTrackingMarker(inDirectory: installRoot)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ShellIntegrationInstaller.trackingMarkerPath(in: installRoot).path))
        try ShellIntegrationInstaller.removeTrackingMarker(inDirectory: installRoot)
    }

    func test_trackingMarkerPath_isInsideTheInstallDirectory() {
        XCTAssertTrue(ShellIntegrationInstaller.trackingMarkerPath(in: installRoot).path.hasPrefix(installRoot.path + "/"))
    }

    func test_installedFishScript_containsAbsoluteMarkerPathForItsInstallDirectory() throws {
        _ = try ShellIntegrationInstaller.install(toDirectory: installRoot)
        let fishScript = try String(contentsOf: ShellIntegrationInstaller.fishIntegrationPath(in: installRoot), encoding: .utf8)
        let markerPath = ShellIntegrationInstaller.trackingMarkerPath(in: installRoot).path

        XCTAssertTrue(markerPath.hasPrefix("/"))
        XCTAssertTrue(fishScript.contains(markerPath), "the installed fish script must embed \(markerPath)")
    }

    private func assertFishBody(markerPath: String, checksMarkerWith expectedCheck: String, file: StaticString = #filePath, line: UInt = #line) {
        let body = Data(ShellIntegrationInstaller.fishIntegrationBody(markerPath: markerPath).utf8)
        XCTAssertNotNil(body.range(of: Data(expectedCheck.utf8)),
                        "fish body for \(markerPath.debugDescription) must contain \(expectedCheck.debugDescription) scalar for scalar",
                        file: file, line: line)
    }

    func test_fishIntegrationBody_quotesMarkerPathPerScalar_requiredResult() {
        assertFishBody(markerPath: "'\u{301}", checksMarkerWith: "test -e '\\'\u{301}'")
    }

    func test_fishIntegrationBody_quotesBackslashAndQuoteWhateverScalarFollows() {
        assertFishBody(markerPath: "\\\u{301}", checksMarkerWith: "test -e '\\\\\u{301}'")
        assertFishBody(markerPath: "/a/it'\u{20DD}s\\\u{FE0F}x'\u{200D}", checksMarkerWith: "test -e '/a/it\\'\u{20DD}s\\\\\u{FE0F}x\\'\u{200D}'")
        assertFishBody(markerPath: "/plain/it's\\x", checksMarkerWith: "test -e '/plain/it\\'s\\\\x'")
    }

    private func runFishDefinesCalyxPost(fishPath: String, bodyFile: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: fishPath)
        process.arguments = ["--no-config", "-i", "-c", "source '\(bodyFile.path)'; and functions -q _calyx_post; and echo defined; or echo undefined"]
        process.environment = [
            "HOME": tempDir.path,
            "XDG_CONFIG_HOME": tempDir.appendingPathComponent(".config").path,
            "PATH": "/usr/bin:/bin",
            "LC_ALL": "en_US.UTF-8",
            "CALYX_SURFACE_ID": UUID().uuidString,
        ]
        let stdout = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func test_realFish_markerInDirectoryWithQuoteAndBackslashBeforeCombiningMarks_gatesEachHookCall() async throws {
        guard let fishPath = try locateExecutable(named: "fish") else {
            throw XCTSkip("fish is not installed on this host")
        }
        try writeFixtureEndpoint(port: Int.random(in: 49_152...65_000), token: "unused-token")
        let markerDir = tempDir.appendingPathComponent("it'\u{301}s \\\u{301}dir")
        try FileManager.default.createDirectory(at: markerDir, withIntermediateDirectories: true)
        let marker = markerDir.appendingPathComponent("command-tracking-enabled")
        let bodyFile = tempDir.appendingPathComponent("calyx-marker-quoting.fish")
        try ShellIntegrationInstaller.fishIntegrationBody(markerPath: marker.path).write(to: bodyFile, atomically: true, encoding: .utf8)
        XCTAssertEqual(try syntaxCheckExitCode(interpreter: fishPath, body: String(contentsOf: bodyFile, encoding: .utf8)), 0,
                       "fish -n must accept the body whose marker path is \(marker.path.debugDescription)")

        try runFishHooks(fishPath: fishPath, bodyFile: bodyFile, extraEnv: ["CALYX_TEST_MARKER": marker.path], script: """
        emit fish_preexec "echo calyx-off-1"
        emit fish_postexec "echo calyx-off-1"
        touch "$CALYX_TEST_MARKER"
        emit fish_preexec "echo calyx-on-1"
        emit fish_postexec "echo calyx-on-1"
        rm -f "$CALYX_TEST_MARKER"
        emit fish_preexec "echo calyx-off-2"
        emit fish_postexec "echo calyx-off-2"
        """)

        let events = trackedEvents(await waitForCurlLogLines(minCount: 2, timeout: 1.0))
        XCTAssertEqual(events.startedCommands, ["echo calyx-on-1"],
                       "only the command run while the quoted marker path existed may post -- got \(events)")
        XCTAssertEqual(events.endCount(forCommand: "echo calyx-on-1"), 1, "got \(events)")
    }

    private struct TrackedEvents: CustomStringConvertible {
        var starts: [(command: String, cmdID: String)] = []
        var endCmdIDs: [String] = []

        var startedCommands: [String] { starts.map(\.command).filter { $0.hasPrefix("echo calyx-") } }

        func endCount(forCommand command: String) -> Int {
            let ids = Set(starts.filter { $0.command == command }.map(\.cmdID))
            return endCmdIDs.filter { ids.contains($0) }.count
        }

        func cmdIDs(forCommandPrefix prefix: String) -> [String] {
            starts.filter { $0.command.hasPrefix(prefix) }.map(\.cmdID)
        }

        var description: String { "starts \(starts.map(\.command)), ends \(endCmdIDs)" }
    }

    private func trackedEvents(_ lines: [String]) -> TrackedEvents {
        var events = TrackedEvents()
        for line in lines {
            guard let body = jsonBody(fromCurlLogLine: line), let cmdID = body["cmd_id"] as? String else { continue }
            switch body["phase"] as? String {
            case "start":
                let command = (body["command_b64"] as? String)
                    .flatMap { Data(base64Encoded: $0) }
                    .map { String(decoding: $0, as: UTF8.self) } ?? ""
                events.starts.append((command, cmdID))
            case "end":
                events.endCmdIDs.append(cmdID)
            default:
                continue
            }
        }
        return events
    }

    @discardableResult
    private func runFishHooks(fishPath: String, bodyFile: URL, extraEnv: [String: String] = [:], script: String) throws -> Int32 {
        let stubBinDir = try installStubCurl()
        let scriptFile = tempDir.appendingPathComponent("hooks-\(UUID().uuidString).fish")
        try ("source \"$CALYX_TEST_BODY\"\n" + script + "\n").write(to: scriptFile, atomically: true, encoding: .utf8)
        let inheritedPath = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: fishPath)
        process.arguments = ["--no-config", "-i", "-c", "source \"$CALYX_TEST_SCRIPT\""]
        var env: [String: String] = [
            "HOME": tempDir.path,
            "XDG_CONFIG_HOME": tempDir.appendingPathComponent(".config").path,
            "PATH": "\(stubBinDir.path):\(inheritedPath)",
            "LC_ALL": "en_US.UTF-8",
            "CALYX_SURFACE_ID": UUID().uuidString,
            "CALYX_TEST_BODY": bodyFile.path,
            "CALYX_TEST_SCRIPT": scriptFile.path,
        ]
        for (key, value) in extraEnv { env[key] = value }
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    func test_realFishSession_markerToggledMidCommand_endFollowsItsStart_nextCommandFollowsTheMarker() async throws {
        guard let fishPath = try locateExecutable(named: "fish") else {
            throw XCTSkip("fish is not installed on this host")
        }
        _ = try ShellIntegrationInstaller.install(toDirectory: installRoot)
        try writeFixtureEndpoint(port: Int.random(in: 49_152...65_000), token: "unused-token")
        let marker = ShellIntegrationInstaller.trackingMarkerPath(in: installRoot)

        try runFishHooks(
            fishPath: fishPath,
            bodyFile: ShellIntegrationInstaller.fishIntegrationPath(in: installRoot),
            extraEnv: ["CALYX_TEST_MARKER": marker.path],
            script: """
            emit fish_preexec "echo calyx-off-1"
            emit fish_postexec "echo calyx-off-1"
            touch "$CALYX_TEST_MARKER"
            emit fish_preexec "echo calyx-on-1"
            emit fish_postexec "echo calyx-on-1"
            emit fish_preexec "echo calyx-on-2"
            rm -f "$CALYX_TEST_MARKER"
            emit fish_postexec "echo calyx-on-2"
            emit fish_preexec "echo calyx-off-2"
            emit fish_postexec "echo calyx-off-2"
            emit fish_preexec "echo calyx-off-3"
            touch "$CALYX_TEST_MARKER"
            emit fish_postexec "echo calyx-off-3"
            emit fish_preexec "echo calyx-on-3"
            emit fish_postexec "echo calyx-on-3"
            """)

        let events = trackedEvents(await waitForCurlLogLines(minCount: 6, timeout: 1.0))
        XCTAssertEqual(events.startedCommands, ["echo calyx-on-1", "echo calyx-on-2", "echo calyx-on-3"], "got \(events)")
        XCTAssertEqual(events.endCount(forCommand: "echo calyx-on-1"), 1, "got \(events)")
        XCTAssertEqual(events.endCount(forCommand: "echo calyx-on-2"), 1,
                       "a command whose start was posted must post its end even if the marker vanished meanwhile -- got \(events)")
        XCTAssertEqual(events.endCount(forCommand: "echo calyx-on-3"), 1, "got \(events)")
        XCTAssertEqual(events.endCmdIDs.count, 3,
                       "a command whose start was not posted must post no end, even if the marker appeared meanwhile -- got \(events)")
    }

    func test_realZshSession_staleStartPostedRecord_markerAbsent_postsNoEnd() async throws {
        _ = try ShellIntegrationInstaller.install(toDirectory: installRoot)
        try writeFixtureEndpoint(port: Int.random(in: 49_152...65_000), token: "unused-token")

        try runInteractiveZsh(
            command: """
            _calyx_test_mark_started() { 'builtin' 'typeset' '-g' '_calyx_cmd_active=1' }; precmd_functions+=(_calyx_test_mark_started)
            echo calyx-off-1
            """,
            extraEnv: ["CALYX_SURFACE_ID": UUID().uuidString]
        )

        let lines = await waitForCurlLogLines(minCount: 1, timeout: 1.0)
        let events = trackedEvents(lines)
        XCTAssertEqual(events.endCmdIDs, [],
                       "the start hook must clear the start-posted record before its marker check -- got \(events)")
        XCTAssertEqual(lines, [])
    }

    private func runFishWithStaleStartPostedRecord(commandLine: String, markerPresent: Bool) async throws -> TrackedEvents {
        guard let fishPath = try locateExecutable(named: "fish") else {
            throw XCTSkip("fish is not installed on this host")
        }
        _ = try ShellIntegrationInstaller.install(toDirectory: installRoot)
        if markerPresent {
            try ShellIntegrationInstaller.createTrackingMarker(inDirectory: installRoot)
        }
        try writeFixtureEndpoint(port: Int.random(in: 49_152...65_000), token: "unused-token")

        try runFishHooks(
            fishPath: fishPath,
            bodyFile: ShellIntegrationInstaller.fishIntegrationPath(in: installRoot),
            extraEnv: ["CALYX_TEST_COMMAND_LINE": commandLine],
            script: """
            set -g _calyx_cmd_active 1
            emit fish_preexec "$CALYX_TEST_COMMAND_LINE"
            emit fish_postexec "$CALYX_TEST_COMMAND_LINE"
            """)

        return trackedEvents(await waitForCurlLogLines(minCount: 1, timeout: 1.0))
    }

    func test_realFishSession_staleStartPostedRecord_markerAbsent_postsNoEnd() async throws {
        let events = try await runFishWithStaleStartPostedRecord(commandLine: "echo calyx-off-1", markerPresent: false)
        XCTAssertEqual(events.starts.count, 0, "got \(events)")
        XCTAssertEqual(events.endCmdIDs, [],
                       "the start hook must clear the start-posted record before its marker check -- got \(events)")
    }

    func test_realFishSession_staleStartPostedRecord_whitespaceOnlyLine_markerAbsent_postsNoEnd() async throws {
        let events = try await runFishWithStaleStartPostedRecord(commandLine: "   ", markerPresent: false)
        XCTAssertEqual(events.starts.count, 0, "got \(events)")
        XCTAssertEqual(events.endCmdIDs, [],
                       "the start hook must clear the start-posted record before its whitespace guard -- got \(events)")
    }

    func test_realFishSession_staleStartPostedRecord_whitespaceOnlyLine_markerPresent_postsNoEnd() async throws {
        let events = try await runFishWithStaleStartPostedRecord(commandLine: "   ", markerPresent: true)
        XCTAssertEqual(events.starts.count, 0, "got \(events)")
        XCTAssertEqual(events.endCmdIDs, [],
                       "the start hook must clear the start-posted record before its whitespace guard -- got \(events)")
    }

    func test_realZshSession_markerAbsentAtShellStart_thenCreated_postsFromThatCommandOn() async throws {
        _ = try ShellIntegrationInstaller.install(toDirectory: installRoot)
        try writeFixtureEndpoint(port: Int.random(in: 49_152...65_000), token: "unused-token")
        let marker = ShellIntegrationInstaller.trackingMarkerPath(in: installRoot).path

        try runInteractiveZsh(
            command: """
            echo calyx-off-1
            touch '\(marker)'
            echo calyx-on-1
            rm -f '\(marker)'
            echo calyx-off-2
            """,
            extraEnv: ["CALYX_SURFACE_ID": UUID().uuidString]
        )

        let events = trackedEvents(await waitForCurlLogLines(minCount: 2, timeout: 1.0))
        XCTAssertEqual(events.startedCommands, ["echo calyx-on-1"],
                       "hooks must be registered without the marker and post only while it exists -- got \(events)")
        XCTAssertEqual(events.endCount(forCommand: "echo calyx-on-1"), 1, "got \(events)")
        let startIDs = Set(events.starts.map(\.cmdID))
        XCTAssertTrue(events.endCmdIDs.allSatisfy { startIDs.contains($0) },
                      "the command that created the marker had no posted start, so it must post no end -- got \(events)")
        XCTAssertEqual(events.endCmdIDs.count, events.starts.count,
                       "every posted start gets exactly one end -- got \(events)")
    }

    func test_realZshSession_markerRemovedBetweenCommands_endsTheStartedCommand_thenStopsPosting() async throws {
        try installWithTrackingOn()
        try writeFixtureEndpoint(port: Int.random(in: 49_152...65_000), token: "unused-token")
        let marker = ShellIntegrationInstaller.trackingMarkerPath(in: installRoot).path

        try runInteractiveZsh(
            command: """
            echo calyx-on-1
            rm -f '\(marker)'
            echo calyx-off-1
            touch '\(marker)'
            echo calyx-on-2
            """,
            extraEnv: ["CALYX_SURFACE_ID": UUID().uuidString]
        )

        let events = trackedEvents(await waitForCurlLogLines(minCount: 6, timeout: 1.0))
        XCTAssertEqual(events.startedCommands, ["echo calyx-on-1", "echo calyx-on-2"], "got \(events)")
        XCTAssertEqual(events.endCount(forCommand: "echo calyx-on-1"), 1, "got \(events)")
        XCTAssertEqual(events.endCount(forCommand: "echo calyx-on-2"), 1, "got \(events)")
        let removalIDs = events.cmdIDs(forCommandPrefix: "rm -f ")
        XCTAssertEqual(removalIDs.count, 1, "the marker existed when the removal command started -- got \(events)")
        XCTAssertEqual(events.endCmdIDs.filter { removalIDs.contains($0) }.count, 1,
                       "the removal command's start was posted, so its end must be posted although the marker is gone -- got \(events)")
    }

    private func writeUserZshenv(logging markerLog: URL) throws -> URL {
        let userZdotdir = tempDir.appendingPathComponent("user-zdotdir")
        try FileManager.default.createDirectory(at: userZdotdir, withIntermediateDirectories: true)
        try "echo USER_ZSHENV_SOURCED >> \"\(markerLog.path)\"\n"
            .write(to: userZdotdir.appendingPathComponent(".zshenv"), atomically: true, encoding: .utf8)
        return userZdotdir
    }

    func test_realZshSession_markerAbsent_stillRegistersHooks_sourcesUserZshenv_andPostsNothing() async throws {
        _ = try ShellIntegrationInstaller.install(toDirectory: installRoot)
        try writeFixtureEndpoint(port: Int.random(in: 49_152...65_000), token: "unused-token")
        let userLog = tempDir.appendingPathComponent("user-zshenv.log")
        let hooksLog = tempDir.appendingPathComponent("hooks.log")
        let userZdotdir = try writeUserZshenv(logging: userLog)

        try runInteractiveZsh(
            command: "echo \"[${preexec_functions[*]}][${precmd_functions[*]}]\" > \"\(hooksLog.path)\"; exit",
            extraEnv: ["CALYX_SURFACE_ID": UUID().uuidString, "CALYX_ZSH_ZDOTDIR": userZdotdir.path]
        )

        let hooks = try String(contentsOf: hooksLog, encoding: .utf8)
        XCTAssertTrue(hooks.contains("_calyx_preexec"), "hooks are registered at shell start whatever the marker -- got \(hooks)")
        XCTAssertTrue(hooks.contains("_calyx_precmd"), "hooks are registered at shell start whatever the marker -- got \(hooks)")
        XCTAssertEqual(
            (try? String(contentsOf: userLog, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines),
            "USER_ZSHENV_SOURCED",
            "the .zshenv relay must still source the user's .zshenv when tracking is off"
        )
        let lines = await waitForCurlLogLines(minCount: 1, timeout: 0.5)
        XCTAssertTrue(lines.isEmpty, "no command event may be posted without the marker -- got \(lines)")
    }

    func test_realZshSession_markerPresent_registersHooksAndSourcesUserZshenv() async throws {
        try installWithTrackingOn()
        try writeFixtureEndpoint(port: Int.random(in: 49_152...65_000), token: "unused-token")
        let userLog = tempDir.appendingPathComponent("user-zshenv.log")
        let hooksLog = tempDir.appendingPathComponent("hooks.log")
        let userZdotdir = try writeUserZshenv(logging: userLog)

        try runInteractiveZsh(
            command: "echo \"[${preexec_functions[*]}][${precmd_functions[*]}]\" > \"\(hooksLog.path)\"; exit",
            extraEnv: ["CALYX_SURFACE_ID": UUID().uuidString, "CALYX_ZSH_ZDOTDIR": userZdotdir.path]
        )

        let hooks = try String(contentsOf: hooksLog, encoding: .utf8)
        XCTAssertTrue(hooks.contains("_calyx_preexec"), "got \(hooks)")
        XCTAssertTrue(hooks.contains("_calyx_precmd"), "got \(hooks)")
        XCTAssertEqual(
            (try? String(contentsOf: userLog, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines),
            "USER_ZSHENV_SOURCED"
        )
    }

    func test_realFishSession_definesHooksWhetherOrNotTheMarkerExists() throws {
        guard let fishPath = try locateExecutable(named: "fish") else {
            throw XCTSkip("fish is not installed on this host, so the fish marker behaviour cannot be run")
        }
        _ = try ShellIntegrationInstaller.install(toDirectory: installRoot)
        let fishFile = ShellIntegrationInstaller.fishIntegrationPath(in: installRoot)
        let absentOutput = try runFish(fishPath: fishPath, script: "source \(fishFile.path); functions -q _calyx_preexec; and echo HOOKED; or echo UNHOOKED")
        XCTAssertTrue(absentOutput.contains("HOOKED") && !absentOutput.contains("UNHOOKED"),
                      "hooks are defined at shell start whatever the marker -- got \(absentOutput)")

        try ShellIntegrationInstaller.createTrackingMarker(inDirectory: installRoot)
        let presentOutput = try runFish(fishPath: fishPath, script: "source \(fishFile.path); functions -q _calyx_preexec; and echo HOOKED; or echo UNHOOKED")
        XCTAssertTrue(presentOutput.contains("HOOKED") && !presentOutput.contains("UNHOOKED"), "got \(presentOutput)")
    }

    private func runFish(fishPath: String, script: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: fishPath)
        process.arguments = ["--no-config", "-i", "-c", script]
        process.environment = [
            "HOME": tempDir.path,
            "XDG_CONFIG_HOME": tempDir.appendingPathComponent(".config").path,
            "PATH": "/usr/bin:/bin",
            "CALYX_SURFACE_ID": UUID().uuidString,
        ]
        process.standardInput = FileHandle.nullDevice
        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }
}
