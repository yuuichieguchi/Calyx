import Foundation
import GhosttyKit

final class ClipboardCStructFixture {
    struct Entry {
        var mime: String
        var bytes: [UInt8]?
    }

    private var allocations: [UnsafeMutableRawPointer] = []

    deinit {
        allocations.forEach { $0.deallocate() }
    }

    func cString(_ value: String) -> UnsafePointer<CChar> {
        let utf8 = Array(value.utf8CString)
        let buffer = UnsafeMutablePointer<CChar>.allocate(capacity: utf8.count)
        buffer.initialize(from: utf8, count: utf8.count)
        allocations.append(UnsafeMutableRawPointer(buffer))
        return UnsafePointer(buffer)
    }

    func bytes(_ value: [UInt8]) -> UnsafePointer<CChar> {
        let buffer = UnsafeMutablePointer<CChar>.allocate(capacity: max(value.count, 1))
        for (index, byte) in value.enumerated() {
            buffer[index] = CChar(bitPattern: byte)
        }
        allocations.append(UnsafeMutableRawPointer(buffer))
        return UnsafePointer(buffer)
    }

    func contents(_ entries: [Entry]) -> UnsafePointer<ghostty_clipboard_content_s> {
        let buffer = UnsafeMutablePointer<ghostty_clipboard_content_s>.allocate(capacity: max(entries.count, 1))
        for (index, entry) in entries.enumerated() {
            buffer[index] = ghostty_clipboard_content_s(
                mime: cString(entry.mime),
                data: entry.bytes.map { bytes($0) },
                len: entry.bytes?.count ?? 0
            )
        }
        allocations.append(UnsafeMutableRawPointer(buffer))
        return UnsafePointer(buffer)
    }

    func rawContents(_ values: [ghostty_clipboard_content_s]) -> UnsafePointer<ghostty_clipboard_content_s> {
        let buffer = UnsafeMutablePointer<ghostty_clipboard_content_s>.allocate(capacity: max(values.count, 1))
        for (index, value) in values.enumerated() {
            buffer[index] = value
        }
        allocations.append(UnsafeMutableRawPointer(buffer))
        return UnsafePointer(buffer)
    }

    func stringArray(_ values: [String?]) -> UnsafePointer<UnsafePointer<CChar>?> {
        let buffer = UnsafeMutablePointer<UnsafePointer<CChar>?>.allocate(capacity: max(values.count, 1))
        for (index, value) in values.enumerated() {
            buffer[index] = value.map { cString($0) }
        }
        allocations.append(UnsafeMutableRawPointer(buffer))
        return UnsafePointer(buffer)
    }

    func confirm(
        _ entries: [Entry],
        available: [String?] = [],
        name: String? = nil,
        canRemember: Bool = false
    ) -> UnsafePointer<ghostty_clipboard_confirm_s> {
        let buffer = UnsafeMutablePointer<ghostty_clipboard_confirm_s>.allocate(capacity: 1)
        buffer.initialize(to: ghostty_clipboard_confirm_s(
            contents: entries.isEmpty ? nil : contents(entries),
            contents_len: entries.count,
            available: available.isEmpty ? nil : stringArray(available),
            available_len: available.count,
            name: name.map { cString($0) },
            can_remember: canRemember
        ))
        allocations.append(UnsafeMutableRawPointer(buffer))
        return UnsafePointer(buffer)
    }
}
