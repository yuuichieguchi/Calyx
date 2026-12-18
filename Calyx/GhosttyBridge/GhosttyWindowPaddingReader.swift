import Foundation

enum GhosttyWindowPaddingReader {

    static func defaultGhosttyConfigPaths(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        let xdgBase: URL
        if let xdg = environment["XDG_CONFIG_HOME"], !xdg.isEmpty {
            xdgBase = URL(fileURLWithPath: xdg, isDirectory: true)
        } else {
            xdgBase = homeDirectory.appendingPathComponent(".config", isDirectory: true)
        }

        let xdgDir = xdgBase.appendingPathComponent("ghostty", isDirectory: true)
        let appSupportDir = homeDirectory
            .appendingPathComponent("Library/Application Support/com.mitchellh.ghostty", isDirectory: true)

        return [
            xdgDir.appendingPathComponent("config", isDirectory: false),
            xdgDir.appendingPathComponent("config.ghostty", isDirectory: false),
            appSupportDir.appendingPathComponent("config", isDirectory: false),
            appSupportDir.appendingPathComponent("config.ghostty", isDirectory: false),
        ]
    }

    static func readDefault(glassPresetURL: URL? = nil) -> HorizontalPadding {
        readConfiguredHorizontalPadding(
            defaultPaths: defaultGhosttyConfigPaths(),
            glassPresetURL: glassPresetURL
        )
    }

    static func readConfiguredHorizontalPadding(
        defaultPaths: [URL],
        glassPresetURL: URL? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> HorizontalPadding {
        var current = HorizontalPadding.ghosttyDefault
        var queuedConfigFiles: [URL] = []

        for url in defaultPaths {
            processFile(
                at: url,
                homeDirectory: homeDirectory,
                fileManager: fileManager,
                currentPadding: &current,
                queuedConfigFiles: &queuedConfigFiles
            )
        }

        var visited: Set<String> = []
        var index = 0
        while index < queuedConfigFiles.count {
            let url = queuedConfigFiles[index]
            index += 1
            let canonicalPath = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard visited.insert(canonicalPath).inserted else { continue }
            processFile(
                at: url,
                homeDirectory: homeDirectory,
                fileManager: fileManager,
                currentPadding: &current,
                queuedConfigFiles: &queuedConfigFiles
            )
        }

        if let glassPresetURL {
            var ignoredIncludes: [URL] = []
            processFile(
                at: glassPresetURL,
                homeDirectory: homeDirectory,
                fileManager: fileManager,
                currentPadding: &current,
                queuedConfigFiles: &ignoredIncludes
            )
        }

        return current
    }

    static func parseWindowPaddingX(_ rawValue: String) -> HorizontalPadding? {
        let trimmed = stripSurroundingQuotes(rawValue.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.split(separator: ",", omittingEmptySubsequences: false)
        switch parts.count {
        case 1:
            let token = parts[0].trimmingCharacters(in: .whitespaces)
            guard let value = UInt32(token) else { return nil }
            let cg = CGFloat(value)
            return HorizontalPadding(left: cg, right: cg)
        case 2:
            let leftToken = parts[0].trimmingCharacters(in: .whitespaces)
            let rightToken = parts[1].trimmingCharacters(in: .whitespaces)
            guard let left = UInt32(leftToken), let right = UInt32(rightToken) else { return nil }
            return HorizontalPadding(left: CGFloat(left), right: CGFloat(right))
        default:
            return nil
        }
    }

    private static func processFile(
        at url: URL,
        homeDirectory: URL,
        fileManager: FileManager,
        currentPadding: inout HorizontalPadding,
        queuedConfigFiles: inout [URL]
    ) {
        let path = url.path
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return
        }
        guard let contents = try? String(contentsOf: url, encoding: .utf8) else {
            return
        }

        let baseDir = url.deletingLastPathComponent()
        for rawLine in contents.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#"),
                  let eqIndex = trimmed.firstIndex(of: "=") else {
                continue
            }

            let key = trimmed[trimmed.startIndex..<eqIndex].trimmingCharacters(in: .whitespaces)
            let rawValue = String(trimmed[trimmed.index(after: eqIndex)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)

            switch key {
            case "window-padding-x":
                if rawValue.isEmpty {
                    currentPadding = .ghosttyDefault
                } else if let parsed = parseWindowPaddingX(rawValue) {
                    currentPadding = parsed
                }
            case "config-file":
                if rawValue.isEmpty {
                    queuedConfigFiles.removeAll()
                } else if let resolved = resolveConfigFilePath(rawValue, relativeTo: baseDir, homeDirectory: homeDirectory) {
                    queuedConfigFiles.append(resolved)
                }
            default:
                break
            }
        }
    }

    private static func resolveConfigFilePath(
        _ rawValue: String,
        relativeTo baseDir: URL,
        homeDirectory: URL
    ) -> URL? {
        var value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("?") {
            value = String(value.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        value = stripSurroundingQuotes(value).trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("?") {
            value = String(value.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        guard !value.isEmpty else { return nil }

        if value == "~" {
            return homeDirectory
        }
        if value.hasPrefix("~/") {
            let suffix = String(value.dropFirst(2))
            return homeDirectory.appendingPathComponent(suffix, isDirectory: false)
        }
        if value.hasPrefix("/") {
            return URL(fileURLWithPath: value, isDirectory: false)
        }
        return baseDir.appendingPathComponent(value, isDirectory: false)
    }

    private static func stripSurroundingQuotes(_ text: String) -> String {
        guard text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") else {
            return text
        }
        return String(text.dropFirst().dropLast())
    }
}
