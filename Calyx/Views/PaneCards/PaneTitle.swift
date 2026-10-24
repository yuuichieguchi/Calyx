import AppKit

enum PaneTitleResolver {

    static let fallbackTitle = "Terminal"

    static func resolve(title: String?, cwd: String?, home: String) -> String {
        if let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            return trimmed
        }
        if let cwd, !cwd.isEmpty {
            return abbreviate(path: cwd, home: home)
        }
        return fallbackTitle
    }

    private static func abbreviate(path: String, home: String) -> String {
        let prefix: String
        let remainder: String
        if path == home {
            return "~"
        } else if path.hasPrefix(home + "/") {
            prefix = "~"
            remainder = String(path.dropFirst(home.count + 1))
        } else {
            prefix = ""
            remainder = String(path.drop(while: { $0 == "/" }))
        }
        let components = remainder.split(separator: "/").map(String.init)
        guard !components.isEmpty else { return "/" }
        guard components.count > 2 else {
            return ([prefix] + components).joined(separator: "/")
        }
        return ([prefix, "…"] + components.suffix(2)).joined(separator: "/")
    }
}

@MainActor
final class PaneTitleTracker: NSObject {

    private(set) var displayTitle: String
    var onChange: ((String) -> Void)?

    private let home: String
    private var title: String?
    private var cwd: String?

    init(surfaceView: SurfaceView, initialTitle: String?, initialCwd: String?, home: String, notificationCenter: NotificationCenter) {
        self.home = home
        self.title = initialTitle
        self.cwd = initialCwd
        self.displayTitle = PaneTitleResolver.resolve(title: initialTitle, cwd: initialCwd, home: home)
        super.init()
        notificationCenter.addObserver(self, selector: #selector(handleSetTitle(_:)), name: .ghosttySetTitle, object: surfaceView)
        notificationCenter.addObserver(self, selector: #selector(handleSetPwd(_:)), name: .ghosttySetPwd, object: surfaceView)
    }

    @objc private func handleSetTitle(_ notification: Notification) {
        guard let newTitle = notification.userInfo?["title"] as? String else { return }
        title = newTitle
        refreshDisplayTitle()
    }

    @objc private func handleSetPwd(_ notification: Notification) {
        guard let newCwd = notification.userInfo?["pwd"] as? String else { return }
        cwd = newCwd
        refreshDisplayTitle()
    }

    private func refreshDisplayTitle() {
        let resolved = PaneTitleResolver.resolve(title: title, cwd: cwd, home: home)
        guard resolved != displayTitle else { return }
        displayTitle = resolved
        onChange?(resolved)
    }
}
