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
        title.localizedCaseInsensitiveContains(AgentEntry.codeBuddyKind) ||
        isOmpTitle(title) ||
        title.utf8.reversed().starts(with: momongaTitleSuffix.utf8.reversed())
    }

    /// Matches Oh My Pi (`omp`) terminal titles (`π > label`, `π ⠋ label`,
    /// `π ! label`, `π: label`, `π`, optional `tui.titlePrefix` before `π`,
    /// or native `omp` / `omp · #123`) without false-matching ordinary
    /// English words containing `"omp"` (`compile`, `compose`, `prompt`).
    private static func isOmpTitle(_ title: String) -> Bool {
        if title == "π"
            || title.hasPrefix("π ")
            || title.hasPrefix("π:")
            || title.contains(" π ")
            || title.contains(" π:")
            || title.hasSuffix(" π") {
            return true
        }
        if title.caseInsensitiveCompare(AgentEntry.ompKind) == .orderedSame {
            return true
        }
        if title.lowercased().hasPrefix("omp · #") {
            return true
        }
        return false
    }
}
