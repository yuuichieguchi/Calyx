// GhosttyConfigTests.swift
// CalyxTests
//
// Tests for GhosttyConfigManager preset template and migration helpers.
// Verifies deprecated keys are removed from preset and existing configs.

import AppKit
import GhosttyKit
import Testing
@testable import Calyx

@MainActor
@Suite("GhosttyConfig Tests")
struct GhosttyConfigTests {

    // MARK: - Preset Template Tests

    @Test("Glass preset template does not contain cursor-click-to-move")
    func glassPresetTemplateDoesNotContainCursorClickToMove() {
        let template = GhosttyConfigManager.glassPresetTemplate
        #expect(!template.contains("cursor-click-to-move"),
                "Glass preset template should not contain cursor-click-to-move (ghostty default is used)")
    }

    @Test("Glass preset template does not contain font-thicken")
    func glassPresetTemplateDoesNotContainFontThicken() {
        let template = GhosttyConfigManager.glassPresetTemplate
        #expect(!template.contains("font-thicken"),
                "Glass preset template should not contain font-thicken (ghostty default is used)")
    }

    @Test("Glass preset template does not contain minimum-contrast")
    func glassPresetTemplateDoesNotContainMinimumContrast() {
        let template = GhosttyConfigManager.glassPresetTemplate
        #expect(!template.contains("minimum-contrast"),
                "Glass preset template should not contain minimum-contrast (ghostty default is used)")
    }

    // MARK: - Migration Tests

    @Test("removeCursorClickToMoveLine removes 'cursor-click-to-move = true'")
    func removeCursorClickToMoveLineRemovesTrue() {
        let input = """
        # --- Calyx Glass Preset (managed) ---
        background-opacity = 0.82
        cursor-click-to-move = true
        # --- End Calyx Glass Preset ---
        """
        let result = GhosttyConfigManager.removeCursorClickToMoveLine(from: input)
        #expect(!result.contains("cursor-click-to-move"))
        #expect(result.contains("background-opacity = 0.82"))
        #expect(result.contains("# --- Calyx Glass Preset (managed) ---"))
        #expect(result.contains("# --- End Calyx Glass Preset ---"))
    }

    @Test("removeCursorClickToMoveLine removes 'cursor-click-to-move = false'")
    func removeCursorClickToMoveLineRemovesFalse() {
        let input = """
        # --- Calyx Glass Preset (managed) ---
        background-opacity = 0.82
        cursor-click-to-move = false
        # --- End Calyx Glass Preset ---
        """
        let result = GhosttyConfigManager.removeCursorClickToMoveLine(from: input)
        #expect(!result.contains("cursor-click-to-move"))
        #expect(result.contains("background-opacity = 0.82"))
    }

    @Test("removeCursorClickToMoveLine is no-op when line is absent")
    func removeCursorClickToMoveLineNoOpWhenAbsent() {
        let input = """
        # --- Calyx Glass Preset (managed) ---
        background-opacity = 0.82
        # --- End Calyx Glass Preset ---
        """
        let result = GhosttyConfigManager.removeCursorClickToMoveLine(from: input)
        #expect(result == input)
    }

    @Test("removeCursorClickToMoveLine handles extra whitespace")
    func removeCursorClickToMoveLineHandlesExtraWhitespace() {
        let input = "  cursor-click-to-move = true  \nbackground-opacity = 0.82\n"
        let result = GhosttyConfigManager.removeCursorClickToMoveLine(from: input)
        #expect(!result.contains("cursor-click-to-move"))
        #expect(result.contains("background-opacity = 0.82"))
    }

    // MARK: - removeConfigKeys Tests

    @Test("removeConfigKeys removes exact key matches")
    func removeConfigKeysRemovesExactKeyMatch() {
        let input = """
        background-opacity = 0.82
        font-thicken = true
        background-blur = macos-glass-regular
        minimum-contrast = 1.5
        background-opacity-cells = false
        """
        let result = GhosttyConfigManager.removeConfigKeys(
            ["font-thicken", "minimum-contrast"], from: input
        )
        #expect(!result.contains("font-thicken"))
        #expect(!result.contains("minimum-contrast"))
        #expect(result.contains("background-opacity = 0.82"))
        #expect(result.contains("background-blur = macos-glass-regular"))
        #expect(result.contains("background-opacity-cells = false"))
    }

    @Test("removeConfigKeys preserves comment lines containing key names")
    func removeConfigKeysPreservesCommentLines() {
        let input = """
        # font-thicken = true
        background-opacity = 0.82
        """
        let result = GhosttyConfigManager.removeConfigKeys(
            ["font-thicken"], from: input
        )
        #expect(result.contains("# font-thicken = true"))
        #expect(result.contains("background-opacity = 0.82"))
    }

    @Test("removeConfigKeys handles leading and trailing whitespace")
    func removeConfigKeysHandlesLeadingTrailingWhitespace() {
        let input = "  font-thicken = true  \nbackground-opacity = 0.82\n"
        let result = GhosttyConfigManager.removeConfigKeys(
            ["font-thicken"], from: input
        )
        #expect(!result.contains("font-thicken"))
        #expect(result.contains("background-opacity = 0.82"))
    }

    @Test("removeConfigKeys is no-op when target keys are absent")
    func removeConfigKeysNoOpWhenKeysAbsent() {
        let input = """
        background-opacity = 0.82
        background-blur = macos-glass-regular
        """
        let result = GhosttyConfigManager.removeConfigKeys(
            ["font-thicken", "minimum-contrast"], from: input
        )
        #expect(result == input)
    }

    @Test("removeConfigKeys preserves blank lines")
    func removeConfigKeysPreservesBlankLines() {
        let input = "background-opacity = 0.82\n\nbackground-blur = macos-glass-regular\n"
        let result = GhosttyConfigManager.removeConfigKeys(
            ["font-thicken"], from: input
        )
        #expect(result == input)
    }

    // MARK: - File-Backed Migration Test

    @Test("removeConfigKeys migrates old format file correctly")
    func removeConfigKeysMigratesOldFormatFile() {
        let input = """
        # --- Calyx Glass Preset (managed) ---
        background-opacity = 0.82
        background-blur = macos-glass-regular
        font-thicken = true
        minimum-contrast = 1.5
        # --- End Calyx Glass Preset ---
        """
        let result = GhosttyConfigManager.removeConfigKeys(
            ["font-thicken", "minimum-contrast", "cursor-click-to-move"], from: input
        )
        #expect(!result.contains("font-thicken"))
        #expect(!result.contains("minimum-contrast"))
        #expect(result.contains("background-opacity = 0.82"))
        #expect(result.contains("background-blur = macos-glass-regular"))
        #expect(result.contains("# --- Calyx Glass Preset (managed) ---"))
        #expect(result.contains("# --- End Calyx Glass Preset ---"))
    }

    // MARK: - Managed Keys Tests

    @Test("managedKeys contains all expected keys")
    func managedKeysContainsExpectedKeys() {
        let expectedKeys = [
            "background",
            "background-opacity",
            "background-blur",
            "background-opacity-cells",
            "foreground",
        ]
        let managed = GhosttyConfigManager.managedKeys
        for key in expectedKeys {
            #expect(managed.contains(key), "managedKeys should contain '\(key)'")
        }
        #expect(!managed.contains("font-codepoint-map"), "font-codepoint-map must not be a Calyx-managed key (#50)")
    }

    @Test("managedKeys has no duplicates")
    func managedKeysHasNoDuplicates() {
        let managed = GhosttyConfigManager.managedKeys
        let uniqueSet = Set(managed)
        #expect(managed.count == uniqueSet.count,
                "managedKeys has \(managed.count - uniqueSet.count) duplicate(s)")
    }

    @Test("managedKeys covers all keys from glassPresetTemplate")
    func managedKeysCoverGlassPresetTemplate() {
        let template = GhosttyConfigManager.glassPresetTemplate
        let managed = Set(GhosttyConfigManager.managedKeys)

        // Parse key=value lines from the template (skip comments and blank lines)
        let templateKeys = template
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .compactMap { line -> String? in
                guard let eqIndex = line.firstIndex(of: "=") else { return nil }
                return line[line.startIndex..<eqIndex].trimmingCharacters(in: .whitespaces)
            }

        #expect(!templateKeys.isEmpty, "Should have parsed at least one key from glassPresetTemplate")
        for key in templateKeys {
            #expect(managed.contains(key),
                    "managedKeys should contain glass preset key '\(key)'")
        }
    }

    @Test("managedKeys covers all keys from applyRuntimeOverrides output")
    func managedKeysCoverRuntimeOverrides() {
        let overrideText = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.7,
            opacityCells: false,
            preset: "original",
            customHex: "#000000"
        )
        let runtimeKeys = overrideText
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .compactMap { line -> String? in
                guard let eqIndex = line.firstIndex(of: "=") else { return nil }
                return line[line.startIndex..<eqIndex].trimmingCharacters(in: .whitespaces)
            }

        #expect(runtimeKeys.contains("background"))
        #expect(runtimeKeys.contains("foreground"))
        let managed = Set(GhosttyConfigManager.managedKeys)
        for key in runtimeKeys {
            #expect(managed.contains(key),
                    "managedKeys should contain runtime override key '\(key)'")
        }
    }
}

// MARK: - backgroundOverrideLine Tests

@MainActor
@Suite("GhosttyConfigManager.backgroundOverrideLine Tests")
struct GhosttyConfigBackgroundOverrideTests {

    @Test("Original preset returns background = #050D1C")
    func originalPresetReturnsOriginalHex() {
        let result = GhosttyConfigManager.backgroundOverrideLine(
            preset: "original",
            customHex: "#AABBCC"
        )
        #expect(result == "background = #050D1C")
    }

    @Test("Named presets return their resolved hex colors")
    func namedPresetsReturnExpectedHex() {
        #expect(GhosttyConfigManager.backgroundOverrideLine(preset: "red", customHex: "#000000") == "background = #1C0505")
        #expect(GhosttyConfigManager.backgroundOverrideLine(preset: "black", customHex: "#FFFFFF") == "background = #000000")
    }

    @Test("Custom preset returns normalized custom hex")
    func customPresetReturnsCustomHex() {
        #expect(GhosttyConfigManager.backgroundOverrideLine(preset: "custom", customHex: "#F0F0F0") == "background = #F0F0F0")
        #expect(GhosttyConfigManager.backgroundOverrideLine(preset: "custom", customHex: "aabbcc") == "background = #AABBCC")
    }

    @Test("Custom preset with invalid hex falls back to original")
    func customPresetInvalidHexFallsBackToOriginal() {
        #expect(GhosttyConfigManager.backgroundOverrideLine(preset: "custom", customHex: "invalid") == "background = #050D1C")
    }

    @Test("Ghostty preset returns nil (no override)")
    func ghosttyPresetReturnsNil() {
        let result = GhosttyConfigManager.backgroundOverrideLine(
            preset: "ghostty",
            customHex: "#AABBCC"
        )
        #expect(result == nil,
                "Ghostty preset should return nil (background managed by user's ghostty config)")
    }
}

// MARK: - foregroundOverrideLine Tests

@MainActor
@Suite("GhosttyConfigManager.foregroundOverrideLine Tests")
struct GhosttyConfigForegroundOverrideTests {

    @Test("Dark preset returns foreground = #FFFFFF")
    func darkPresetReturnsWhiteForeground() {
        let result = GhosttyConfigManager.foregroundOverrideLine(
            preset: "original",
            customHex: "#000000",
            glassOpacity: 0.7
        )
        #expect(result == "foreground = #FFFFFF",
                "Dark preset 'original' at default opacity should return white foreground")
    }

    @Test("Light custom color returns foreground = #000000")
    func lightCustomReturnsBlackForeground() {
        let result = GhosttyConfigManager.foregroundOverrideLine(
            preset: "custom",
            customHex: "#F0F0F0",
            glassOpacity: 0.7
        )
        #expect(result == "foreground = #000000",
                "Light custom #F0F0F0 at default opacity should return black foreground")
    }

    @Test("Ghostty preset returns nil (no override)")
    func ghosttyPresetReturnsNil() {
        let result = GhosttyConfigManager.foregroundOverrideLine(
            preset: "ghostty",
            customHex: "#AABBCC",
            glassOpacity: 0.5
        )
        #expect(result == nil,
                "Ghostty preset should return nil (foreground managed by user's ghostty config)")
    }

    @Test("Opacity affects foreground decision for light color")
    func opacityAffectsForegroundDecision() {
        // At opacity 0.0, the effective tint is nearly transparent over a dark base,
        // so the result should differ from opacity 1.0 where the color is fully opaque.
        let resultAtZero = GhosttyConfigManager.foregroundOverrideLine(
            preset: "custom",
            customHex: "#F0F0F0",
            glassOpacity: 0.0
        )
        let resultAtOne = GhosttyConfigManager.foregroundOverrideLine(
            preset: "custom",
            customHex: "#F0F0F0",
            glassOpacity: 1.0
        )
        #expect(resultAtZero != resultAtOne,
                "Opacity 0.0 vs 1.0 should produce different foreground decisions for #F0F0F0")
    }
}

// MARK: - runtimeOverrideText Tests
//
// Proposed API:
//
//   static func runtimeOverrideText(
//       glassOpacity: Double,
//       opacityCells: Bool,
//       preset: String,
//       customHex: String
//   ) -> String
//
// Pure extraction of the text-generation inlined in
// applyRuntimeOverrides(_:) (GhosttyConfig.swift). Builds the
// managed block plus, when foregroundOverrideLine(preset:customHex:glassOpacity:)
// is non-nil, an appended "\nforeground = ..." line.

@MainActor
@Suite("GhosttyConfigManager.runtimeOverrideText Tests")
struct GhosttyConfigRuntimeOverrideTextTests {

    // Every field in this block is determined by the spec, not by reading
    // the current inline implementation: 0.7 formats as "0.700" under
    // "%.3f", "ghostty" preset makes foregroundOverrideLine return nil
    // (pinned above by ghosttyPresetReturnsNil), so this is the complete,
    // exact output for that input with no trailing foreground line and no
    // trailing newline (the call site appends its own "\n" before writing).
    @Test("Exact output for glassOpacity 0.7, opacityCells false, ghostty preset")
    func exactOutputForCanonicalInputs() {
        let result = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.7,
            opacityCells: false,
            preset: "ghostty",
            customHex: "#AABBCC"
        )
        let expected = """
        # --- Calyx Runtime Override (managed) ---
        background-opacity = 0.700
        background-blur = macos-glass-regular
        background-opacity-cells = false
        # --- End Calyx Runtime Override ---
        """
        #expect(result == expected,
                "runtimeOverrideText must produce exactly this managed block for the canonical inputs")
    }

    @Test("opacityCells true emits the exact line 'background-opacity-cells = true'")
    func opacityCellsTrueEmitsTrueLine() {
        let result = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.7,
            opacityCells: true,
            preset: "ghostty",
            customHex: "#AABBCC"
        )
        let lines = result.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(lines.contains("background-opacity-cells = true"),
                "opacityCells: true must produce the exact line 'background-opacity-cells = true'")
        #expect(!lines.contains("background-opacity-cells = false"))
    }

    @Test("opacityCells false emits the exact line 'background-opacity-cells = false'")
    func opacityCellsFalseEmitsFalseLine() {
        let result = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.7,
            opacityCells: false,
            preset: "ghostty",
            customHex: "#AABBCC"
        )
        let lines = result.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(lines.contains("background-opacity-cells = false"),
                "opacityCells: false must produce the exact line 'background-opacity-cells = false'")
        #expect(!lines.contains("background-opacity-cells = true"))
    }

    @Test("glassOpacity formats with three decimal places in the background-opacity line")
    func glassOpacityFormatsWithThreeDecimals() {
        let result = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.5,
            opacityCells: false,
            preset: "ghostty",
            customHex: "#AABBCC"
        )
        let lines = result.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(lines.contains("background-opacity = 0.500"),
                "glassOpacity 0.5 must format as 'background-opacity = 0.500'")
    }

    @Test("glassOpacity below 0.0 is clamped to 0.000")
    func glassOpacityClampsBelowZero() {
        let result = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: -0.5,
            opacityCells: false,
            preset: "ghostty",
            customHex: "#AABBCC"
        )
        let lines = result.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(lines.contains("background-opacity = 0.000"),
                "glassOpacity -0.5 must clamp to 'background-opacity = 0.000'")
    }

    @Test("glassOpacity above 1.0 is clamped to 1.000")
    func glassOpacityClampsAboveOne() {
        let result = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 1.5,
            opacityCells: false,
            preset: "ghostty",
            customHex: "#AABBCC"
        )
        let lines = result.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(lines.contains("background-opacity = 1.000"),
                "glassOpacity 1.5 must clamp to 'background-opacity = 1.000'")
    }

    @Test("Managed block start and end comment lines are present")
    func managedBlockCommentsPresent() {
        let result = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.7,
            opacityCells: false,
            preset: "ghostty",
            customHex: "#AABBCC"
        )
        #expect(result.contains("# --- Calyx Runtime Override (managed) ---"))
        #expect(result.contains("# --- End Calyx Runtime Override ---"))
    }

    @Test("No font-codepoint-map lines are emitted (#50)")
    func noFontCodepointMapLines() {
        let result = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.7,
            opacityCells: false,
            preset: "ghostty",
            customHex: "#AABBCC"
        )
        let mapLineCount = result.split(separator: "\n")
            .filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("font-codepoint-map = ") }
            .count
        #expect(mapLineCount == 0,
                "No font-codepoint-map lines may be emitted (#50), found \(mapLineCount)")
    }

    // "original" at glassOpacity 0.7 is pinned by darkPresetReturnsWhiteForeground
    // above to yield "foreground = #FFFFFF", so a non-"ghostty" preset must append
    // that exact line after the managed block.
    @Test("Non-ghostty preset appends the exact foreground override line")
    func nonGhosttyPresetAppendsForegroundLine() {
        let result = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.7,
            opacityCells: false,
            preset: "original",
            customHex: "#000000"
        )
        #expect(result.hasSuffix("\nforeground = #FFFFFF"),
                "A non-ghostty preset must append '\\nforeground = #FFFFFF' after the managed block")
    }

    @Test("ghostty preset appends no foreground line")
    func ghosttyPresetAppendsNoForegroundLine() {
        let result = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.7,
            opacityCells: false,
            preset: "ghostty",
            customHex: "#AABBCC"
        )
        #expect(!result.contains("foreground ="),
                "The ghostty preset must not append a foreground override line")
    }

    @Test("Non-ghostty preset emits the exact background override line")
    func nonGhosttyPresetEmitsBackgroundLine() {
        let originalResult = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.7,
            opacityCells: false,
            preset: "original",
            customHex: "#000000"
        )
        let originalLines = originalResult.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(originalLines.contains("background = #050D1C"))

        let customResult = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.7,
            opacityCells: false,
            preset: "custom",
            customHex: "#F0F0F0"
        )
        let customLines = customResult.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(customLines.contains("background = #F0F0F0"))
    }

    @Test("ghostty preset emits no background line")
    func ghosttyPresetEmitsNoBackgroundLine() {
        let result = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.7,
            opacityCells: false,
            preset: "ghostty",
            customHex: "#AABBCC"
        )
        let lines = result.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(!lines.contains { $0.hasPrefix("background =") },
                "The ghostty preset must not emit a background override line")
    }
}

@MainActor
@Suite("GhosttyConfigManager.runtimeOverrideText reduceTransparency Tests")
struct GhosttyConfigRuntimeOverrideReduceTransparencyTests {

    @Test("reduceTransparency true forces background-opacity = 1.000 at slider 0.3")
    func reduceTransparencyForcesFullBackgroundOpacity() {
        let result = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.3,
            opacityCells: false,
            preset: "original",
            customHex: "#000000",
            reduceTransparency: true
        )
        let lines = result.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(lines.contains("background-opacity = 1.000"))
        #expect(!lines.contains("background-opacity = 0.300"))
    }

    @Test("reduceTransparency true picks the foreground for full opacity")
    func reduceTransparencyUsesFullOpacityForeground() throws {
        let fullOpacityLine = try #require(GhosttyConfigManager.foregroundOverrideLine(
            preset: "custom",
            customHex: "#F0F0F0",
            glassOpacity: 1.0
        ))
        let reduced = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.0,
            opacityCells: false,
            preset: "custom",
            customHex: "#F0F0F0",
            reduceTransparency: true
        )
        let normal = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.0,
            opacityCells: false,
            preset: "custom",
            customHex: "#F0F0F0",
            reduceTransparency: false
        )
        #expect(fullOpacityLine == "foreground = #000000")
        #expect(reduced.hasSuffix("\n" + fullOpacityLine))
        #expect(normal.hasSuffix("\nforeground = #FFFFFF"))
        #expect(reduced != normal)
    }

    @Test("reduceTransparency false matches the default output", arguments: [-0.5, 0.0, 0.3, 0.7, 1.0, 1.5])
    func reduceTransparencyFalseMatchesDefault(glassOpacity: Double) {
        for preset in ["original", "custom", "ghostty"] {
            let explicit = GhosttyConfigManager.runtimeOverrideText(
                glassOpacity: glassOpacity,
                opacityCells: true,
                preset: preset,
                customHex: "#F0F0F0",
                reduceTransparency: false
            )
            let defaulted = GhosttyConfigManager.runtimeOverrideText(
                glassOpacity: glassOpacity,
                opacityCells: true,
                preset: preset,
                customHex: "#F0F0F0"
            )
            #expect(explicit == defaulted)
        }
    }

    @Test("ghostty preset with reduceTransparency true has no foreground line")
    func ghosttyPresetReduceTransparencyHasNoForeground() {
        let result = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.3,
            opacityCells: false,
            preset: "ghostty",
            customHex: "#AABBCC",
            reduceTransparency: true
        )
        let expected = """
        # --- Calyx Runtime Override (managed) ---
        background-opacity = 1.000
        background-blur = macos-glass-regular
        background-opacity-cells = false
        # --- End Calyx Runtime Override ---
        """
        #expect(result == expected)
    }

    @Test("Non-ghostty preset with reduceTransparency true still emits background line")
    func nonGhosttyPresetReduceTransparencyEmitsBackgroundLine() {
        let result = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.0,
            opacityCells: false,
            preset: "custom",
            customHex: "#F0F0F0",
            reduceTransparency: true
        )
        let lines = result.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(lines.contains("background = #F0F0F0"))
    }
}

@MainActor
@Suite("GhosttyConfigManager runtimeOverrideText libghostty loading Tests")
struct GhosttyConfigRuntimeOverrideLibghosttyTests {

    private func loadConfigWithBaseAndRuntimeOverride(
        baseContents: String,
        preset: String,
        customHex: String
    ) throws -> (background: ghostty_config_color_s, foreground: ghostty_config_color_s) {
        _ = GhosttyAppController.shared

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GhosttyConfigOverrideTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let baseURL = dir.appendingPathComponent("config")
        let overrideURL = dir.appendingPathComponent("calyx-runtime.conf")
        try baseContents.write(to: baseURL, atomically: true, encoding: .utf8)

        let overrideText = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.7,
            opacityCells: false,
            preset: preset,
            customHex: customHex
        )
        try (overrideText + "\n").write(to: overrideURL, atomically: true, encoding: .utf8)

        let cfg = try #require(GhosttyFFI.configNew())
        defer { GhosttyFFI.configFree(cfg) }

        GhosttyFFI.configLoadFile(cfg, path: baseURL.path)
        GhosttyFFI.configLoadFile(cfg, path: overrideURL.path)
        GhosttyFFI.configFinalize(cfg)

        #expect(GhosttyFFI.configDiagnosticsCount(cfg) == 0)

        var bg = ghostty_config_color_s()
        let bgFound = "background".withCString { ptr in
            GhosttyFFI.configGet(cfg, &bg, ptr, UInt("background".utf8.count))
        }
        #expect(bgFound)

        var fg = ghostty_config_color_s()
        let fgFound = "foreground".withCString { ptr in
            GhosttyFFI.configGet(cfg, &fg, ptr, UInt("foreground".utf8.count))
        }
        #expect(fgFound)

        return (bg, fg)
    }

    @Test("Custom light preset overrides user Ghostty background #1e1e2e")
    func customLightPresetOverridesUserBackground() throws {
        let colors = try loadConfigWithBaseAndRuntimeOverride(
            baseContents: "background = #1e1e2e\n",
            preset: "custom",
            customHex: "#F0F0F0"
        )
        #expect(colors.background.r == 0xF0)
        #expect(colors.background.g == 0xF0)
        #expect(colors.background.b == 0xF0)
        #expect(colors.foreground.r == 0x00)
        #expect(colors.foreground.g == 0x00)
        #expect(colors.foreground.b == 0x00)
    }

    @Test("Original preset overrides user Ghostty background #1e1e2e")
    func originalPresetOverridesUserBackground() throws {
        let colors = try loadConfigWithBaseAndRuntimeOverride(
            baseContents: "background = #1e1e2e\n",
            preset: "original",
            customHex: "#000000"
        )
        #expect(colors.background.r == 0x05)
        #expect(colors.background.g == 0x0D)
        #expect(colors.background.b == 0x1C)
    }

    @Test("Ghostty preset preserves user Ghostty background #1e1e2e")
    func ghosttyPresetPreservesUserBackground() throws {
        let colors = try loadConfigWithBaseAndRuntimeOverride(
            baseContents: "background = #1e1e2e\n",
            preset: "ghostty",
            customHex: "#F0F0F0"
        )
        #expect(colors.background.r == 0x1E)
        #expect(colors.background.g == 0x1E)
        #expect(colors.background.b == 0x2E)
    }
}

@MainActor
@Suite("GhosttyAppController accessibility display options observer Tests", .serialized)
struct GhosttyAppControllerAccessibilityObserverTests {

    @Test("Accessibility display options change triggers a config reload")
    func accessibilityDisplayOptionsChangeReloadsConfig() async {
        let controller = GhosttyAppController.shared
        var reloadCount = 0
        controller._reloadConfigHookForTesting = { reloadCount += 1 }
        defer { controller._reloadConfigHookForTesting = nil }

        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: NSWorkspace.shared
        )
        for _ in 0..<100 where reloadCount == 0 {
            await Task.yield()
        }

        #expect(reloadCount == 1)
    }
}

@MainActor
@Suite("GhosttyConfigManager.runtimeOverrideText horizontal padding Tests")
struct GhosttyConfigRuntimeOverrideHorizontalPaddingTests {

    @Test("suppressGhosttyHorizontalPadding false omits window-padding-x")
    func defaultOmitsWindowPaddingX() {
        let result = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.7,
            opacityCells: false,
            preset: "ghostty",
            customHex: "#AABBCC",
            suppressGhosttyHorizontalPadding: false
        )
        let lines = result.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(!lines.contains(where: { $0.hasPrefix("window-padding-x") }))
    }

    @Test("suppressGhosttyHorizontalPadding true appends window-padding-x = 0")
    func suppressEmitsZeroWindowPaddingX() {
        let result = GhosttyConfigManager.runtimeOverrideText(
            glassOpacity: 0.7,
            opacityCells: false,
            preset: "ghostty",
            customHex: "#AABBCC",
            suppressGhosttyHorizontalPadding: true
        )
        let lines = result.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(lines.contains("window-padding-x = 0"))
    }
}
