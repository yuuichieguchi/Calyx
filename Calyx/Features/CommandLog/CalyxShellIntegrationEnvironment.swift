import Foundation
import os

enum CalyxShellIntegrationEnvironment {
    struct OriginalLaunchValues: Equatable, Sendable {
        let zdotdir: String?
        let xdgDataDirs: String?
    }

    private static let originalLaunchValuesStorage = OSAllocatedUnfairLock(
        initialState: OriginalLaunchValues(zdotdir: nil, xdgDataDirs: nil))

    static var originalLaunchValues: OriginalLaunchValues {
        get { originalLaunchValuesStorage.withLock { $0 } }
        set { originalLaunchValuesStorage.withLock { $0 = newValue } }
    }

    static let zdotdirVariableName = "ZDOTDIR"
    static let originalZdotdirVariableName = "CALYX_ZSH_ZDOTDIR"
    static let xdgDataDirsVariableName = "XDG_DATA_DIRS"

    private static let fishDefaultDataDirs = "/usr/local/share:/usr/share"

    static func originalLaunchValues(
        rootDirectory: URL,
        launchZdotdir: String?,
        launchCalyxZshZdotdir: String?,
        launchXdgDataDirs: String?
    ) -> OriginalLaunchValues {
        let zshDirectory = rootDirectory.appendingPathComponent("zsh").path
        let rootScalars = Array(rootDirectory.path.unicodeScalars)
        let launchIsCalyxZsh = launchZdotdir.map { $0.unicodeScalars.elementsEqual(zshDirectory.unicodeScalars) } ?? false
        let zdotdir = launchIsCalyxZsh ? launchCalyxZshZdotdir : launchZdotdir
        let xdgDataDirs = launchXdgDataDirs.flatMap { value -> String? in
            let remaining = value.unicodeScalars
                .split(separator: ":", omittingEmptySubsequences: false)
                .filter { !$0.elementsEqual(rootScalars) }
            guard !remaining.isEmpty else { return nil }
            var joined = String.UnicodeScalarView()
            for (index, entry) in remaining.enumerated() {
                if index > 0 { joined.append(":") }
                joined.append(contentsOf: entry)
            }
            return String(joined)
        }
        return OriginalLaunchValues(zdotdir: zdotdir, xdgDataDirs: xdgDataDirs)
    }

    static func relayVariables(rootDirectory: URL, launchZdotdir: String?, launchXdgDataDirs: String?) -> [String: String] {
        let zshDirectory = rootDirectory.appendingPathComponent("zsh").path
        let rootPath = rootDirectory.path
        var relay = [zdotdirVariableName: zshDirectory]

        if let launchZdotdir, launchZdotdir != zshDirectory {
            relay[originalZdotdirVariableName] = launchZdotdir
        }

        if let launchXdgDataDirs {
            let entries = launchXdgDataDirs.split(separator: ":", omittingEmptySubsequences: false)
            if !entries.contains(Substring(rootPath)) {
                relay[xdgDataDirsVariableName] = launchXdgDataDirs + ":" + rootPath
            }
        } else {
            relay[xdgDataDirsVariableName] = rootPath + ":" + fishDefaultDataDirs
        }
        return relay
    }
}
