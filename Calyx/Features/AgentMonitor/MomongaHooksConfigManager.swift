import Foundation

enum MomongaHooksConfigError: Error, LocalizedError {
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .writeFailed(let reason):
            return "Failed to write MomongaCode hooks file: \(reason)"
        }
    }
}

struct MomongaHooksConfigManager: Sendable {

    static let fileName = "calyx.json"

    static let statePingTimeoutSeconds = 10

    static let hosts = ["127.0.0.1"]

    static let keepEnv = ["CALYX_SESSION_ID", "CALYX_SURFACE_ID", "CALYX_ENDPOINT_FILE", "HERDR_PANE_ID"]

    static let statePingEvents = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
        "Stop", "StopFailure", "StopCancelled", "SessionEnd",
        "SubagentStart", "SubagentStop", "Notification", ApprovalHookEvent.name,
    ]

    static let wakeEvents: Set<String> = ["SessionStart", "Stop", "StopFailure", "StopCancelled"]

    static func installHooks(
        scriptPath: String, approvalScriptPath: String, wakeScriptPath: String, configPath: String? = nil
    ) throws {
        let path = try ConfigFileUtils.resolveConfigPath(configPath ?? defaultConfigPath)
        let hooksDirectory = (path as NSString).deletingLastPathComponent
        if !FileManager.default.fileExists(atPath: hooksDirectory) {
            try FileManager.default.createDirectory(atPath: hooksDirectory, withIntermediateDirectories: true)
        }

        let pingHandler = handler(
            scriptPath: scriptPath,
            options: ["async": true, "timeout": statePingTimeoutSeconds]
        )
        let approvalHandler = handler(
            scriptPath: approvalScriptPath,
            options: ["timeout": ApprovalHookTiming.hookEntryTimeoutSeconds]
        )
        let wakeHandler = handler(
            scriptPath: wakeScriptPath,
            options: ["asyncRewake": true, "timeout": IPCWakeHookTiming.hookEntryTimeoutSeconds]
        )

        var hooks: [String: Any] = [:]
        for event in statePingEvents {
            var handlers = [pingHandler]
            if event == ApprovalHookEvent.name {
                handlers.append(approvalHandler)
            }
            if wakeEvents.contains(event) {
                handlers.append(wakeHandler)
            }
            hooks[event] = [["hooks": handlers]]
        }

        guard let data = try? JSONSerialization.data(
            withJSONObject: ["hooks": hooks], options: [.prettyPrinted, .sortedKeys]
        ) else {
            throw MomongaHooksConfigError.writeFailed("JSON encoding failed")
        }
        try ConfigFileUtils.withExclusiveConfig(path: path, mode: 0o600, restoreModeOnNoWrite: true) { _ in data }
    }

    static func removeHooks(configPath: String? = nil) throws {
        let path = configPath ?? defaultConfigPath
        try ConfigFileUtils.withExclusiveConfig(path: path) { _ in nil }
    }

    static func areHooksInstalled(configPath: String? = nil) -> Bool {
        guard let path = try? ConfigFileUtils.resolveConfigPath(configPath ?? defaultConfigPath),
              let data = FileManager.default.contents(atPath: path),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = root["hooks"] as? [String: Any] else {
            return false
        }
        return hooks.values.contains { event in
            guard let groups = event as? [[String: Any]] else { return false }
            return groups.contains { group in
                guard let handlers = group["hooks"] as? [[String: Any]] else { return false }
                return handlers.contains {
                    ($0["command"] as? String)?.contains(AgentHookScript.fileName) == true
                }
            }
        }
    }

    private static func handler(scriptPath: String, options: [String: Any]) -> [String: Any] {
        var handler: [String: Any] = [
            "type": "command",
            "command": "\"\(scriptPath)\" \(AgentEntry.momongaKind)",
            "hosts": hosts,
            "keepEnv": keepEnv,
        ]
        handler.merge(options) { _, new in new }
        return handler
    }

    static var defaultConfigPath: String {
        AgentToolPaths.momongaConfigDirectory + "/hooks/" + fileName
    }
}
