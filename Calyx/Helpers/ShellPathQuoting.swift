import Foundation

enum ShellPathQuoting {
    static func quote(_ path: String) -> String {
        let scalars = path.unicodeScalars
        if !scalars.isEmpty && scalars.allSatisfy(isSafe) {
            return path
        }
        var quoted = String.UnicodeScalarView()
        quoted.append("'")
        for scalar in scalars {
            switch scalar {
            case "'":
                quoted.append(contentsOf: "'\\''".unicodeScalars)
            case "\\":
                quoted.append(contentsOf: "'\\\\'".unicodeScalars)
            default:
                quoted.append(scalar)
            }
        }
        quoted.append("'")
        return String(quoted)
    }

    private static func isSafe(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "A"..."Z", "a"..."z", "0"..."9",
             "/", ".", "_", "-", "+", ",", ":", "@":
            return true
        default:
            return false
        }
    }
}
