import Foundation

enum LivenessProof {

    static let nonceHeader = "X-Calyx-Liveness-Nonce"

    static let domainPrefix = "liveness\n"

    static func message(nonce: String) -> Data {
        Data((domainPrefix + nonce).utf8)
    }
}
