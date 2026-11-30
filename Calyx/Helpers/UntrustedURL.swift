import Foundation
import UniformTypeIdentifiers

struct UntrustedURL: Equatable {
    enum DenialReason: Equatable {
        case malformedURL
        case unsafeCharacters
        case invalidWebURL
        case inaccessibleFile
        case unsafeFile

        var message: String {
            switch self {
            case .malformedURL:
                return "Calyx did not open this because it is not a complete link it can open."
            case .unsafeCharacters:
                return "The link hides invisible characters or line breaks that could disguise where it leads."
            case .invalidWebURL:
                return "The web link has no usable host name."
            case .inaccessibleFile:
                return "The file or folder the link points to is missing or is not an ordinary file or folder."
            case .unsafeFile:
                return "Opening the local item this link points to could run code."
            }
        }
    }

    enum Decision: Equatable {
        case allow(URL)
        case confirm(URL)
        case deny(DenialReason)
    }

    let string: String

    init(_ string: String) {
        self.string = string
    }

    var decision: Decision {
        if string.isEmpty { return .deny(.malformedURL) }
        if Self.containsUnsafeCharacters(string) { return .deny(.unsafeCharacters) }
        guard let parsed = URL(string: string), let scheme = parsed.scheme, !scheme.isEmpty else {
            return .deny(.malformedURL)
        }
        switch scheme.lowercased() {
        case "http", "https":
            guard let host = parsed.host, !host.isEmpty else { return .deny(.invalidWebURL) }
            return .allow(parsed)
        case "mailto":
            let address = URLComponents(url: parsed, resolvingAgainstBaseURL: false)?.path ?? ""
            return address.isEmpty ? .deny(.malformedURL) : .allow(parsed)
        case "file":
            return Self.judgeLocalTarget(parsed)
        default:
            return .confirm(parsed)
        }
    }

    static func runsCode(pathExtension: String, contentType: UTType?, isDirectory: Bool, isExecutable: Bool) -> Bool {
        codeRunningExtensions.contains(pathExtension.lowercased())
            || codeRunningTypes.contains { contentType?.conforms(to: $0) == true }
            || (!isDirectory && isExecutable)
    }

    static func containsUnsafeCharacters(_ value: String) -> Bool {
        value.unicodeScalars.contains(where: isHidingScalar)
    }

    var displayString: String {
        let shown: String
        if let parsed = URL(string: string), parsed.scheme != nil {
            shown = parsed.isFileURL ? Self.canonicalLocation(of: parsed).path : string
        } else {
            shown = URL(filePath: string).standardizedFileURL.path
        }
        return shown.unicodeScalars.reduce(into: "") { output, scalar in
            if Self.isHidingScalar(scalar) {
                output += "\\u{" + String(scalar.value, radix: 16, uppercase: true) + "}"
            } else {
                output.unicodeScalars.append(scalar)
            }
        }
    }
}

private extension UntrustedURL {
    static let hidingScalarRanges: [ClosedRange<UInt32>] = [
        0x0000...0x001F,
        0x007F...0x009F,
        0x061C...0x061C,
        0x200B...0x200F,
        0x202A...0x202E,
        0x2066...0x2069,
        0x2028...0x2029,
        0x2060...0x2060,
        0xFEFF...0xFEFF,
    ]

    static let codeRunningExtensions: Set<String> = [
        "action", "app", "applescript", "class", "command", "desktop", "inetloc", "jar",
        "mobileconfig", "mpkg", "pkg", "scpt", "terminal", "tool", "url", "webloc", "workflow",
    ]

    static let codeRunningTypes: [UTType] = [.application, .executable, .script]

    static func isHidingScalar(_ scalar: Unicode.Scalar) -> Bool {
        hidingScalarRanges.contains { $0.contains(scalar.value) }
    }

    static func canonicalLocation(of url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    static func judgeLocalTarget(_ url: URL) -> Decision {
        guard url.isFileURL, url.query == nil, url.fragment == nil else { return .deny(.malformedURL) }
        if let host = url.host, !host.isEmpty, host.caseInsensitiveCompare("localhost") != .orderedSame {
            return .deny(.malformedURL)
        }

        let target = canonicalLocation(of: url)
        let facts: URLResourceValues
        do {
            facts = try target.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey, .isExecutableKey, .isRegularFileKey])
        } catch {
            return .deny(.inaccessibleFile)
        }

        let isFolder = facts.isDirectory == true
        guard isFolder || facts.isRegularFile == true else { return .deny(.inaccessibleFile) }

        let blocked = runsCode(
            pathExtension: target.pathExtension,
            contentType: facts.contentType,
            isDirectory: isFolder,
            isExecutable: facts.isExecutable == true)
        return blocked ? .deny(.unsafeFile) : .allow(target)
    }
}
