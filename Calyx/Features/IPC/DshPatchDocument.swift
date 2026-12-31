// DshPatchDocument.swift
// Calyx
//
// Shared YAML patch-document helpers for `~/.dsh/cordis.patch.yml`, used
// by both `DshConfigManager` (the `# BEGIN CALYX IPC` block) and
// `DshPluginManager` (the `# BEGIN CALYX HOOKS` block).
//
// DeepSeek Harness (`@deepseek-ai/dsh-app-boot`) parses `$DSH_HOME/cordis.patch.yml`
// through `parsePatchList`, which requires any existing file to evaluate
// to a top-level YAML array (`Array.isArray(parsed)`). A missing file is
// accepted (`ENOENT -> undefined`), and `PROFILE_PATCH_TEMPLATE` represents
// an empty patch file as `[]` (optionally preceded by `#` comment lines).
// An existing 0-byte or comment-only file parses to `undefined` and fails
// DSH profile startup. These helpers keep `MarkerConfigDocumentEditor`'s
// non-deletion and byte-preservation guarantees intact while translating
// between an empty top-level `[]` placeholder and active `- insert:` blocks.

import Foundation

enum DshPatchDocumentError: Error, LocalizedError {
    case invalidScalarValue

    var errorDescription: String? {
        switch self {
        case .invalidScalarValue:
            return "Cannot write value: contains control characters that are not safe in a YAML single-quoted scalar"
        }
    }
}

enum DshPatchDocument {

    /// Encodes `value` as a YAML single-quoted scalar (`'...'`), doubling
    /// any embedded `'`. Control characters below 0x20 (except `\t`) are
    /// rejected rather than emitted as raw multi-line scalars.
    static func yamlSingleQuotedScalar(_ value: String) throws -> String {
        var out = "'"
        for scalar in value.unicodeScalars {
            if scalar.value < 0x20 && scalar != "\t" {
                throw DshPatchDocumentError.invalidScalarValue
            }
            if scalar == "'" {
                out.append("''")
            } else {
                out.append(Character(scalar))
            }
        }
        out.append("'")
        return out
    }

    /// Removes a standalone top-level `[]` empty-array placeholder line
    /// when `current` contains no other YAML content lines (only blank
    /// lines and `#` comments). If `current` holds any real YAML entry or
    /// marker, returns `current` untouched.
    static func stripStandaloneEmptyArrayPlaceholder(in current: Data?) -> Data? {
        guard let current, !current.isEmpty else { return current }
        let bytes = Array(current)
        let doc = LineDoc(bytes: bytes)

        var placeholderLineIndex: Int?
        for index in doc.lines.indices {
            let raw = doc.lineBytes(doc.lines[index])
            let trimmed = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if placeholderLineIndex == nil,
               doc.leadingSpaceCount(doc.lines[index]) == 0,
               isStandaloneEmptyArrayLine(trimmed) {
                placeholderLineIndex = index
            } else {
                return current
            }
        }

        guard let target = placeholderLineIndex else { return current }
        var result: [UInt8] = []
        if target > 0 {
            result.append(contentsOf: doc.rawBytes(forLines: 0..<target))
        }
        if target + 1 < doc.lines.count {
            result.append(contentsOf: doc.rawBytes(forLines: (target + 1)..<doc.lines.count))
        }
        return Data(result)
    }

    /// Restores a top-level `[]` line when removing a Calyx managed block
    /// from `original` leaves `removed` with zero non-blank, non-comment
    /// YAML lines. When `removed == original` (no block was present to
    /// remove), returns `removed` untouched so a no-op disable never writes
    /// to disk.
    static func restoreEmptyArrayPlaceholderIfNeeded(
        afterRemovingFrom original: Data?,
        removed: Data?
    ) -> Data? {
        guard let original, let removed, removed != original else { return removed }
        let bytes = Array(removed)
        let doc = LineDoc(bytes: bytes)

        let hasYAMLContent = doc.lines.indices.contains { index in
            let trimmed = String(decoding: doc.lineBytes(doc.lines[index]), as: UTF8.self)
                .trimmingCharacters(in: .whitespaces)
            return !trimmed.isEmpty && !trimmed.hasPrefix("#")
        }
        if hasYAMLContent { return removed }

        let eol = LineDoc(bytes: Array(original)).detectEOL()
        var out = bytes
        if !out.isEmpty, out.last != UInt8(ascii: "\n") {
            out.append(contentsOf: eol)
        }
        out.append(contentsOf: Array("[]".utf8))
        out.append(contentsOf: eol)
        return Data(out)
    }

    /// Extracts every foreign line inside `bodyLines` that is NOT part of
    /// Calyx's `- insert:` entries identified by `ownedItemIDs` (e.g.
    /// `"- id: calyx-ipc"`).
    ///
    /// - If no owned `- id: <id>` line is present anywhere in `bodyLines`,
    ///   nothing can be positively identified as Calyx's own, so the entire
    ///   span is preserved verbatim.
    /// - Each `- id: <owned>` list item and all immediately following lines
    ///   indented strictly deeper than that `-` item's indent are removed.
    /// - A parent `- insert:` line at shallower indent is kept if and only
    ///   if at least one foreign child line indented strictly deeper than
    ///   `- insert:` remains beneath it.
    static func foreignInsertItemsBytes(
        in doc: LineDoc,
        bodyLines: Range<Int>,
        ownedItemIDs: Set<String>
    ) -> [UInt8] {
        let ownedPrefixes = ownedItemIDs.map { "- id: \($0)" }
        let ownedStarts = bodyLines.filter { index in
            let trimmed = lineString(doc, index).trimmingCharacters(in: .whitespaces)
            return ownedPrefixes.contains { prefix in
                guard trimmed.hasPrefix(prefix) else { return false }
                let rest = trimmed.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
                return rest.isEmpty || rest.hasPrefix("#")
            }
        }

        guard !ownedStarts.isEmpty else {
            return doc.rawBytes(forLines: bodyLines)
        }

        var ownIndices = Set<Int>()
        for start in ownedStarts {
            let itemIndent = doc.leadingSpaceCount(doc.lines[start])
            var end = start + 1
            while end < bodyLines.upperBound {
                let raw = doc.lineBytes(doc.lines[end])
                if raw.isEmpty { break }
                if doc.leadingSpaceCount(doc.lines[end]) <= itemIndent { break }
                end += 1
            }
            ownIndices.formUnion(start..<end)
        }

        var dropInsertHeaderIndices = Set<Int>()
        for index in bodyLines where !ownIndices.contains(index) {
            let trimmed = lineString(doc, index).trimmingCharacters(in: .whitespaces)
            guard trimmed == "- insert:" || trimmed.hasPrefix("- insert: #") else { continue }
            let insertIndent = doc.leadingSpaceCount(doc.lines[index])
            var scan = index + 1
            var hasForeignChild = false
            while scan < bodyLines.upperBound {
                let raw = doc.lineBytes(doc.lines[scan])
                let trimmedChild = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespaces)
                if !raw.isEmpty && !trimmedChild.hasPrefix("#") && doc.leadingSpaceCount(doc.lines[scan]) <= insertIndent {
                    break
                }
                if !ownIndices.contains(scan) && !trimmedChild.isEmpty && !trimmedChild.hasPrefix("#") {
                    hasForeignChild = true
                }
                scan += 1
            }
            if !hasForeignChild {
                dropInsertHeaderIndices.insert(index)
            }
        }

        var result: [UInt8] = []
        for index in bodyLines {
            if ownIndices.contains(index) || dropInsertHeaderIndices.contains(index) { continue }
            result.append(contentsOf: doc.rawBytes(forLines: index..<(index + 1)))
        }
        return result
    }

    static func lineString(_ doc: LineDoc, _ index: Int) -> String {
        String(decoding: doc.lineBytes(doc.lines[index]), as: UTF8.self)
    }

    private static func isStandaloneEmptyArrayLine(_ trimmed: String) -> Bool {
        guard trimmed.hasPrefix("[]") else { return false }
        let rest = trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty || rest.hasPrefix("#")
    }
}
