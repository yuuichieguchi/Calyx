// AntigravityHooksConfigManager.swift
// Calyx
//
// Manages Calyx's own hook entry, `calyx-agent-monitor`, inside Google
// Antigravity's global `~/.gemini/config/hooks.json`. That file is
// user-owned and may hold other named hooks, so install/remove edit only
// Calyx's own top-level key through `JSONConfigDocumentEditor`, leaving
// every other byte alone.
//
// Antigravity's hooks are synchronous and read a JSON object from stdout,
// while `calyx-agent-hook` prints nothing. Each command therefore appends
// a `printf` after the script: stdout is always a valid answer and the
// exit status is always 0, including on the script's early-exit paths
// (a session outside a Calyx pane). `Stop` answers
// `{"decision":"allow"}`, which lets the agent stop; any value other than
// `continue` does.
//
// `PreToolUse` is deliberately not registered: its `decision` has no
// neutral value (`allow` auto-approves, `ask` prompts, `deny` blocks, and
// an empty object is an error), so a monitor there would either override
// Antigravity's own permissions or fail. `PreInvocation`, `PostToolUse`
// and `PostInvocation` keep the row working through a turn without it.

import Foundation

struct AntigravityHooksConfigManager: Sendable {

    // MARK: - Constants

    /// Calyx's own top-level key in `hooks.json`.
    static let hookName = "calyx-agent-monitor"

    static let timeoutSeconds = 5

    /// Events whose handlers sit directly under the event key.
    private static let flatEvents = ["SessionStart", "PreInvocation", "PostInvocation", "Stop"]

    /// Events whose handlers sit in a `matcher` group.
    private static let groupedEvents = ["PostToolUse"]

    private static let stopEvent = "Stop"

    // MARK: - Public API

    /// Writes (or replaces) the `calyx-agent-monitor` entry, creating
    /// `hooks.json` and its parent directory when absent.
    /// `AgentHooksCoordinator.installAntigravity` already gates this call
    /// on the Antigravity config root existing.
    static func installHooks(scriptPath: String, configPath: String? = nil) throws {
        let path = try ConfigFileUtils.resolveConfigPath(configPath ?? defaultConfigPath)
        let directory = (path as NSString).deletingLastPathComponent
        if !FileManager.default.fileExists(atPath: directory) {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        }

        var entry: [String: Any] = [:]
        for event in flatEvents {
            entry[event] = [handler(scriptPath: scriptPath, event: event)]
        }
        for event in groupedEvents {
            entry[event] = [["matcher": "*", "hooks": [handler(scriptPath: scriptPath, event: event)]]]
        }
        // .sortedKeys: without it the bytes differ across process
        // launches, defeating withExclusiveConfig's no-write check.
        let entryData = try JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys])

        // mode nil: hooks.json is user-owned and this write carries no secret.
        try ConfigFileUtils.withExclusiveConfig(path: path) { current in
            try JSONConfigDocumentEditor.setValue(entryData, at: [hookName], in: current)
        }
    }

    /// Removes only Calyx's own entry. A no-op when the file or the entry
    /// is absent.
    static func removeHooks(configPath: String? = nil) throws {
        let path = configPath ?? defaultConfigPath
        try ConfigFileUtils.withExclusiveConfig(path: path) { current in
            try JSONConfigDocumentEditor.removeValue(at: [hookName], in: current)
        }
    }

    /// Whether Calyx's entry exists and at least one handler command names
    /// `AgentHookScript.fileName`. An entry of the same name naming no
    /// Calyx script is somebody else's, so a launch-time resync must not
    /// treat it as an install and overwrite it.
    static func areHooksInstalled(configPath: String? = nil) -> Bool {
        guard let path = try? ConfigFileUtils.resolveConfigPath(configPath ?? defaultConfigPath),
              let data = FileManager.default.contents(atPath: path),
              let entry = (try? JSONConfigDocumentEditor.decodedValue(at: [.key(hookName)], in: data))
                  .flatMap({ $0 as? [String: Any] })
        else {
            return false
        }
        return entry.values.contains { event in
            guard let items = event as? [[String: Any]] else { return false }
            return items.contains { item in
                if isCalyxHandler(item) { return true }
                guard let nested = item["hooks"] as? [[String: Any]] else { return false }
                return nested.contains(where: isCalyxHandler)
            }
        }
    }

    // MARK: - Private

    private static func isCalyxHandler(_ handler: [String: Any]) -> Bool {
        (handler["command"] as? String)?.contains(AgentHookScript.fileName) == true
    }

    /// `"<scriptPath>" antigravity; printf '<answer>\n'`: the path is
    /// double-quoted because the real install directory contains a space,
    /// and the explicit kind argument keeps the script from defaulting to
    /// claude-code.
    static func command(scriptPath: String, event: String) -> String {
        let answer = event == stopEvent ? #"{"decision":"allow"}"# : "{}"
        return "\"\(scriptPath)\" \(AgentEntry.antigravityKind); printf '\(answer)\\n'"
    }

    private static func handler(scriptPath: String, event: String) -> [String: Any] {
        [
            "type": "command",
            "command": command(scriptPath: scriptPath, event: event),
            "timeout": timeoutSeconds,
        ]
    }

    // MARK: - Config Path

    static var defaultConfigPath: String {
        AgentToolPaths.antigravityHooksPath
    }
}
