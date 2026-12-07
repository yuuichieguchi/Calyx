import Foundation

enum AgentPaneTitle {

    static let momongaTitleSuffix = " - " + AgentEntry.momongaKind

    static func isAgentTitle(_ title: String) -> Bool {
        title.localizedCaseInsensitiveContains("claude") ||
        title.localizedCaseInsensitiveContains(AgentEntry.codexKind) ||
        title.localizedCaseInsensitiveContains(AgentEntry.openCodeKind) ||
        title.localizedCaseInsensitiveContains("hermes") ||
        title.localizedCaseInsensitiveContains(AgentEntry.grokKind) ||
        title.localizedCaseInsensitiveContains(AgentEntry.antigravityKind) ||
        title.utf8.reversed().starts(with: momongaTitleSuffix.utf8.reversed())
    }
}
