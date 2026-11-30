import GhosttyKit

enum ClipboardRequest: Equatable {
    case paste
    case osc52Read
    case osc52Write
    case kittyRead
    case kittyWrite

    static func from(_ request: ghostty_clipboard_request_e) -> ClipboardRequest? {
        switch request {
        case GHOSTTY_CLIPBOARD_REQUEST_PASTE:
            return .paste
        case GHOSTTY_CLIPBOARD_REQUEST_OSC_52_READ:
            return .osc52Read
        case GHOSTTY_CLIPBOARD_REQUEST_OSC_52_WRITE:
            return .osc52Write
        case GHOSTTY_CLIPBOARD_REQUEST_KITTY_READ:
            return .kittyRead
        case GHOSTTY_CLIPBOARD_REQUEST_KITTY_WRITE:
            return .kittyWrite
        default:
            return nil
        }
    }

    var windowTitle: String {
        switch self {
        case .paste:
            return "Warning: Potentially Unsafe Paste"
        case .osc52Read, .osc52Write, .kittyRead, .kittyWrite:
            return "Authorize Clipboard Access"
        }
    }

    var descriptionText: String {
        switch self {
        case .paste:
            return "The terminal is requesting to paste the following content. This may be dangerous if the content contains commands that could be executed."
        case .osc52Read:
            return "An application in the terminal is requesting to read your clipboard contents."
        case .osc52Write:
            return "An application in the terminal is requesting to write the following content to your clipboard."
        case .kittyRead:
            return "A program in the terminal wants to read your clipboard. Here is what it currently holds."
        case .kittyWrite:
            return "A program in the terminal wants to put new content on your clipboard. Here is what it would write."
        }
    }

    var cancelButtonTitle: String {
        switch self {
        case .paste: return "Cancel"
        case .osc52Read, .osc52Write, .kittyRead, .kittyWrite: return "Deny"
        }
    }

    var confirmButtonTitle: String {
        switch self {
        case .paste: return "Paste"
        case .osc52Read, .osc52Write, .kittyRead, .kittyWrite: return "Allow"
        }
    }
}
