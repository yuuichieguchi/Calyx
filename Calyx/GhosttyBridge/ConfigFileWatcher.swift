// ConfigFileWatcher.swift
// Calyx
//
// Watches the ghostty config file for changes using DispatchSource.
// libghostty does not include a file watcher — this is the app runtime's responsibility.

import Foundation
import os

private let logger = Logger(subsystem: "com.calyx.terminal", category: "ConfigFileWatcher")

/// Watches the ghostty config file (and any config-file includes) for modifications.
/// Uses GCD DispatchSource for efficient kernel-level file monitoring.
@MainActor
final class ConfigFileWatcher {

    private var sources: [DispatchSourceFileSystemObject] = []
    private let onChange: @MainActor () -> Void

    /// Initialize and start watching the ghostty config file.
    /// - Parameter onChange: Called on the main thread when a config file is modified.
    init(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        startWatching()
    }

    deinit {
        for source in sources {
            source.cancel()
        }
    }

    private func startWatching() {
        // Collect all config paths to watch.
        var pathsToWatch: Set<String> = []

        // Get the config file path from ghostty.
        let ghosttyPath = GhosttyFFI.configOpenPath()
        defer { GhosttyFFI.freeString(ghosttyPath) }

        if let ptr = ghosttyPath.ptr {
            let pathData = Data(bytes: ptr, count: Int(ghosttyPath.len))
            if let configPath = String(data: pathData, encoding: .utf8),
               !configPath.isEmpty {
                pathsToWatch.insert(configPath)
            }
        }

        // Also watch every existing standard Ghostty config location (including XDG_CONFIG_HOME
        // and config.ghostty variants) so edits trigger hot-reload regardless of which path is active.
        for candidate in GhosttyWindowPaddingReader.defaultGhosttyConfigPaths() {
            if FileManager.default.fileExists(atPath: candidate.path) {
                pathsToWatch.insert(candidate.path)
            }
        }

        guard !pathsToWatch.isEmpty else {
            logger.warning("Could not determine any ghostty config path to watch")
            return
        }

        var watchedDirs: Set<String> = []
        for path in pathsToWatch.sorted() {
            watchFile(at: path)
            let dir = (path as NSString).deletingLastPathComponent
            if watchedDirs.insert(dir).inserted {
                watchDirectory(at: dir, fileName: (path as NSString).lastPathComponent)
            }
        }

        logger.info("Watching \(pathsToWatch.count) config path(s)")
    }

    private func watchFile(at path: String) {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else {
            logger.warning("Could not open config file for watching: \(path, privacy: .public)")
            return
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )

        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.handleFileEvent()
            }
        }

        source.setCancelHandler {
            close(fd)
        }

        source.resume()
        sources.append(source)
    }

    private func watchDirectory(at dirPath: String, fileName: String) {
        let fd = open(dirPath, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: .write,
            queue: .main
        )

        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.handleFileEvent()
            }
        }

        source.setCancelHandler {
            close(fd)
        }

        source.resume()
        sources.append(source)
    }

    private func handleFileEvent() {
        onChange()
    }
}
