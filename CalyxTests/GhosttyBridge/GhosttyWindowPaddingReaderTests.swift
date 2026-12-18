import Foundation
import Testing
@testable import Calyx

@Suite("GhosttyWindowPaddingReader Tests")
struct GhosttyWindowPaddingReaderTests {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("calyx-padding-reader-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Returns ghostty default when no config files exist")
    func missingFilesReturnDefault() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let result = GhosttyWindowPaddingReader.readConfiguredHorizontalPadding(
            defaultPaths: [dir.appendingPathComponent("missing-1"), dir.appendingPathComponent("missing-2")],
            glassPresetURL: dir.appendingPathComponent("missing-glass.conf"),
            homeDirectory: dir
        )
        #expect(result == .ghosttyDefault)
    }

    @Test("Parses single, pair, quoted values, ignores comments and invalid values, and resets on empty")
    func parsingVariants() {
        #expect(GhosttyWindowPaddingReader.parseWindowPaddingX("310") == HorizontalPadding(left: 310, right: 310))
        #expect(GhosttyWindowPaddingReader.parseWindowPaddingX("20, 40") == HorizontalPadding(left: 20, right: 40))
        #expect(GhosttyWindowPaddingReader.parseWindowPaddingX(" \"100, 200\" ") == HorizontalPadding(left: 100, right: 200))
        #expect(GhosttyWindowPaddingReader.parseWindowPaddingX("0") == .zero)
        #expect(GhosttyWindowPaddingReader.parseWindowPaddingX("-5") == nil)
        #expect(GhosttyWindowPaddingReader.parseWindowPaddingX("1,2,3") == nil)
        #expect(GhosttyWindowPaddingReader.parseWindowPaddingX("abc") == nil)
        #expect(GhosttyWindowPaddingReader.parseWindowPaddingX("") == nil)
    }

    @Test("Comments and invalid lines keep previous valid value; empty assignment resets to default")
    func commentsInvalidAndResetBehavior() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let cfg = dir.appendingPathComponent("config")
        try """
        # window-padding-x = 999
        window-padding-x = 310
        window-padding-x = not-a-number
        """.write(to: cfg, atomically: true, encoding: .utf8)

        let parsed = GhosttyWindowPaddingReader.readConfiguredHorizontalPadding(
            defaultPaths: [cfg],
            homeDirectory: dir
        )
        #expect(parsed == HorizontalPadding(left: 310, right: 310))

        try """
        window-padding-x = 310
        window-padding-x =
        """.write(to: cfg, atomically: true, encoding: .utf8)

        let reset = GhosttyWindowPaddingReader.readConfiguredHorizontalPadding(
            defaultPaths: [cfg],
            homeDirectory: dir
        )
        #expect(reset == .ghosttyDefault)
    }

    @Test("Precedence follows XDG < XDG.ghostty < AppSupport < AppSupport.ghostty < config-file < calyx-glass.conf")
    func precedenceOrder() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let xdgConfig = dir.appendingPathComponent("xdg-config")
        let xdgGhostty = dir.appendingPathComponent("xdg-config.ghostty")
        let appSupportConfig = dir.appendingPathComponent("appsupport-config")
        let appSupportGhostty = dir.appendingPathComponent("appsupport-config.ghostty")
        let included = dir.appendingPathComponent("included.conf")
        let glassPreset = dir.appendingPathComponent("calyx-glass.conf")

        try "window-padding-x = 10\n".write(to: xdgConfig, atomically: true, encoding: .utf8)
        try "window-padding-x = 20\n".write(to: xdgGhostty, atomically: true, encoding: .utf8)
        try "window-padding-x = 30\n".write(to: appSupportConfig, atomically: true, encoding: .utf8)
        try """
        window-padding-x = 40
        config-file = included.conf
        """.write(to: appSupportGhostty, atomically: true, encoding: .utf8)
        try "window-padding-x = 50, 60\n".write(to: included, atomically: true, encoding: .utf8)

        let paths = [xdgConfig, xdgGhostty, appSupportConfig, appSupportGhostty]

        let withoutGlassOverride = GhosttyWindowPaddingReader.readConfiguredHorizontalPadding(
            defaultPaths: paths,
            glassPresetURL: glassPreset,
            homeDirectory: dir
        )
        #expect(withoutGlassOverride == HorizontalPadding(left: 50, right: 60))

        try "window-padding-x = 70\n".write(to: glassPreset, atomically: true, encoding: .utf8)
        let withGlassOverride = GhosttyWindowPaddingReader.readConfiguredHorizontalPadding(
            defaultPaths: paths,
            glassPresetURL: glassPreset,
            homeDirectory: dir
        )
        #expect(withGlassOverride == HorizontalPadding(left: 70, right: 70))
    }

    @Test("Recursive config-file supports relative paths, optional ?, reset, and cycle detection")
    func recursiveConfigFileFeatures() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let subDir = dir.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        let mainCfg = dir.appendingPathComponent("config")
        let firstIncluded = dir.appendingPathComponent("first.conf")
        let secondIncluded = subDir.appendingPathComponent("second.conf")

        // Empty config-file = clears prior queued entries (first.conf), leaving only ?missing.conf and sub/second.conf
        try """
        window-padding-x = 100
        config-file = first.conf
        config-file =
        config-file = ?missing.conf
        config-file = "sub/second.conf"
        """.write(to: mainCfg, atomically: true, encoding: .utf8)

        try "window-padding-x = 999\n".write(to: firstIncluded, atomically: true, encoding: .utf8)
        // Cycle back to mainCfg and self
        try """
        window-padding-x = 220, 180
        config-file = ../config
        config-file = second.conf
        """.write(to: secondIncluded, atomically: true, encoding: .utf8)

        let result = GhosttyWindowPaddingReader.readConfiguredHorizontalPadding(
            defaultPaths: [mainCfg],
            homeDirectory: dir
        )
        // Cycle re-loads mainCfg once (which sets 100), then second.conf was already visited -> stays 100, and terminates cleanly.
        // Verify no infinite loop and exact deterministic result.
        #expect(result == HorizontalPadding(left: 100, right: 100))
    }

    @Test("defaultGhosttyConfigPaths honors XDG_CONFIG_HOME when set")
    func xdgConfigHomeResolution() {
        let home = URL(fileURLWithPath: "/tmp/test-home", isDirectory: true)
        let customXDG = "/tmp/custom-xdg"
        let paths = GhosttyWindowPaddingReader.defaultGhosttyConfigPaths(
            environment: ["XDG_CONFIG_HOME": customXDG],
            homeDirectory: home
        )
        #expect(paths.map(\.path) == [
            "/tmp/custom-xdg/ghostty/config",
            "/tmp/custom-xdg/ghostty/config.ghostty",
            "/tmp/test-home/Library/Application Support/com.mitchellh.ghostty/config",
            "/tmp/test-home/Library/Application Support/com.mitchellh.ghostty/config.ghostty",
        ])
    }
}
