// CommandEvent.swift
// Calyx
//
// Decoded form of a shell integration's command-lifecycle event, delivered
// over the /command-event control-socket path (JSON, snake_case, with
// base64-encoded free-text fields) -- mirrors AgentEvent's lenient
// JSONSerialization decode convention (see AgentEvent.decode(from:)).

import Foundation

struct CommandEvent: Sendable {
    enum Phase: String, Sendable, Equatable {
        case start, end
    }

    let phase: Phase
    let cmdID: String
    /// Decoded from the base64 JSON key `command_b64`. Mandatory for a
    /// `.start` event; absent for `.end`.
    let command: String?
    /// Decoded from the base64 JSON key `cwd_b64`.
    let cwd: String?
    /// JSON key `exit_code`.
    let exitCode: Int32?
    /// JSON key `ts`, epoch milliseconds.
    let ts: Date?
    /// JSON key `suspended` -- `true` only when the shell detected the
    /// pane's foreground job was merely stopped (e.g. Ctrl-Z), not
    /// exited; distinct from `exitCode`, which some shells cannot
    /// repurpose to report the same thing (see
    /// `ShellIntegrationInstaller.fishIntegrationBody(markerPath:)`'s doc comment).
    /// A JSON boolean decodes as itself; a numeric `0` or `1` decodes
    /// through Foundation's `NSNumber`-to-`Bool` bridge; any other type
    /// or number decodes as `false`. No shape fails the whole decode.
    let suspended: Bool

    /// A `let` property with an inline default is excluded from the
    /// compiler's synthesized memberwise initializer entirely (it is
    /// already initialized), so `suspended`'s default is provided here
    /// instead, keeping every other parameter's existing required
    /// shape and order for direct construction (as tests do).
    init(phase: Phase, cmdID: String, command: String?, cwd: String?, exitCode: Int32?, ts: Date?, suspended: Bool = false) {
        self.phase = phase
        self.cmdID = cmdID
        self.command = command
        self.cwd = cwd
        self.exitCode = exitCode
        self.ts = ts
        self.suspended = suspended
    }

    /// Decodes a shell integration's stdin/socket JSON payload.
    /// `phase` and `cmd_id` are mandatory; a `.start` event additionally
    /// requires `command_b64` to decode as valid base64. Unknown fields
    /// are tolerated.
    static func decode(from data: Data) -> CommandEvent? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let phaseRaw = object["phase"] as? String,
              let phase = Phase(rawValue: phaseRaw),
              let cmdID = object["cmd_id"] as? String else {
            return nil
        }

        let command: String?
        if let commandB64 = object["command_b64"] as? String {
            guard let decoded = decodeBase64String(commandB64) else { return nil }
            command = decoded
        } else {
            // command_b64 is only mandatory on a .start event; an .end
            // event carries no command of its own.
            guard phase != .start else { return nil }
            command = nil
        }

        let cwd: String?
        if let cwdB64 = object["cwd_b64"] as? String {
            guard let decoded = decodeBase64String(cwdB64) else { return nil }
            cwd = decoded
        } else {
            cwd = nil
        }

        var exitCode: Int32?
        if let rawExitCode = object["exit_code"] as? Int {
            exitCode = Int32(exactly: rawExitCode)
        }

        // See `suspended`'s doc comment for which JSON shapes decode
        // as `true` vs `false`.
        let suspended = (object["suspended"] as? Bool) ?? false

        // JSON numbers arrive as either Int or Double depending on how
        // JSONSerialization bridged the literal (same dual-cast as
        // LSPSession's request-id decode).
        var ts: Date?
        if let tsMillis = object["ts"] as? Int, Self.isPlausibleTsMillis(Double(tsMillis)) {
            ts = Date(timeIntervalSince1970: Double(tsMillis) / 1000)
        } else if let tsMillis = object["ts"] as? Double, Self.isPlausibleTsMillis(tsMillis) {
            ts = Date(timeIntervalSince1970: tsMillis / 1000)
        }

        return CommandEvent(phase: phase, cmdID: cmdID, command: command, cwd: cwd, exitCode: exitCode, ts: ts, suspended: suspended)
    }

    /// A `ts` below this (1e11 epoch-millisecond) threshold is
    /// implausible for a real "now" -- most plausibly an accidental
    /// epoch-SECONDS value (~1.7e9 for a current date) rather than
    /// milliseconds, which would otherwise decode into a bogus
    /// early-1970s `Date`.
    private static let minimumPlausibleTsMillis: Double = 100_000_000_000
    /// A `ts` above this (1e14 epoch-millisecond, ~year 5138) threshold
    /// is equally implausible -- most plausibly a corrupted/garbage
    /// value. Defense-in-depth: `CommandLogStore.finalize`'s own
    /// duration derivation independently clamps an implausible
    /// `endedAt - startedAt` gap rather than trapping, but rejecting an
    /// absurd `ts` here means it never reaches that far to begin with.
    private static let maximumPlausibleTsMillis: Double = 100_000_000_000_000

    /// A `ts` outside `[minimumPlausibleTsMillis, maximumPlausibleTsMillis]`
    /// is treated as if `ts` were absent, so ingest falls back to
    /// `CommandLogStore.now()`.
    private static func isPlausibleTsMillis(_ millis: Double) -> Bool {
        millis >= minimumPlausibleTsMillis && millis <= maximumPlausibleTsMillis
    }

    private static func decodeBase64String(_ base64: String) -> String? {
        guard let data = Data(base64Encoded: base64),
              let string = String(data: data, encoding: .utf8) else {
            return nil
        }
        return string
    }
}
