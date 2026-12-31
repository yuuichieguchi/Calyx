// AgentEditedFile.swift
// Calyx
//
// The file paths an agent's tool call is about to write, recorded per
// surface so Mission Map can draw a conflict line between two panes
// editing the same file. Only a `PreToolUse` event carries this intent:
// a `PostToolUse` describes a call that already finished, and recording
// it too would only duplicate the same edit under a later timestamp.

import Foundation

// MARK: - Extractor

/// Pure mapping from one tool call's raw `tool_input` object to the file
/// paths that call writes.
///
/// - `Write` / `Edit` / `MultiEdit` -> `tool_input["file_path"]`
/// - `NotebookEdit` -> `tool_input["notebook_path"]`
/// - `apply_patch` (Codex) -> every `*** Add File: p`, `*** Update File: p`
///   and `*** Delete File: p` line of the patch text under
///   `tool_input["input"]`, or `tool_input["patch"]` when `input` is
///   absent. The key Codex uses is not confirmed against a live payload,
///   so both are read; a payload naming neither extracts nothing and the
///   map simply draws no conflict line for it.
/// - `Read` and every other tool, a missing key, or a non-string value
///   -> `[]`. `Read` is excluded on purpose: two agents reading the
///   same file is not a conflict.
///
/// Paths are returned exactly as the tool named them, in document order.
/// `apply_patch` paths are usually relative to the agent's cwd;
/// resolving them is the recorder's job, since only it knows the cwd.
enum AgentEditedFileExtractor {

    private static let filePathToolNames: Set<String> = ["Write", "Edit", "MultiEdit"]
    /// Oh My Pi (`path`) and DeepSeek Harness (`file_path`) lowercase file-writing tools.
    private static let lowercaseWriteToolNames: Set<String> = ["write", "edit"]
    /// Google Antigravity's file-writing tools, keyed by `Path`.
    private static let antigravityWriteToolNames: Set<String> = ["write_file", "edit_file"]
    private static let strReplaceEditorToolName = "str_replace_editor"
    private static let astEditToolName = "ast_edit"
    private static let notebookToolName = "NotebookEdit"
    private static let applyPatchToolName = "apply_patch"

    /// The `apply_patch` header prefixes that name a file the patch
    /// writes. `*** Move to:` is deliberately absent: it only ever
    /// follows an `*** Update File:` line, which already names the file.
    private static let patchFileHeaderPrefixes = [
        "*** Add File: ", "*** Update File: ", "*** Delete File: ",
    ]

    static func paths(toolName: String, toolInput: [String: Any]) -> [String] {
        if filePathToolNames.contains(toolName) {
            return nonEmptyString(toolInput["file_path"]).map { [$0] } ?? []
        }
        if lowercaseWriteToolNames.contains(toolName) {
            return (nonEmptyString(toolInput["file_path"]) ?? nonEmptyString(toolInput["path"])).map { [$0] } ?? []
        }
        if antigravityWriteToolNames.contains(toolName) {
            return (nonEmptyString(toolInput["Path"]) ?? nonEmptyString(toolInput["file_path"])).map { [$0] } ?? []
        }
        if toolName == strReplaceEditorToolName {
            if (toolInput["command"] as? String) == "view" {
                return []
            }
            return (nonEmptyString(toolInput["path"]) ?? nonEmptyString(toolInput["file_path"])).map { [$0] } ?? []
        }
        if toolName == astEditToolName {
            if (toolInput["dry_run"] as? Bool) == true {
                return []
            }
            guard let rawPaths = toolInput["paths"] as? [Any] else { return [] }
            return rawPaths.compactMap { nonEmptyString($0) }
        }
        if toolName == notebookToolName {
            return nonEmptyString(toolInput["notebook_path"]).map { [$0] } ?? []
        }
        if toolName == applyPatchToolName {
            guard let body = (toolInput["input"] as? String) ?? (toolInput["patch"] as? String) else {
                return []
            }
            return patchPaths(in: body)
        }
        return []
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let string = value as? String, !string.isEmpty else { return nil }
        return string
    }

    private static func patchPaths(in body: String) -> [String] {
        var paths: [String] = []
        for rawLine in body.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let prefix = patchFileHeaderPrefixes.first(where: { line.hasPrefix($0) }) else { continue }
            let path = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            if !path.isEmpty {
                paths.append(path)
            }
        }
        return paths
    }
}

// MARK: - Record

/// One file one surface's agent was about to write, at the moment its
/// `PreToolUse` hook arrived.
struct AgentEditedFile: Sendable, Equatable {
    let surfaceID: UUID
    /// Absolute when the recorder could resolve it (see
    /// `AgentRegistry.handleHookEvent`), otherwise exactly as the tool
    /// named it.
    let path: String
    let toolName: String
    let at: Date
}

// MARK: - Log

/// The most recent edited-file records across every surface, newest
/// last. A bounded ring rather than a per-surface history: Mission Map
/// only ever asks "who touched this file recently", so records older
/// than the capacity carry no information worth keeping.
///
/// A process-wide singleton for the same reason `AgentRegistry.shared`
/// is one: hook events arrive app-wide, and every window's map reads the
/// same log, filtering to its own panes.
@MainActor
@Observable
final class AgentEditedFileLog {
    static let shared = AgentEditedFileLog()

    static let capacity = 256

    private var log = BoundedLog<AgentEditedFile>(capacity: AgentEditedFileLog.capacity)

    /// The recorded files, oldest first.
    var records: [AgentEditedFile] { log.elements }

    /// Appends one record per path, evicting the oldest records past
    /// `capacity`. An empty `paths` records nothing.
    func record(surfaceID: UUID, paths: [String], toolName: String, at: Date) {
        for path in paths {
            log.append(AgentEditedFile(surfaceID: surfaceID, path: path, toolName: toolName, at: at))
        }
    }

    /// Drops every record for `surfaceID`: a destroyed pane can no longer
    /// conflict with anything.
    func removeAll(for surfaceID: UUID) {
        log.removeAll { $0.surfaceID == surfaceID }
    }

    func reset() {
        log.removeAll()
    }
}

enum MomongaEditedPath {
    private static let slash: Unicode.Scalar = "/"
    private static let dot: Unicode.Scalar = "."

    static func resolved(_ path: String, projectDir: String?) -> String? {
        guard let first = path.unicodeScalars.first else { return nil }
        if first == slash { return normalized(path) }
        guard let projectDir else { return path }
        return normalized(projectDir + "/" + path)
    }

    private static func normalized(_ absolutePath: String) -> String {
        var components: [String.UnicodeScalarView.SubSequence] = []
        for component in absolutePath.unicodeScalars.split(separator: slash, omittingEmptySubsequences: true) {
            if component.elementsEqual([dot]) { continue }
            if component.elementsEqual([dot, dot]) {
                _ = components.popLast()
                continue
            }
            components.append(component)
        }
        var result = String.UnicodeScalarView()
        for component in components {
            result.append(slash)
            result.append(contentsOf: component)
        }
        return result.isEmpty ? "/" : String(result)
    }
}
