import Foundation

enum GhosttyResourcesDirEnvironment {
    static let variableName = "GHOSTTY_RESOURCES_DIR"

    static func apply(_ resolvedPath: String?) {
        guard let resolvedPath else {
            return
        }
        LaunchEnvironment.set(variableName, resolvedPath)
    }
}
