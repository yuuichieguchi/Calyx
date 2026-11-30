import CoreServices
import Foundation
import OSLog

private let logger = Logger(subsystem: "com.calyx.terminal", category: "ShellIntegrationFolderWatcher")

@MainActor
final class ShellIntegrationFolderWatcher {

    private let root: URL
    private let trackingEnabled: @MainActor () -> Bool
    private var stream: FSEventStreamRef?
    private(set) var syncCount = 0

    init(root: URL, trackingEnabled: @escaping @MainActor () -> Bool) {
        self.root = root
        self.trackingEnabled = trackingEnabled
    }

    isolated deinit {
        stop()
    }

    func start() {
        guard stream == nil else { return }
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let flags = UInt32(
            kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagWatchRoot
                | kFSEventStreamCreateFlagNoDefer
        )
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            { _, info, _, _, _, _ in
                guard let info else { return }
                let watcher = Unmanaged<ShellIntegrationFolderWatcher>.fromOpaque(info).takeUnretainedValue()
                MainActor.assumeIsolated {
                    watcher.folderDidChange()
                }
            },
            &context,
            [root.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.05,
            flags
        ) else {
            logger.error("Failed to create the file system event stream for \(self.root.path, privacy: .public)")
            return
        }
        FSEventStreamSetDispatchQueue(created, DispatchQueue.main)
        guard FSEventStreamStart(created) else {
            logger.error("Failed to start the file system event stream for \(self.root.path, privacy: .public)")
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return
        }
        stream = created
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func folderDidChange() {
        let enabled = trackingEnabled()
        guard ShellIntegrationActivation.folderHasDrift(root: root, trackingEnabled: enabled) else { return }
        syncCount += 1
        ShellIntegrationActivation.syncFolder(root: root, trackingEnabled: enabled)
    }
}
