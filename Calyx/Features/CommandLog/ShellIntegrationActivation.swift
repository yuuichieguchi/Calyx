import Foundation
import OSLog

private let logger = Logger(subsystem: "com.calyx.terminal", category: "ShellIntegrationActivation")

@MainActor
enum ShellIntegrationActivation {

    private struct PreviousSync {
        let succeeded: Bool
        let trackingEnabled: Bool
    }

    private static var previousSync: PreviousSync?
    static private(set) var hasIntegrationProblem = false

    #if DEBUG
    static var _errorReporterForTesting: ((String) -> Void)?
    static var _warningReporterForTesting: ((String) -> Void)?
    static var _installRootOverrideForTesting: URL?

    static func _resetSessionStateForTesting() {
        previousSync = nil
        hasIntegrationProblem = false
    }
    #endif

    static func prepareAtLaunch(root: URL, trackingEnabled: Bool) {
        CalyxShellIntegrationEnvironment.originalLaunchValues = CalyxShellIntegrationEnvironment.originalLaunchValues(
            rootDirectory: root,
            launchZdotdir: LaunchEnvironment.value(CalyxShellIntegrationEnvironment.zdotdirVariableName),
            launchCalyxZshZdotdir: LaunchEnvironment.value(CalyxShellIntegrationEnvironment.originalZdotdirVariableName),
            launchXdgDataDirs: LaunchEnvironment.value(CalyxShellIntegrationEnvironment.xdgDataDirsVariableName)
        )
        if installScripts(root: root) {
            let originals = CalyxShellIntegrationEnvironment.originalLaunchValues
            let relay = CalyxShellIntegrationEnvironment.relayVariables(
                rootDirectory: root,
                launchZdotdir: originals.zdotdir,
                launchXdgDataDirs: originals.xdgDataDirs
            )
            for (name, value) in relay.sorted(by: { $0.key < $1.key }) {
                LaunchEnvironment.set(name, value)
            }
        } else {
            hasIntegrationProblem = true
            logger.error("Command tracking is unavailable until Calyx is relaunched: the shell integration could not be installed at launch")
        }
        syncFolder(root: root, trackingEnabled: trackingEnabled)
    }

    static func syncFolderForNewPane() {
        #if DEBUG
        let root = _installRootOverrideForTesting ?? ShellIntegrationInstaller.defaultInstallDirectory
        #else
        let root = ShellIntegrationInstaller.defaultInstallDirectory
        #endif
        syncFolder(root: root, trackingEnabled: CommandTrackingSettings.trackingEnabled)
    }

    static func folderHasDrift(root: URL, trackingEnabled: Bool) -> Bool {
        !ShellIntegrationInstaller.isInstalled(inDirectory: root)
            || ShellIntegrationInstaller.isTrackingMarkerPresent(inDirectory: root) != trackingEnabled
    }

    static func syncFolder(root: URL, trackingEnabled: Bool) {
        let scriptsMissing = !ShellIntegrationInstaller.isInstalled(inDirectory: root)
        let markerPresent = ShellIntegrationInstaller.isTrackingMarkerPresent(inDirectory: root)
        let externalDrift: Bool
        if let previousSync, previousSync.succeeded {
            externalDrift = scriptsMissing || markerPresent != previousSync.trackingEnabled
        } else {
            externalDrift = false
        }

        let installSucceeded = !scriptsMissing || installScripts(root: root)
        let markerSucceeded = applyTrackingMarker(enabled: trackingEnabled, root: root)
        previousSync = PreviousSync(succeeded: installSucceeded && markerSucceeded, trackingEnabled: trackingEnabled)

        guard externalDrift else { return }
        hasIntegrationProblem = true
        warn("The shell integration folder \(root.path) was changed outside Calyx; Calyx restored it, but commands run meanwhile may not have been tracked")
    }

    private static func installScripts(root: URL) -> Bool {
        do {
            _ = try ShellIntegrationInstaller.install(toDirectory: root)
            return true
        } catch {
            report("Failed to install shell integration into \(root.path): \(error)")
            return false
        }
    }

    private static func applyTrackingMarker(enabled: Bool, root: URL) -> Bool {
        do {
            if enabled {
                try ShellIntegrationInstaller.createTrackingMarker(inDirectory: root)
            } else {
                try ShellIntegrationInstaller.removeTrackingMarker(inDirectory: root)
            }
            return true
        } catch {
            report("Failed to \(enabled ? "create" : "remove") the command tracking marker in \(root.path): \(error)")
            return false
        }
    }

    private static func report(_ message: String) {
        logger.error("\(message, privacy: .public)")
        #if DEBUG
        _errorReporterForTesting?(message)
        #endif
    }

    private static func warn(_ message: String) {
        logger.warning("\(message, privacy: .public)")
        #if DEBUG
        _warningReporterForTesting?(message)
        #endif
    }
}
