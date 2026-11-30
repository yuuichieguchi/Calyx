import XCTest
@testable import Calyx

final class SessionCommandSynthesizerRemoteLaunchEnvironmentTests: XCTestCase {

    private struct FixedSSHResolver: SSHBinaryResolverProtocol {
        let path: String
        func resolve() -> String { path }
    }

    private typealias Originals = CalyxShellIntegrationEnvironment.OriginalLaunchValues

    private let sshTail = "'/usr/bin/ssh' -t -- 'box' "

    private func command(_ originals: Originals, ssh: String = "/usr/bin/ssh") -> String {
        SessionCommandSynthesizer.remoteAttachCommand(
            host: "box", sessionID: "SID", cwd: "/w/t",
            sshResolver: FixedSSHResolver(path: ssh),
            originalLaunchValues: originals)
    }

    private func assertPrefix(_ originals: Originals, _ expectedPrefix: String, file: StaticString = #filePath, line: UInt = #line) {
        let synthesized = command(originals)
        XCTAssertTrue(synthesized.hasPrefix(expectedPrefix), "got \(synthesized.debugDescription)", file: file, line: line)
        XCTAssertTrue(
            synthesized.dropFirst(expectedPrefix.count).hasPrefix(sshTail),
            "the ssh word must follow the env prefix directly, got \(synthesized.debugDescription)", file: file, line: line)
    }

    func test_bothUnset_unsetsAllThreeRelayVariables() {
        assertPrefix(Originals(zdotdir: nil, xdgDataDirs: nil),
                     "/usr/bin/env -u CALYX_ZSH_ZDOTDIR -u ZDOTDIR -u XDG_DATA_DIRS ")
    }

    func test_zdotdirSet_restoresIt_xdgUnset_unsetsIt() {
        assertPrefix(Originals(zdotdir: "/Users/alice/.config/zsh", xdgDataDirs: nil),
                     "/usr/bin/env -u CALYX_ZSH_ZDOTDIR -u XDG_DATA_DIRS ZDOTDIR=/Users/alice/.config/zsh ")
    }

    func test_zdotdirUnset_unsetsIt_xdgSet_restoresIt() {
        assertPrefix(Originals(zdotdir: nil, xdgDataDirs: "/opt/homebrew/share:/usr/share"),
                     "/usr/bin/env -u CALYX_ZSH_ZDOTDIR -u ZDOTDIR XDG_DATA_DIRS=/opt/homebrew/share:/usr/share ")
    }

    func test_bothSet_valuesNeedingQuotes_areQuotedWithShellPathQuoting() {
        let zdotdir = "/Users/al ice/it's zsh"
        let xdg = "/opt/a b:/usr/share"
        XCTAssertEqual(ShellPathQuoting.quote(zdotdir), "'/Users/al ice/it'\\''s zsh'", "precondition")
        assertPrefix(Originals(zdotdir: zdotdir, xdgDataDirs: xdg),
                     "/usr/bin/env -u CALYX_ZSH_ZDOTDIR ZDOTDIR='/Users/al ice/it'\\''s zsh' XDG_DATA_DIRS='/opt/a b:/usr/share' ")
    }

    func test_emptyOriginalValues_areRestoredAsEmpty() {
        assertPrefix(Originals(zdotdir: "", xdgDataDirs: ""),
                     "/usr/bin/env -u CALYX_ZSH_ZDOTDIR ZDOTDIR='' XDG_DATA_DIRS='' ")
    }

    private func makeEnvDumpingSSHStub() throws -> (stub: String, envOut: String, argvOut: String, cleanup: () -> Void) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("RemoteLaunchEnvironment-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stub = dir.appendingPathComponent("ssh").path
        let envOut = dir.appendingPathComponent("env.out").path
        let argvOut = dir.appendingPathComponent("argv.out").path
        try """
        #!/bin/sh
        printf '%s\\n' "$0" > "\(argvOut)"
        for a in "$@"; do printf '%s\\n' "$a" >> "\(argvOut)"; done
        /usr/bin/env > "\(envOut)"
        """.write(toFile: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub)
        return (stub, envOut, argvOut, { try? FileManager.default.removeItem(at: dir) })
    }

    private func runUnderGhosttyWrapping(_ command: String) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "exec " + command]
        process.environment = [
            "PATH": "/usr/bin:/bin",
            "HOME": "/var/empty",
            "ZDOTDIR": "/calyx-root/shell-integration/zsh",
            "CALYX_ZSH_ZDOTDIR": "/Users/al ice/it's zsh",
            "XDG_DATA_DIRS": "/calyx-root/shell-integration:/usr/local/share:/usr/share",
            "CALYX_KEEP_ME": "kept",
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private func environmentLines(_ path: String) throws -> [String: String] {
        let text = try String(contentsOfFile: path, encoding: .utf8)
        var values: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard let eq = line.firstIndex(of: "=") else { continue }
            values[String(line[..<eq])] = String(line[line.index(after: eq)...])
        }
        return values
    }

    func test_execution_sshSeesTheOriginalZdotdir_andNoRelayVariables() throws {
        let fixture = try makeEnvDumpingSSHStub()
        defer { fixture.cleanup() }
        let synthesized = command(Originals(zdotdir: "/Users/al ice/it's zsh", xdgDataDirs: nil), ssh: fixture.stub)

        XCTAssertEqual(try runUnderGhosttyWrapping(synthesized), 0)

        let env = try environmentLines(fixture.envOut)
        XCTAssertEqual(env["ZDOTDIR"], "/Users/al ice/it's zsh")
        XCTAssertNil(env["CALYX_ZSH_ZDOTDIR"])
        XCTAssertNil(env["XDG_DATA_DIRS"])
        XCTAssertEqual(env["CALYX_KEEP_ME"], "kept", "only the relay variables may change")
        let argv = try String(contentsOfFile: fixture.argvOut, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(argv.first, fixture.stub, "ssh is still exec'd by its absolute path")
        XCTAssertEqual(Array(argv.dropFirst().prefix(3)), ["-t", "--", "box"])
    }

    func test_execution_sshSeesTheOriginalXdgDataDirs_andNoZdotdir() throws {
        let fixture = try makeEnvDumpingSSHStub()
        defer { fixture.cleanup() }
        let synthesized = command(Originals(zdotdir: nil, xdgDataDirs: "/opt/a b:/usr/share"), ssh: fixture.stub)

        XCTAssertEqual(try runUnderGhosttyWrapping(synthesized), 0)

        let env = try environmentLines(fixture.envOut)
        XCTAssertNil(env["ZDOTDIR"])
        XCTAssertNil(env["CALYX_ZSH_ZDOTDIR"])
        XCTAssertEqual(env["XDG_DATA_DIRS"], "/opt/a b:/usr/share")
        let argv = try String(contentsOfFile: fixture.argvOut, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(argv.first, fixture.stub)
        XCTAssertEqual(Array(argv.dropFirst().prefix(3)), ["-t", "--", "box"])
    }
}
