import Darwin
import Foundation

struct MomongaClientRecord: Sendable, Equatable {
    enum Ending: Sendable, Equatable {
        case open, soft, final
    }

    struct Child: Sendable, Equatable {
        let agentID: String
        var runID: String?
        var agentType: String?
        var state: AgentState
        var lastToolName: String?
        var lastToolSummary: String?
        let startedAt: Date
    }

    let clientID: String
    var state: AgentState = .idle
    var runID: String?
    var endedRunIDs: Set<String> = []
    var children: [String: Child] = [:]
    var pid: pid_t?
    var startedAt: String?
    var ending: Ending = .open
    var sessionID: String?
    var cwd: String?
    var projectDir: String?
    var currentToolName: String?
    var currentToolSummary: String?
    var lastEventAt: Date
    var lastEventID: String?
    var blockedSince: Date?
}

struct MomongaClientBook: Sendable, Equatable {
    typealias Liveness = (pid_t) -> Int64?

    private(set) var records: [String: MomongaClientRecord] = [:]

    private static let runFinalizingEventNames: Set<String> = ["StopFailure", "StopCancelled"]
    private static let childEndingEventNames: Set<String> = ["SubagentStop", "SessionEnd"]

    mutating func receive(_ event: AgentEvent, now: Date, liveness: Liveness) {
        guard let clientID = event.clientID, let eventID = event.eventID else { return }
        var record = records[clientID] ?? MomongaClientRecord(clientID: clientID, lastEventAt: now)

        if isIgnored(event, by: record, liveness: liveness) {
            if finalizesRun(event), let run = (event.runID ?? record.runID)?.lowercased() {
                record.endedRunIDs.insert(run)
            }
            records[clientID] = record
            endDeadClientsSoftly(liveness: liveness)
            return
        }

        if record.ending == .soft { record.ending = .open }
        record.lastEventID = Self.laterEventID(record.lastEventID, eventID)
        adoptPID(of: event, into: &record, liveness: liveness)

        if event.agentID == nil, event.hookEventName == "SessionStart" {
            if record.state == .done { record.state = .idle }
            touch(&record, with: event, now: now)
        } else if event.agentID == nil, event.hookEventName == "SessionEnd" {
            record.state = .done
            record.blockedSince = nil
            record.children = [:]
            record.ending = .final
            record.currentToolName = nil
            record.currentToolSummary = nil
            touch(&record, with: event, now: now)
        } else {
            applyRunEvent(event, to: &record, now: now)
        }

        records[clientID] = record
        endDeadClientsSoftly(liveness: liveness)
    }

    mutating func sweep(now: Date, liveness: Liveness) {
        for (clientID, record) in records where record.ending == .open && record.state == .working
            && now.timeIntervalSince(record.lastEventAt) > AgentStateResolver.staleWorkingThreshold {
            records[clientID]?.state = .idle
        }
        endDeadClientsSoftly(liveness: liveness)
    }

    mutating func paneExited(liveness: Liveness) {
        endDeadClients(where: { $0 != .final }, as: .final, liveness: liveness)
    }

    var shownClientID: String? {
        let open = records.values.filter { $0.ending == .open }
        if let newest = open.max(by: { Self.idOrder($0.clientID, $1.clientID) }) {
            return newest.clientID
        }
        return records.values.max(by: { lhs, rhs in
            let left = lhs.lastEventID?.lowercased()
            let right = rhs.lastEventID?.lowercased()
            guard left != right else { return Self.idOrder(lhs.clientID, rhs.clientID) }
            guard let left else { return true }
            guard let right else { return false }
            return left < right
        })?.clientID
    }

    private static func laterEventID(_ current: String?, _ candidate: String) -> String {
        guard let current, current.lowercased() >= candidate.lowercased() else { return candidate }
        return current
    }

    func row(surfaceID: UUID) -> AgentEntry? {
        guard let clientID = shownClientID, let record = records[clientID] else { return nil }
        return AgentEntry(
            surfaceID: surfaceID,
            sessionID: record.sessionID,
            source: .hooks,
            state: record.state,
            cwd: record.projectDir ?? record.cwd,
            kind: AgentEntry.momongaKind,
            lastEventAt: record.lastEventAt,
            currentToolName: record.currentToolName,
            currentToolSummary: record.currentToolSummary
        )
    }

    func children(parentSurfaceID: UUID) -> [SubagentEntry] {
        guard let clientID = shownClientID, let record = records[clientID] else { return [] }
        return record.children.values
            .sorted { $0.agentID < $1.agentID }
            .map { child in
                SubagentEntry(
                    parentSurfaceID: parentSurfaceID, agentID: child.agentID, agentType: child.agentType,
                    state: child.state, lastToolName: child.lastToolName, lastToolSummary: child.lastToolSummary,
                    startedAt: child.startedAt
                )
            }
    }

    private static func idOrder(_ lhs: String, _ rhs: String) -> Bool {
        let left = lhs.lowercased()
        let right = rhs.lowercased()
        return left == right ? lhs < rhs : left < right
    }

    private func finalizesRun(_ event: AgentEvent) -> Bool {
        event.agentID == nil && Self.runFinalizingEventNames.contains(event.hookEventName)
    }

    private func isIgnored(_ event: AgentEvent, by record: MomongaClientRecord, liveness: Liveness) -> Bool {
        switch record.ending {
        case .open:
            return false
        case .final:
            return true
        case .soft:
            let isOwnSessionEnd = event.agentID == nil && event.hookEventName == "SessionEnd"
            return !isOwnSessionEnd && !revives(record, with: event, liveness: liveness)
        }
    }

    private func revives(_ record: MomongaClientRecord, with event: AgentEvent, liveness: Liveness) -> Bool {
        guard let pid = event.clientPID, pid != record.pid else { return false }
        return Self.isSameProcessAlive(pid: pid, startedAt: event.clientStartedAt, liveness: liveness)
    }

    private func adoptPID(of event: AgentEvent, into record: inout MomongaClientRecord, liveness: Liveness) {
        guard let pid = event.clientPID else { return }
        guard record.pid == nil
            || Self.isSameProcessAlive(pid: pid, startedAt: event.clientStartedAt, liveness: liveness)
        else { return }
        record.pid = pid
        record.startedAt = event.clientStartedAt
    }

    private func applyRunEvent(_ event: AgentEvent, to record: inout MomongaClientRecord, now: Date) {
        let eventRun = event.runID?.lowercased()
        let currentRun = record.runID?.lowercased()
        let effectiveRun = eventRun ?? currentRun
        if finalizesRun(event), let eventRun, currentRun.map({ eventRun > $0 }) ?? true {
            record.endedRunIDs.insert(eventRun)
            return
        }
        let runIsEnded = effectiveRun.map { record.endedRunIDs.contains($0) } ?? false
        let runIsOlder: Bool
        if let eventRun, let currentRun {
            runIsOlder = eventRun < currentRun
        } else {
            runIsOlder = false
        }
        if finalizesRun(event), let effectiveRun {
            record.endedRunIDs.insert(effectiveRun)
        }
        guard !runIsEnded, !runIsOlder else { return }

        if let effectiveRun {
            record.children = record.children.filter { _, child in
                child.runID.map { $0 >= effectiveRun } ?? true
            }
        }

        let previousState = record.state
        let base: AgentState = record.state == .done ? .idle : record.state
        let resulting = AgentStateResolver.resultingState(for: event)
        let isHeldByRaceWindow = previousState == .blocked
            && event.hookEventName == "PreToolUse"
            && record.blockedSince.map { now.timeIntervalSince($0) < AgentStateResolver.preToolUseRaceWindow } == true

        if let agentID = event.agentID {
            applyChildEvent(event, agentID: agentID, run: effectiveRun, to: &record, now: now)
            if let resulting, resulting == .working || resulting == .blocked {
                record.state = resulting
            } else {
                record.state = base
            }
        } else {
            record.state = resulting ?? base
            if AgentStateResolver.turnEndEventNames.contains(event.hookEventName) {
                record.children = record.children.filter { _, child in child.runID?.lowercased() != effectiveRun }
            }
            if event.hookEventName == "PreToolUse", !isHeldByRaceWindow {
                record.currentToolName = event.toolName
                record.currentToolSummary = event.toolSummary
            } else if AgentStateResolver.turnEndEventNames.contains(event.hookEventName)
                        || event.hookEventName == "UserPromptSubmit" {
                record.currentToolName = nil
                record.currentToolSummary = nil
            }
        }

        if isHeldByRaceWindow {
            record.state = previousState
        }
        if record.state == .blocked {
            if previousState != .blocked { record.blockedSince = now }
        } else {
            record.blockedSince = nil
        }
        if let runID = event.runID { record.runID = runID }
        touch(&record, with: event, now: now)
    }

    private func applyChildEvent(
        _ event: AgentEvent, agentID: String, run: String?, to record: inout MomongaClientRecord, now: Date
    ) {
        if Self.childEndingEventNames.contains(event.hookEventName) {
            record.children.removeValue(forKey: agentID)
            return
        }
        var child = record.children[agentID] ?? MomongaClientRecord.Child(
            agentID: agentID, runID: run, agentType: nil, state: .working,
            lastToolName: nil, lastToolSummary: nil, startedAt: now
        )
        child.runID = run
        if let state = AgentStateResolver.resultingState(for: event) {
            child.state = state
        }
        if AgentStateResolver.toolProgressEventNames.contains(event.hookEventName), let toolName = event.toolName {
            child.lastToolName = toolName
            child.lastToolSummary = event.toolSummary
        }
        if let agentType = event.agentType {
            child.agentType = agentType
        }
        record.children[agentID] = child
    }

    private func touch(_ record: inout MomongaClientRecord, with event: AgentEvent, now: Date) {
        record.lastEventAt = now
        guard event.agentID == nil else { return }
        if record.sessionID == nil { record.sessionID = event.sessionID }
        if record.cwd == nil { record.cwd = event.cwd }
        if let projectDir = event.projectDir { record.projectDir = projectDir }
    }

    private mutating func endDeadClientsSoftly(liveness: Liveness) {
        endDeadClients(where: { $0 == .open }, as: .soft, liveness: liveness)
    }

    private mutating func endDeadClients(
        where isEndable: (MomongaClientRecord.Ending) -> Bool,
        as ending: MomongaClientRecord.Ending,
        liveness: Liveness
    ) {
        let dying = records.values
            .filter { isEndable($0.ending) && isDead($0, liveness: liveness) }
            .sorted { Self.idOrder($0.clientID, $1.clientID) }
        for record in dying {
            records[record.clientID] = ended(record, as: ending)
        }
    }

    private func isDead(_ record: MomongaClientRecord, liveness: Liveness) -> Bool {
        guard let pid = record.pid else { return false }
        return !Self.isSameProcessAlive(pid: pid, startedAt: record.startedAt, liveness: liveness)
    }

    private func ended(_ record: MomongaClientRecord, as ending: MomongaClientRecord.Ending) -> MomongaClientRecord {
        var copy = record
        copy.ending = ending
        copy.state = .done
        copy.blockedSince = nil
        copy.children = [:]
        return copy
    }

    static func isSameProcessAlive(pid: pid_t, startedAt: String?, liveness: Liveness) -> Bool {
        guard let osStart = liveness(pid) else { return false }
        guard let claimed = startedAt.flatMap(milliseconds(fromStartedAt:)) else { return true }
        return osStart <= claimed
    }

    static func milliseconds(fromStartedAt text: String) -> Int64? {
        let bytes = Array(text.utf8)
        guard bytes.count == 24 else { return nil }
        let separators: [Int: UInt8] = [
            4: UInt8(ascii: "-"), 7: UInt8(ascii: "-"), 10: UInt8(ascii: "T"), 13: UInt8(ascii: ":"),
            16: UInt8(ascii: ":"), 19: UInt8(ascii: "."), 23: UInt8(ascii: "Z"),
        ]
        for (index, byte) in bytes.enumerated() {
            if let separator = separators[index] {
                guard byte == separator else { return nil }
            } else {
                guard byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9") else { return nil }
            }
        }
        func number(_ range: Range<Int>) -> Int64 {
            bytes[range].reduce(Int64(0)) { $0 * 10 + Int64($1 - UInt8(ascii: "0")) }
        }
        let year = number(0..<4)
        let month = number(5..<7)
        let day = number(8..<10)
        let hour = number(11..<13)
        let minute = number(14..<16)
        let second = number(17..<19)
        let millisecond = number(20..<23)
        guard (1...12).contains(month), day >= 1, day <= daysInMonth(year: year, month: month),
              hour < 24, minute < 60, second < 60 else { return nil }
        let days = daysSinceEpoch(year: year, month: month, day: day)
        return (((days * 24 + hour) * 60 + minute) * 60 + second) * 1000 + millisecond
    }

    private static func daysInMonth(year: Int64, month: Int64) -> Int64 {
        switch month {
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
            return isLeap ? 29 : 28
        case 4, 6, 9, 11:
            return 30
        default:
            return 31
        }
    }

    private static func daysSinceEpoch(year: Int64, month: Int64, day: Int64) -> Int64 {
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = floorDivide(shiftedYear, 400)
        let yearOfEra = shiftedYear - era * 400
        let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    private static func floorDivide(_ dividend: Int64, _ divisor: Int64) -> Int64 {
        let quotient = dividend / divisor
        return (dividend % divisor != 0 && (dividend < 0) != (divisor < 0)) ? quotient - 1 : quotient
    }
}
