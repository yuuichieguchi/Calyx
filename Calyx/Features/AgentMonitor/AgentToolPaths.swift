// AgentToolPaths.swift
// Calyx
//
// Centralizes the on-disk config-root directory and file paths for every
// agent CLI Calyx integrates with, so no manager derives
// `NSHomeDirectory() + "/..."` independently. Every property resolves
// beneath `CalyxPathRoot.testRoot` when it is non-nil (a UI test scoped
// by `--calyx-path-root=` or a unit test host), otherwise beneath
// `NSHomeDirectory()` exactly as production always has.

import Foundation

enum AgentToolPaths {

    /// The directory every path below is resolved relative to:
    /// `testRoot` when given, else the real home directory.
    static func homeRoot(testRoot: String?) -> String {
        testRoot ?? NSHomeDirectory()
    }

    private static var homeRoot: String {
        homeRoot(testRoot: CalyxPathRoot.testRoot)
    }

    // MARK: - Claude Code

    /// Claude Code's config root: `~/.claude`.
    static func claudeConfigDirectory(testRoot: String?) -> String {
        homeRoot(testRoot: testRoot) + "/.claude"
    }

    static var claudeConfigDirectory: String {
        claudeConfigDirectory(testRoot: CalyxPathRoot.testRoot)
    }

    /// Claude Code's top-level MCP client config: `~/.claude.json`. Sits
    /// directly under the home root, NOT under `claudeConfigDirectory`.
    static func claudeConfigPath(testRoot: String?) -> String {
        homeRoot(testRoot: testRoot) + "/.claude.json"
    }

    static var claudeConfigPath: String {
        claudeConfigPath(testRoot: CalyxPathRoot.testRoot)
    }

    /// Claude Code's hook settings: `~/.claude/settings.json`.
    static func claudeSettingsPath(testRoot: String?) -> String {
        claudeConfigDirectory(testRoot: testRoot) + "/settings.json"
    }

    static var claudeSettingsPath: String {
        claudeSettingsPath(testRoot: CalyxPathRoot.testRoot)
    }

    /// Claude Code's per-project transcripts: `~/.claude/projects`, one
    /// directory per working directory holding `<session id>.jsonl`.
    static func claudeProjectsDirectory(testRoot: String?) -> String {
        claudeConfigDirectory(testRoot: testRoot) + "/projects"
    }

    static var claudeProjectsDirectory: String {
        claudeProjectsDirectory(testRoot: CalyxPathRoot.testRoot)
    }

    // MARK: - Codex

    /// Codex's config root: `~/.codex`.
    static func codexConfigDirectory(testRoot: String?) -> String {
        homeRoot(testRoot: testRoot) + "/.codex"
    }

    static var codexConfigDirectory: String {
        codexConfigDirectory(testRoot: CalyxPathRoot.testRoot)
    }

    // MARK: - OpenCode

    /// OpenCode's config root: `~/.config/opencode`.
    static func openCodeConfigDirectory(testRoot: String?) -> String {
        homeRoot(testRoot: testRoot) + "/.config/opencode"
    }

    static var openCodeConfigDirectory: String {
        openCodeConfigDirectory(testRoot: CalyxPathRoot.testRoot)
    }

    // MARK: - Grok

    /// Grok's config root: `~/.grok`. Holds both `config.toml`
    /// (`GrokConfigManager`'s `[mcp_servers.calyx-ipc]` entry) and
    /// `hooks/calyx.json` (`GrokHooksConfigManager`'s Calyx-owned hook
    /// file).
    static func grokConfigDirectory(testRoot: String?) -> String {
        homeRoot(testRoot: testRoot) + "/.grok"
    }

    static var grokConfigDirectory: String {
        grokConfigDirectory(testRoot: CalyxPathRoot.testRoot)
    }

    // MARK: - pi

    /// pi's agent root: `~/.pi/agent`, the directory holding the
    /// `extensions/` folder `PiExtensionManager` writes into. The path
    /// reaches down to `agent` rather than stopping at `~/.pi` so an
    /// unrelated `~/.pi` directory cannot be read as an installed pi.
    static func piConfigDirectory(testRoot: String?) -> String {
        homeRoot(testRoot: testRoot) + "/.pi/agent"
    }

    static var piConfigDirectory: String {
        piConfigDirectory(testRoot: CalyxPathRoot.testRoot)
    }

    static func momongaConfigDirectory(testRoot: String?) -> String {
        homeRoot(testRoot: testRoot) + "/.momonga"
    }

    static var momongaConfigDirectory: String {
        momongaConfigDirectory(testRoot: CalyxPathRoot.testRoot)
    }

    // MARK: - Antigravity

    /// Google Antigravity CLI's config root: `~/.gemini/antigravity-cli`.
    /// The path reaches down to `antigravity-cli` rather than stopping at
    /// `~/.gemini` so a plain `~/.gemini` (Gemini CLI) is not read as an
    /// installed Antigravity.
    static func antigravityConfigDirectory(testRoot: String?) -> String {
        homeRoot(testRoot: testRoot) + "/.gemini/antigravity-cli"
    }

    static var antigravityConfigDirectory: String {
        antigravityConfigDirectory(testRoot: CalyxPathRoot.testRoot)
    }

    /// Antigravity's global hook file: `~/.gemini/config/hooks.json`.
    static func antigravityHooksPath(testRoot: String?) -> String {
        homeRoot(testRoot: testRoot) + "/.gemini/config/hooks.json"
    }

    static var antigravityHooksPath: String {
        antigravityHooksPath(testRoot: CalyxPathRoot.testRoot)
    }

    // MARK: - Hermes

    /// Hermes's config root: `~/.hermes`.
    static func hermesConfigDirectory(testRoot: String?) -> String {
        homeRoot(testRoot: testRoot) + "/.hermes"
    }

    static var hermesConfigDirectory: String {
        hermesConfigDirectory(testRoot: CalyxPathRoot.testRoot)
    }

    /// Hermes's MCP client config: `~/.hermes/config.yaml`.
    static func hermesConfigPath(testRoot: String?) -> String {
        hermesConfigDirectory(testRoot: testRoot) + "/config.yaml"
    }

    static var hermesConfigPath: String {
        hermesConfigPath(testRoot: CalyxPathRoot.testRoot)
    }

    // MARK: - Oh My Pi (omp)

    /// Oh My Pi's agent root: `~/.omp/agent`. Reaches down to `agent`
    /// rather than stopping at `~/.omp`, matching `piConfigDirectory`.
    static func ompConfigDirectory(testRoot: String?) -> String {
        homeRoot(testRoot: testRoot) + "/.omp/agent"
    }

    static var ompConfigDirectory: String {
        ompConfigDirectory(testRoot: CalyxPathRoot.testRoot)
    }

    /// Oh My Pi's global MCP client config: `~/.omp/agent/mcp.json`.
    static func ompMCPConfigPath(testRoot: String?) -> String {
        ompConfigDirectory(testRoot: testRoot) + "/mcp.json"
    }

    static var ompMCPConfigPath: String {
        ompMCPConfigPath(testRoot: CalyxPathRoot.testRoot)
    }

    // MARK: - CodeBuddy Code

    /// CodeBuddy Code's config root: `~/.codebuddy`.
    static func codeBuddyConfigDirectory(testRoot: String?) -> String {
        homeRoot(testRoot: testRoot) + "/.codebuddy"
    }

    static var codeBuddyConfigDirectory: String {
        codeBuddyConfigDirectory(testRoot: CalyxPathRoot.testRoot)
    }

    /// CodeBuddy Code's hook settings: `~/.codebuddy/settings.json`.
    static func codeBuddySettingsPath(testRoot: String?) -> String {
        codeBuddyConfigDirectory(testRoot: testRoot) + "/settings.json"
    }

    static var codeBuddySettingsPath: String {
        codeBuddySettingsPath(testRoot: CalyxPathRoot.testRoot)
    }

    /// CodeBuddy Code's user-scope MCP candidate paths, in the exact order
    /// `PathUtils.getMcpCandidatePaths(McpScope.USER)` searches them:
    /// `~/.codebuddy/.mcp.json`, `~/.codebuddy/mcp.json`, `~/.codebuddy.json`.
    /// CodeBuddy stops at the first candidate that exists on disk, so Calyx
    /// must resolve against this list rather than unconditionally creating
    /// `.mcp.json` and shadowing an existing `mcp.json` or `.codebuddy.json`.
    static func codeBuddyMCPCandidatePaths(testRoot: String?) -> [String] {
        let configDir = codeBuddyConfigDirectory(testRoot: testRoot)
        return [
            configDir + "/.mcp.json",
            configDir + "/mcp.json",
            homeRoot(testRoot: testRoot) + "/.codebuddy.json",
        ]
    }

    static var codeBuddyMCPCandidatePaths: [String] {
        codeBuddyMCPCandidatePaths(testRoot: CalyxPathRoot.testRoot)
    }

    /// Active user-scope MCP config path for CodeBuddy Code, matching
    /// `PathUtils.resolveMcpFilePath(McpScope.USER)`: the first existing
    /// candidate, or `~/.codebuddy/.mcp.json` when none exists yet.
    static func codeBuddyMCPConfigPath(testRoot: String?) -> String {
        let candidates = codeBuddyMCPCandidatePaths(testRoot: testRoot)
        return candidates.first { FileManager.default.fileExists(atPath: $0) } ?? candidates[0]
    }

    static var codeBuddyMCPConfigPath: String {
        codeBuddyMCPConfigPath(testRoot: CalyxPathRoot.testRoot)
    }

    // MARK: - DeepSeek Harness (dsh)

    /// DeepSeek Harness's home root: `~/.dsh`.
    static func dshConfigDirectory(testRoot: String?) -> String {
        homeRoot(testRoot: testRoot) + "/.dsh"
    }

    static var dshConfigDirectory: String {
        dshConfigDirectory(testRoot: CalyxPathRoot.testRoot)
    }

    /// DeepSeek Harness's home-level patch file: `~/.dsh/cordis.patch.yml`,
    /// applied across every profile (`web`, `headless`, `sdk`, `acp`, and
    /// user profiles).
    static func dshPatchPath(testRoot: String?) -> String {
        dshConfigDirectory(testRoot: testRoot) + "/cordis.patch.yml"
    }

    static var dshPatchPath: String {
        dshPatchPath(testRoot: CalyxPathRoot.testRoot)
    }
}
