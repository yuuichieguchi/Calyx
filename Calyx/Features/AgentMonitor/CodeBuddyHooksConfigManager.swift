// CodeBuddyHooksConfigManager.swift
// Calyx
//
// Manages the "hooks" section of ~/.codebuddy/settings.json for Calyx's
// lifecycle monitor hook (`calyx-agent-hook codebuddy`) and synchronous
// approval gate (`calyx-approval-hook codebuddy` on `PermissionRequest`).
// Mirrors `ClaudeHooksConfigManager`'s non-destructive editing contract via
// `ConfigFileUtils.withExclusiveConfig` and `JSONConfigDocumentEditor`,
// omitting `calyx-ipc-wake-hook` because CodeBuddy Code does not wire
// `asyncRewake` to wake idle sessions.

import Foundation

struct CodeBuddyHooksConfigManager: Sendable {

    private static let targetEvents: [(name: String, matcher: String?)] = [
        ("SessionStart", nil),
        ("UserPromptSubmit", nil),
        ("PreToolUse", "*"),
        ("PostToolUse", "*"),
        ("PostToolUseFailure", "*"),
        ("Notification", "permission_prompt"),
        ("Stop", nil),
        ("StopFailure", nil),
        ("SessionEnd", nil),
        ("PermissionRequest", "*"),
        ("SubagentStart", "*"),
        ("SubagentStop", "*"),
    ]

    // MARK: - Public API

    static func installHooks(
        scriptPath: String,
        approvalScriptPath: String,
        configPath: String? = nil
    ) throws {
        let path = configPath ?? defaultConfigPath

        // mode: nil (leave the mode as-is): ~/.codebuddy/settings.json is a
        // user-owned file and this write carries no secret.
        try ConfigFileUtils.withExclusiveConfig(path: path) { current in
            var bytes = current
            for target in targetEvents {
                guard eventShapeIsRecognized(target.name, in: bytes) else { continue }

                let entries = commandEntries(
                    scriptPath: scriptPath,
                    approvalScriptPath: approvalScriptPath,
                    eventName: target.name
                )
                let newGroup = commandGroup(entries: entries, matcher: target.matcher)

                guard !ownGroupAlreadyInstalled(newGroup, eventName: target.name, in: bytes) else { continue }

                bytes = try removingOwnEntriesFromEventGroups(target.name, in: bytes)
                let groupData = try JSONSerialization.data(withJSONObject: newGroup, options: [.sortedKeys])
                bytes = try JSONConfigDocumentEditor.appendArrayElement(
                    groupData, at: ["hooks", target.name], in: bytes
                )
            }
            return bytes
        }
    }

    static func removeHooks(configPath: String? = nil) throws {
        let path = configPath ?? defaultConfigPath

        try ConfigFileUtils.withExclusiveConfig(path: path) { current in
            guard let current, !current.isEmpty else { return current }
            guard let hooks = try JSONConfigDocumentEditor.decodedValue(at: [.key("hooks")], in: current) as? [String: Any] else {
                return current
            }

            var bytes: Data? = current
            for eventName in hooks.keys {
                guard hooks[eventName] is [[String: Any]] else { continue }
                bytes = try removingOwnEntriesFromEventGroups(eventName, in: bytes)
            }
            return bytes
        }
    }

    static func areHooksInstalled(configPath: String? = nil) -> Bool {
        guard let path = try? ConfigFileUtils.resolveConfigPath(configPath ?? defaultConfigPath),
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let hooks = (try? JSONConfigDocumentEditor.decodedValue(at: [.key("hooks")], in: data)) as? [String: Any] else {
            return false
        }

        return hooks.keys.contains { eventName in
            JSONConfigDocumentEditor.containsArrayElement(
                at: [.key("hooks"), .key(eventName)], in: data, where: isOwnGroup
            )
        }
    }

    // MARK: - Private: Entry Construction / Identification

    private static func commandEntry(scriptPath: String) -> [String: Any] {
        [
            "type": "command",
            "command": "\"\(scriptPath)\" \(AgentEntry.codeBuddyKind)",
            "timeout": 5,
            "async": true,
        ]
    }

    private static func approvalCommandEntry(approvalScriptPath: String) -> [String: Any] {
        [
            "type": "command",
            "command": "\"\(approvalScriptPath)\" \(AgentEntry.codeBuddyKind)",
            "timeout": ApprovalHookTiming.hookEntryTimeoutSeconds,
        ]
    }

    private static func commandEntries(
        scriptPath: String,
        approvalScriptPath: String,
        eventName: String
    ) -> [[String: Any]] {
        var entries = [commandEntry(scriptPath: scriptPath)]
        if eventName == ApprovalHookEvent.name {
            entries.append(approvalCommandEntry(approvalScriptPath: approvalScriptPath))
        }
        return entries
    }

    private static func commandGroup(entries: [[String: Any]], matcher: String?) -> [String: Any] {
        var group: [String: Any] = ["hooks": entries]
        if let matcher {
            group["matcher"] = matcher
        }
        return group
    }

    private static func isOwnGroup(_ value: Any) -> Bool {
        guard let group = value as? [String: Any],
              let entries = group["hooks"] as? [[String: Any]] else {
            return false
        }
        return entries.contains { isOwnCommandEntry($0) }
    }

    private static func removingOwnEntriesFromEventGroups(_ eventName: String, in bytes: Data?) throws -> Data? {
        try JSONConfigDocumentEditor.removeArrayElements(
            at: [.key("hooks"), .key(eventName), .element(where: isOwnGroup), .key("hooks")],
            in: bytes,
            where: { ($0 as? [String: Any]).map(isOwnCommandEntry) ?? false }
        )
    }

    private static func ownGroupAlreadyInstalled(_ newGroup: [String: Any], eventName: String, in bytes: Data?) -> Bool {
        guard let groups = (try? JSONConfigDocumentEditor.decodedValue(at: [.key("hooks"), .key(eventName)], in: bytes)) as? [[String: Any]],
              groups.count == 1,
              isOwnGroup(groups[0])
        else {
            return false
        }
        return jsonValuesEqual(groups[0], newGroup)
    }

    private static func jsonValuesEqual(_ lhs: Any, _ rhs: Any) -> Bool {
        switch (lhs, rhs) {
        case let (l as [String: Any], r as [String: Any]):
            guard l.count == r.count else { return false }
            return l.allSatisfy { key, value in
                guard let other = r[key] else { return false }
                return jsonValuesEqual(value, other)
            }
        case let (l as [Any], r as [Any]):
            guard l.count == r.count else { return false }
            return zip(l, r).allSatisfy { jsonValuesEqual($0, $1) }
        default:
            return (lhs as? NSObject) == (rhs as? NSObject)
        }
    }

    private static func eventShapeIsRecognized(_ eventName: String, in bytes: Data?) -> Bool {
        guard let bytes, !bytes.isEmpty else { return true }
        guard JSONConfigDocumentEditor.containsValue(at: ["hooks", eventName], in: bytes) else { return true }
        let existing = try? JSONConfigDocumentEditor.decodedValue(at: [.key("hooks"), .key(eventName)], in: bytes)
        return existing is [[String: Any]]
    }

    private static let ownScriptFileNames: Set<String> = [
        AgentHookScript.fileName, ApprovalHookScript.fileName, IPCWakeHookScript.fileName,
    ]

    private static func isOwnCommandEntry(_ entry: [String: Any]) -> Bool {
        guard entry["type"] as? String == "command",
              let command = entry["command"] as? String else {
            return false
        }
        let executable = extractExecutablePath(from: command)
        return ownScriptFileNames.contains((executable as NSString).lastPathComponent)
    }

    private static func extractExecutablePath(from command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("\"") {
            let afterOpen = trimmed.dropFirst()
            if let closeIndex = afterOpen.firstIndex(of: "\"") {
                return String(afterOpen[..<closeIndex])
            }
        } else if trimmed.hasPrefix("'") {
            let afterOpen = trimmed.dropFirst()
            if let closeIndex = afterOpen.firstIndex(of: "'") {
                return String(afterOpen[..<closeIndex])
            }
        }
        if let spaceIndex = trimmed.firstIndex(where: { $0.isWhitespace }) {
            return String(trimmed[..<spaceIndex])
        }
        return trimmed
    }

    // MARK: - Private: Config Path

    private static var defaultConfigPath: String {
        AgentToolPaths.codeBuddySettingsPath
    }
}
