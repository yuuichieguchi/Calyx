import Darwin
import XCTest
@testable import Calyx

final class FakeMomongaProcesses {
    var starts: [pid_t: Int64] = [:]

    var liveness: (pid_t) -> Int64? {
        { [unowned self] pid in self.starts[pid] }
    }

    func spawn(_ pid: pid_t, at start: Date) {
        starts[pid] = Int64((start.timeIntervalSince1970 * 1000).rounded())
    }

    func spawn(_ pid: pid_t, atMilliseconds start: Int64) {
        starts[pid] = start
    }

    func kill(_ pid: pid_t) {
        starts.removeValue(forKey: pid)
    }
}

enum MomongaTestTime {
    static let base: Date = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let components = DateComponents(year: 2026, month: 11, day: 28, hour: 10, minute: 0, second: 0)
        return calendar.date(from: components)!
    }()

    static let startedAtText = "2026-11-28T10:00:00.500Z"
    static let baseMilliseconds: Int64 = 1_795_860_000_000

    static func milliseconds(_ offset: Int64) -> Int64 {
        baseMilliseconds + offset
    }

    static func at(_ offset: TimeInterval) -> Date {
        base.addingTimeInterval(offset)
    }
}

final class MomongaEventIDs: @unchecked Sendable {
    private static let shared = MomongaEventIDs()
    private let lock = NSLock()
    private var counter: UInt64 = 0

    static func next() -> String {
        shared.lock.lock()
        defer { shared.lock.unlock() }
        shared.counter += 1
        return String(format: "019ac3f0-0000-7000-8000-%012llx", shared.counter)
    }
}

func momongaEvent(
    _ name: String,
    client: String?,
    eventID: String? = MomongaEventIDs.next(),
    run: String? = nil,
    pid: pid_t? = nil,
    startedAt: String? = nil,
    agent: String? = nil,
    session: String? = "session",
    cwd: String? = nil,
    projectDir: String? = nil,
    tool: String? = nil,
    toolSummary: String? = nil,
    editedFilePaths: [String] = []
) -> AgentEvent {
    AgentEvent(
        hookEventName: name, sessionID: session, cwd: cwd, message: nil,
        agentID: agent, toolName: tool, toolSummary: toolSummary, editedFilePaths: editedFilePaths,
        clientID: client, runID: run, clientPID: pid, clientStartedAt: startedAt, projectDir: projectDir,
        eventID: eventID
    )
}

final class MomongaClientBookTests: XCTestCase {

    private var procs: FakeMomongaProcesses!
    private var book: MomongaClientBook!
    private let surface = UUID()
    private var clock = MomongaTestTime.at(1000)

    override func setUp() {
        super.setUp()
        procs = FakeMomongaProcesses()
        book = MomongaClientBook()
        clock = MomongaTestTime.at(1000)
    }

    private func receive(_ event: AgentEvent) {
        clock = clock.addingTimeInterval(1)
        book.receive(event, now: clock, liveness: procs.liveness)
    }

    private func sweep() {
        book.sweep(now: clock, liveness: procs.liveness)
    }

    private func paneExit() {
        book.paneExited(liveness: procs.liveness)
    }

    private var row: AgentEntry? { book.row(surfaceID: surface) }

    private var childIDs: [String] { book.children(parentSurfaceID: surface).map(\.agentID) }

    private func startClient(_ id: String, pid: pid_t, session: String) {
        procs.spawn(pid, at: MomongaTestTime.at(0))
        receive(momongaEvent("SessionStart", client: id, pid: pid, session: session))
    }

    func test_clear_oldClientsLateEventAfterItsSessionEnd_isIgnored_andTheNewClientIsShown() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100, session: "s1"))
        receive(momongaEvent("SessionEnd", client: "c-a", pid: 100, session: "s1"))
        receive(momongaEvent("SessionStart", client: "c-b", pid: 100, session: "s2"))

        receive(momongaEvent("PreToolUse", client: "c-a", run: "r2", pid: 100, session: "s1", tool: "Bash"))

        XCTAssertEqual(book.shownClientID, "c-b")
        XCTAssertEqual(row?.sessionID, "s2")
        XCTAssertEqual(row?.state, .idle)
        XCTAssertNil(row?.currentToolName)
        XCTAssertEqual(book.records["c-a"]?.ending, .final)
        XCTAssertEqual(book.records["c-a"]?.state, .done)
    }

    func test_resume_newClientWithTheSameSessionID_isShown() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("SessionEnd", client: "c-a", pid: 100, session: "s1"))
        receive(momongaEvent("SessionStart", client: "c-b", pid: 100, session: "s1"))
        receive(momongaEvent("UserPromptSubmit", client: "c-b", run: "r1", pid: 100, session: "s1"))

        XCTAssertEqual(book.shownClientID, "c-b")
        XCTAssertEqual(row?.sessionID, "s1")
        XCTAssertEqual(row?.state, .working)
    }

    func test_clear_newClientsStartArrivingBeforeTheOldSessionEnd_stillShowsTheNewClient() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("SessionStart", client: "c-b", pid: 100, session: "s2"))
        receive(momongaEvent("SessionEnd", client: "c-a", pid: 100, session: "s1"))

        XCTAssertEqual(book.shownClientID, "c-b")
        XCTAssertEqual(row?.state, .idle)
        XCTAssertEqual(row?.sessionID, "s2")
    }

    func test_staleSessionStart_arrivingAfterItsSessionEnd_isIgnored() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("SessionEnd", client: "c-a", pid: 100, session: "s1"))
        receive(momongaEvent("SessionStart", client: "c-b", pid: 100, session: "s2"))

        receive(momongaEvent("SessionStart", client: "c-a", pid: 100, session: "s1"))

        XCTAssertEqual(book.records["c-a"]?.ending, .final)
        XCTAssertEqual(book.records["c-a"]?.state, .done)
        XCTAssertEqual(book.shownClientID, "c-b")
    }

    func test_staleSessionStartOfAnOlderClient_arrivingLate_doesNotTakeTheRowOver() {
        procs.spawn(100, at: MomongaTestTime.at(0))
        receive(momongaEvent("SessionStart", client: "c-b", pid: 100, session: "s2"))
        receive(momongaEvent("UserPromptSubmit", client: "c-b", run: "r1", pid: 100, session: "s2"))

        receive(momongaEvent("SessionStart", client: "c-a", pid: 100, session: "s1"))

        XCTAssertEqual(book.shownClientID, "c-b")
        XCTAssertEqual(row?.sessionID, "s2")
        XCTAssertEqual(row?.state, .working)
    }

    func test_stop_thenALaterEventOfTheSameRun_isAccepted() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100))
        receive(momongaEvent("Stop", client: "c-a", run: "r1", pid: 100))
        XCTAssertEqual(row?.state, .idle)

        receive(momongaEvent("PreToolUse", client: "c-a", run: "r1", pid: 100, tool: "Bash"))

        XCTAssertEqual(row?.state, .working)
        XCTAssertEqual(row?.currentToolName, "Bash")
    }

    func test_stopFailureAndStopCancelled_endTheRunFinally_andLaterEventsOfThatRunAreIgnored() {
        for name in ["StopFailure", "StopCancelled"] {
            setUp()
            startClient("c-a", pid: 100, session: "s1")
            receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100))
            receive(momongaEvent(name, client: "c-a", run: "r1", pid: 100))
            XCTAssertEqual(row?.state, .idle, name)

            receive(momongaEvent("PreToolUse", client: "c-a", run: "r1", pid: 100, tool: "Bash"))

            XCTAssertEqual(row?.state, .idle, name)
            XCTAssertNil(row?.currentToolName, name)
            XCTAssertEqual(book.records["c-a"]?.endedRunIDs, ["r1"], name)
            XCTAssertEqual(book.records["c-a"]?.ending, .open, name)

            receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r2", pid: 100))
            XCTAssertEqual(row?.state, .working, "\(name): a new run is accepted")
            XCTAssertEqual(book.records["c-a"]?.runID, "r2", name)
        }
    }

    func test_eventOfAnOlderRun_isIgnored() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100))
        receive(momongaEvent("Stop", client: "c-a", run: "r1", pid: 100))
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r2", pid: 100))
        receive(momongaEvent("Stop", client: "c-a", run: "r2", pid: 100))

        receive(momongaEvent("PreToolUse", client: "c-a", run: "r1", pid: 100, tool: "Bash"))

        XCTAssertEqual(row?.state, .idle)
        XCTAssertNil(row?.currentToolName)
        XCTAssertEqual(book.records["c-a"]?.runID, "r2")
    }

    private func workingOnRun1() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100))
        receive(momongaEvent("PreToolUse", client: "c-a", run: "r1", pid: 100, tool: "Bash", toolSummary: "ls"))
    }

    func test_unseenLargerRunsStopEnding_onlyMarksThatRunEnded_andTheActiveRunContinues() {
        for name in ["StopCancelled", "StopFailure"] {
            setUp()
            workingOnRun1()
            let before = book.records["c-a"]

            receive(momongaEvent(name, client: "c-a", run: "r2", pid: 100))

            let after = book.records["c-a"]
            XCTAssertEqual(after?.state, .working, name)
            XCTAssertEqual(after?.runID, "r1", name)
            XCTAssertEqual(after?.currentToolName, "Bash", name)
            XCTAssertEqual(after?.currentToolSummary, "ls", name)
            XCTAssertEqual(after?.endedRunIDs, ["r2"], name)
            XCTAssertEqual(after?.lastEventAt, before?.lastEventAt, name)
            XCTAssertEqual(after?.blockedSince, before?.blockedSince, name)

            receive(momongaEvent("PreToolUse", client: "c-a", run: "r1", pid: 100, tool: "Read"))
            XCTAssertEqual(row?.state, .working, name)
            XCTAssertEqual(row?.currentToolName, "Read", name)
            XCTAssertEqual(book.records["c-a"]?.runID, "r1", name)

            receive(momongaEvent("Stop", client: "c-a", run: "r1", pid: 100))
            XCTAssertEqual(row?.state, .idle, name)
            XCTAssertNil(row?.currentToolName, name)
        }
    }

    func test_unseenLargerRunsStopCancelled_keepsTheActiveRunsChildren() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100))
        receive(momongaEvent("SubagentStart", client: "c-a", run: "r1", pid: 100, agent: "k1"))

        receive(momongaEvent("StopCancelled", client: "c-a", run: "r2", pid: 100))

        XCTAssertEqual(childIDs, ["k1"])
        XCTAssertEqual(row?.state, .working)
    }

    func test_eventOfACancelledQueuedRun_arrivingLater_isIgnored() {
        workingOnRun1()
        receive(momongaEvent("StopCancelled", client: "c-a", run: "r2", pid: 100))
        receive(momongaEvent("Stop", client: "c-a", run: "r1", pid: 100))

        receive(momongaEvent("PreToolUse", client: "c-a", run: "r2", pid: 100, tool: "Grep"))

        XCTAssertEqual(row?.state, .idle)
        XCTAssertNil(row?.currentToolName)
        XCTAssertEqual(book.records["c-a"]?.runID, "r1")
    }

    func test_stopFailureWithoutACurrentRun_marksTheRunEnded_andStaysIdle() {
        startClient("c-a", pid: 100, session: "s1")
        let before = book.records["c-a"]

        receive(momongaEvent("StopFailure", client: "c-a", run: "r1", pid: 100))

        XCTAssertEqual(book.records["c-a"]?.state, .idle)
        XCTAssertNil(book.records["c-a"]?.runID)
        XCTAssertEqual(book.records["c-a"]?.endedRunIDs, ["r1"])
        XCTAssertEqual(book.records["c-a"]?.lastEventAt, before?.lastEventAt)

        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r2", pid: 100))
        XCTAssertEqual(row?.state, .working)
        XCTAssertEqual(book.records["c-a"]?.runID, "r2")
    }

    func test_currentRunsStopCancelled_endsTheRun_andRetiresItsChildren() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100))
        receive(momongaEvent("SubagentStart", client: "c-a", run: "r1", pid: 100, agent: "k1"))

        receive(momongaEvent("StopCancelled", client: "c-a", run: "r1", pid: 100))

        XCTAssertEqual(row?.state, .idle)
        XCTAssertEqual(book.records["c-a"]?.endedRunIDs, ["r1"])
        XCTAssertEqual(childIDs, [])
    }

    func test_childEventOfANewerRun_advancesTheCurrentRun() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100))
        receive(momongaEvent("Stop", client: "c-a", run: "r1", pid: 100))

        receive(momongaEvent("SubagentStart", client: "c-a", run: "r2", pid: 100, agent: "k1"))

        XCTAssertEqual(book.records["c-a"]?.runID, "r2")
        XCTAssertEqual(childIDs, ["k1"])
    }

    func test_softEndedClient_unseenStopCancelled_marksTheRunEnded_andMovesOnlyLastEventID() {
        relayedClient()
        let before = book.records["c-a"]
        let cancelID = MomongaEventIDs.next()

        receive(momongaEvent("StopCancelled", client: "c-a", eventID: cancelID, run: "r2", pid: 100))

        var expected = before
        expected?.endedRunIDs.insert("r2")
        expected?.lastEventID = cancelID
        XCTAssertEqual(book.records["c-a"], expected)
    }

    func test_childStartToolAndStop_onTheShownRecord() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("SubagentStart", client: "c-a", run: "r1", pid: 100, agent: "k1"))
        XCTAssertEqual(childIDs, ["k1"])

        receive(momongaEvent("PreToolUse", client: "c-a", run: "r1", pid: 100, agent: "k1", tool: "Grep"))
        let child = book.children(parentSurfaceID: surface).first
        XCTAssertEqual(child?.lastToolName, "Grep")
        XCTAssertEqual(child?.state, .working)
        XCTAssertEqual(child?.parentSurfaceID, surface)
        XCTAssertEqual(row?.state, .working, "a child tool makes the idle row working")
        XCTAssertNil(row?.currentToolName, "a child's tool is not the parent's current tool")

        receive(momongaEvent("SubagentStop", client: "c-a", run: "r1", pid: 100, agent: "k1"))
        XCTAssertEqual(childIDs, [])
    }

    func test_childOfOneClient_doesNotAppearUnderAnother() {
        startClient("c-a", pid: 100, session: "s-a")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100))
        receive(momongaEvent("SubagentStart", client: "c-a", run: "r1", pid: 100, agent: "k1"))
        startClient("c-b", pid: 200, session: "s-b")

        XCTAssertEqual(book.shownClientID, "c-b")
        XCTAssertEqual(childIDs, [])

        receive(momongaEvent("SessionEnd", client: "c-b", pid: 200, session: "s-b"))

        XCTAssertEqual(book.shownClientID, "c-a")
        XCTAssertEqual(childIDs, ["k1"])
    }

    func test_children_retireOnStopOfTheirRun() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100))
        receive(momongaEvent("SubagentStart", client: "c-a", run: "r1", pid: 100, agent: "k1"))

        receive(momongaEvent("Stop", client: "c-a", run: "r1", pid: 100))

        XCTAssertEqual(childIDs, [])
        XCTAssertEqual(row?.state, .idle)
    }

    func test_children_retireOnSessionEnd_andALateChildEventDoesNotBringThemBack() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100))
        receive(momongaEvent("SubagentStart", client: "c-a", run: "r1", pid: 100, agent: "k1"))

        receive(momongaEvent("SessionEnd", client: "c-a", pid: 100))
        XCTAssertEqual(childIDs, [])
        XCTAssertEqual(row?.state, .done)

        receive(momongaEvent("PreToolUse", client: "c-a", run: "r1", pid: 100, agent: "k1", tool: "Bash"))
        XCTAssertEqual(childIDs, [])
        XCTAssertEqual(row?.state, .done)
    }

    func test_awaiting_processAlive_recordStaysOpenAndShown() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100))
        receive(momongaEvent("Stop", client: "c-a", run: "r1", pid: 100))

        sweep()
        sweep()

        XCTAssertEqual(book.records["c-a"]?.ending, .open)
        XCTAssertEqual(book.shownClientID, "c-a")
        XCTAssertEqual(row?.state, .idle)
    }

    func test_awaiting_processDead_isEndedSoftlyByTheSweep_withoutWaitingForSessionEnd() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100))
        receive(momongaEvent("SubagentStart", client: "c-a", run: "r1", pid: 100, agent: "k1"))
        procs.kill(100)

        sweep()

        XCTAssertEqual(book.records["c-a"]?.ending, .soft)
        XCTAssertEqual(row?.state, .done)
        XCTAssertEqual(childIDs, [])
    }

    func test_awaiting_laterSessionEnd_returnsTheRowToTheStillOpenSuspendedTUI() {
        startClient("c-a", pid: 100, session: "s-a")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100))
        receive(momongaEvent("Stop", client: "c-a", run: "r1", pid: 100))
        startClient("c-b", pid: 200, session: "s-b")
        receive(momongaEvent("UserPromptSubmit", client: "c-b", run: "r2", pid: 200, session: "s-b"))
        sweep()
        XCTAssertEqual(book.shownClientID, "c-b", "precondition: the awaiting client is shown while open")

        receive(momongaEvent("SessionEnd", client: "c-b", pid: 200, session: "s-b"))

        XCTAssertEqual(book.shownClientID, "c-a")
        XCTAssertEqual(row?.sessionID, "s-a")
        XCTAssertEqual(row?.state, .idle)
    }

    func test_suspendedTUIPlusNewerForegroundTUI_showsTheForegroundOne() {
        startClient("c-a", pid: 100, session: "s-a")
        startClient("c-b", pid: 200, session: "s-b")
        receive(momongaEvent("UserPromptSubmit", client: "c-b", run: "r1", pid: 200, session: "s-b"))

        XCTAssertEqual(book.shownClientID, "c-b")
        XCTAssertEqual(row?.state, .working)
        XCTAssertEqual(row?.sessionID, "s-b")
    }

    func test_paneExit_endsOnlyTheDeadPidClient() {
        startClient("c-a", pid: 100, session: "s-a")
        startClient("c-b", pid: 200, session: "s-b")
        receive(momongaEvent("UserPromptSubmit", client: "c-b", run: "r1", pid: 200, session: "s-b"))
        procs.kill(200)

        paneExit()

        XCTAssertEqual(book.records["c-b"]?.ending, .final)
        XCTAssertEqual(book.records["c-a"]?.ending, .open)
        XCTAssertEqual(book.shownClientID, "c-a")
        XCTAssertEqual(row?.state, .idle)
    }

    func test_paneExit_makesASoftEndedClientFinal_soANewLivePidNoLongerRevivesIt() {
        startClient("c-a", pid: 100, session: "s1")
        procs.kill(100)
        sweep()
        XCTAssertEqual(book.records["c-a"]?.ending, .soft, "precondition")

        paneExit()
        procs.spawn(300, at: MomongaTestTime.at(0))
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 300))

        XCTAssertEqual(book.records["c-a"]?.ending, .final)
        XCTAssertEqual(row?.state, .done)
    }

    func test_backgroundKillWithoutPaneExit_isCaughtByTheSweep() {
        startClient("c-a", pid: 100, session: "s-a")
        startClient("c-b", pid: 200, session: "s-b")
        receive(momongaEvent("UserPromptSubmit", client: "c-b", run: "r1", pid: 200, session: "s-b"))
        procs.kill(100)

        sweep()

        XCTAssertEqual(book.records["c-a"]?.ending, .soft)
        XCTAssertEqual(book.records["c-b"]?.ending, .open)
        XCTAssertEqual(book.shownClientID, "c-b")
        XCTAssertEqual(row?.state, .working)
    }

    func test_eventOfOneClient_softEndsAnotherClientWhosePidIsDead() {
        startClient("c-a", pid: 100, session: "s-a")
        startClient("c-b", pid: 200, session: "s-b")
        procs.kill(100)

        receive(momongaEvent("UserPromptSubmit", client: "c-b", run: "r1", pid: 200, session: "s-b"))

        XCTAssertEqual(book.records["c-a"]?.ending, .soft)
        XCTAssertEqual(book.records["c-a"]?.state, .done)
    }

    func test_nestedClient_isShownWhileOpen_andTheOuterClientAfterItsSessionEnd() {
        startClient("c-a", pid: 100, session: "s-a")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100, session: "s-a"))
        receive(momongaEvent("PreToolUse", client: "c-a", run: "r1", pid: 100, session: "s-a", tool: "Bash", toolSummary: "momonga -p hi"))
        startClient("c-b", pid: 200, session: "s-b")
        receive(momongaEvent("UserPromptSubmit", client: "c-b", run: "r9", pid: 200, session: "s-b"))
        XCTAssertEqual(book.shownClientID, "c-b")

        receive(momongaEvent("SessionEnd", client: "c-b", pid: 200, session: "s-b"))

        XCTAssertEqual(book.shownClientID, "c-a")
        XCTAssertEqual(row?.state, .working)
        XCTAssertEqual(row?.currentToolName, "Bash")
        XCTAssertEqual(row?.currentToolSummary, "momonga -p hi")
    }

    private func relayedClient() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100))
        procs.kill(100)
        procs.spawn(101, at: MomongaTestTime.at(5))
        sweep()
    }

    func test_relay_oldPidDies_softEnd_thenAnEventWithTheNewLivePidRevivesTheClient() {
        relayedClient()
        XCTAssertEqual(book.records["c-a"]?.ending, .soft)
        XCTAssertEqual(row?.state, .done)

        receive(momongaEvent("PreToolUse", client: "c-a", run: "r1", pid: 101, tool: "Read"))

        XCTAssertEqual(book.records["c-a"]?.ending, .open)
        XCTAssertEqual(book.records["c-a"]?.pid, 101)
        XCTAssertEqual(book.shownClientID, "c-a")
        XCTAssertEqual(row?.state, .working)
    }

    func test_softEndedClient_eventCarryingTheOldDeadPid_staysIgnored() {
        relayedClient()

        receive(momongaEvent("PreToolUse", client: "c-a", run: "r1", pid: 100, tool: "Read"))

        XCTAssertEqual(book.records["c-a"]?.ending, .soft)
        XCTAssertEqual(book.records["c-a"]?.pid, 100)
        XCTAssertEqual(row?.state, .done)
        XCTAssertNil(row?.currentToolName)
    }

    func test_revivedClient_lateEventCarryingTheOldDeadPid_doesNotMoveTheLastKnownPidBack() {
        relayedClient()
        receive(momongaEvent("PreToolUse", client: "c-a", run: "r1", pid: 101, tool: "Read"))

        receive(momongaEvent("PostToolUse", client: "c-a", run: "r1", pid: 100, tool: "Read"))
        sweep()

        XCTAssertEqual(book.records["c-a"]?.pid, 101)
        XCTAssertEqual(book.records["c-a"]?.ending, .open)
        XCTAssertEqual(row?.state, .working)
    }

    func test_softEndedClient_sessionEndIsAccepted_andMakesItFinal() {
        relayedClient()

        receive(momongaEvent("SessionEnd", client: "c-a", pid: 100))
        procs.spawn(102, at: MomongaTestTime.at(9))
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r2", pid: 102))

        XCTAssertEqual(book.records["c-a"]?.ending, .final)
        XCTAssertEqual(row?.state, .done)
    }

    private func startTimedClient(osStartMilliseconds: Int64, startedAt: String?) {
        procs.spawn(100, atMilliseconds: osStartMilliseconds)
        receive(momongaEvent("SessionStart", client: "c-a", pid: 100, startedAt: startedAt, session: "s1"))
    }

    func test_testBase_isTheEpochMillisecondsOfItsDate() {
        XCTAssertEqual(Int64((MomongaTestTime.base.timeIntervalSince1970 * 1000).rounded()),
                       MomongaTestTime.baseMilliseconds)
    }

    func test_pidReuse_osStartLaterThanStartedAt_isTreatedAsDead() {
        startTimedClient(osStartMilliseconds: MomongaTestTime.milliseconds(500), startedAt: MomongaTestTime.startedAtText)
        XCTAssertEqual(book.records["c-a"]?.ending, .open, "precondition")

        procs.spawn(100, atMilliseconds: MomongaTestTime.milliseconds(60_000))
        sweep()

        XCTAssertEqual(book.records["c-a"]?.ending, .soft)
        XCTAssertEqual(row?.state, .done)
    }

    func test_osStartEqualToOrEarlierThanStartedAt_isTheSameProcess() {
        for offset: Int64 in [500, 200, -30_000] {
            setUp()
            startTimedClient(osStartMilliseconds: MomongaTestTime.milliseconds(offset), startedAt: MomongaTestTime.startedAtText)
            sweep()
            XCTAssertEqual(book.records["c-a"]?.ending, .open, "\(offset)")
            XCTAssertEqual(row?.state, .idle)
        }
    }

    func test_osStartOneMillisecondAfterStartedAt_isAnotherProcess() {
        startTimedClient(osStartMilliseconds: MomongaTestTime.milliseconds(501), startedAt: MomongaTestTime.startedAtText)
        sweep()
        XCTAssertEqual(book.records["c-a"]?.ending, .soft)
    }

    func test_isSameProcessAlive_osStartOneMillisecondAfterTheClaim_isFalse() {
        let claim = "2038-02-26T08:08:12.001Z"
        XCTAssertEqual(referenceMilliseconds(2038, 2, 26, 8, 8, 12, 1), 2_150_784_492_001, "precondition")
        XCTAssertFalse(MomongaClientBook.isSameProcessAlive(
            pid: 7, startedAt: claim, liveness: { _ in 2_150_784_492_002 }))
    }

    func test_isSameProcessAlive_osStartEqualToTheClaim_isTrue() {
        let claim = "2248-05-05T03:04:13.003Z"
        XCTAssertEqual(referenceMilliseconds(2248, 5, 5, 3, 4, 13, 3), 8_783_607_853_003, "precondition")
        XCTAssertTrue(MomongaClientBook.isSameProcessAlive(
            pid: 7, startedAt: claim, liveness: { _ in 8_783_607_853_003 }))
    }

    func test_isSameProcessAlive_deadPid_isFalse() {
        XCTAssertFalse(MomongaClientBook.isSameProcessAlive(
            pid: 7, startedAt: "2248-05-05T03:04:13.003Z", liveness: { _ in nil }))
    }

    private func isLeap(_ year: Int64) -> Bool {
        (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
    }

    private func referenceMilliseconds(
        _ year: Int64, _ month: Int64, _ day: Int64, _ hour: Int64, _ minute: Int64, _ second: Int64, _ ms: Int64
    ) -> Int64 {
        var daysFromYearZero: Int64 = 0
        for y in Int64(0)..<year { daysFromYearZero += isLeap(y) ? 366 : 365 }
        let monthLengths: [Int64] = [31, isLeap(year) ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        for m in 0..<Int(month - 1) { daysFromYearZero += monthLengths[m] }
        daysFromYearZero += day - 1
        var epochFromYearZero: Int64 = 0
        for y in Int64(0)..<1970 { epochFromYearZero += isLeap(y) ? 366 : 365 }
        let days = daysFromYearZero - epochFromYearZero
        return (((days * 24 + hour) * 60 + minute) * 60 + second) * 1000 + ms
    }

    func test_milliseconds_fromStartedAt_isExactAcrossYearsZeroToNineThousandNineHundredNinetyNine() {
        let cases: [(String, Int64)] = [
            ("0000-01-01T00:00:00.000Z", -62_167_219_200_000),
            ("0000-02-29T00:00:00.000Z", -62_162_121_600_000),
            ("0000-03-01T00:00:00.000Z", -62_162_035_200_000),
            ("1969-12-31T23:59:59.999Z", -1),
            ("1970-01-01T00:00:00.000Z", 0),
            ("2000-02-29T12:34:56.789Z", 951_827_696_789),
            ("2100-03-01T00:00:00.000Z", 4_107_542_400_000),
            ("9999-12-31T23:59:59.999Z", 253_402_300_799_999),
        ]
        for (text, expected) in cases {
            XCTAssertEqual(MomongaClientBook.milliseconds(fromStartedAt: text), expected, text)
        }
    }

    func test_milliseconds_fromStartedAt_literalExpectationsMatchAnIndependentDayCount() {
        XCTAssertEqual(referenceMilliseconds(0, 1, 1, 0, 0, 0, 0), -62_167_219_200_000)
        XCTAssertEqual(referenceMilliseconds(0, 2, 29, 0, 0, 0, 0), -62_162_121_600_000)
        XCTAssertEqual(referenceMilliseconds(0, 3, 1, 0, 0, 0, 0), -62_162_035_200_000)
        XCTAssertEqual(referenceMilliseconds(1969, 12, 31, 23, 59, 59, 999), -1)
        XCTAssertEqual(referenceMilliseconds(1970, 1, 1, 0, 0, 0, 0), 0)
        XCTAssertEqual(referenceMilliseconds(2000, 2, 29, 12, 34, 56, 789), 951_827_696_789)
        XCTAssertEqual(referenceMilliseconds(2100, 3, 1, 0, 0, 0, 0), 4_107_542_400_000)
        XCTAssertEqual(referenceMilliseconds(9999, 12, 31, 23, 59, 59, 999), 253_402_300_799_999)
    }

    func test_milliseconds_fromStartedAt_firstOfEveryMonthOfYearsZeroToFive_matchesTheDayCount() {
        for year: Int64 in 0...5 {
            for month: Int64 in 1...12 {
                let text = String(format: "%04lld-%02lld-01T00:00:00.000Z", year, month)
                XCTAssertEqual(MomongaClientBook.milliseconds(fromStartedAt: text),
                               referenceMilliseconds(year, month, 1, 0, 0, 0, 0), text)
            }
        }
    }

    func test_malformedOrMissingStartedAt_fallsBackToPidLiveness() {
        let malformed: [String?] = [
            nil,
            "",
            "2026-11-28T10:00:00Z",
            "2026-11-28T10:00:00.5Z",
            "2026-11-28T10:00:00.5000Z",
            "2026-11-28T10:00:00.500+00:00",
            "2026-11-28 10:00:00.500Z",
            "2026-11-28T10:00:00.500z",
            "not a time",
        ]
        for startedAt in malformed {
            setUp()
            startTimedClient(osStartMilliseconds: MomongaTestTime.milliseconds(60_000), startedAt: startedAt)
            sweep()
            XCTAssertEqual(book.records["c-a"]?.ending, .open, "alive pid, started_at \(String(describing: startedAt))")

            procs.kill(100)
            sweep()
            XCTAssertEqual(book.records["c-a"]?.ending, .soft, "dead pid, started_at \(String(describing: startedAt))")
        }
    }

    func test_revival_requiresTheNewPidToPassTheStartedAtRule() {
        startTimedClient(osStartMilliseconds: MomongaTestTime.milliseconds(500), startedAt: MomongaTestTime.startedAtText)
        procs.kill(100)
        sweep()
        procs.spawn(101, at: MomongaTestTime.at(60))

        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 101,
                             startedAt: "2026-11-28T10:00:30.000Z"))

        XCTAssertEqual(book.records["c-a"]?.ending, .soft)
        XCTAssertEqual(book.records["c-a"]?.pid, 100)

        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 101,
                             startedAt: "2026-11-28T10:01:00.000Z"))

        XCTAssertEqual(book.records["c-a"]?.ending, .open)
        XCTAssertEqual(book.records["c-a"]?.pid, 101)
        XCTAssertEqual(row?.state, .working)
    }

    func test_updateRestart_sameClientAndPidWithALaterStartedAt_staysTheSameProcess() {
        startTimedClient(osStartMilliseconds: MomongaTestTime.milliseconds(500), startedAt: MomongaTestTime.startedAtText)

        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100,
                             startedAt: "2026-11-28T10:05:00.000Z"))
        sweep()

        XCTAssertEqual(book.records["c-a"]?.ending, .open)
        XCTAssertEqual(book.records["c-a"]?.pid, 100)
        XCTAssertEqual(row?.state, .working)
    }

    func test_droppedSessionEnd_isSettledByPaneExit() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100))
        procs.kill(100)

        paneExit()

        XCTAssertEqual(book.records["c-a"]?.ending, .final)
        XCTAssertEqual(row?.state, .done)
    }

    func test_droppedSessionEnd_isSettledByTheSweep() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100))
        procs.kill(100)

        sweep()

        XCTAssertEqual(book.records["c-a"]?.ending, .soft)
        XCTAssertEqual(row?.state, .done)
    }

    func test_paneExit_leavesALiveClientOpen() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100))

        paneExit()

        XCTAssertEqual(book.records["c-a"]?.ending, .open)
        XCTAssertEqual(row?.state, .working)
    }

    func test_afterACalyxRestart_aMidRunEventOfALiveClientCreatesItsRecord() {
        procs.spawn(100, at: MomongaTestTime.at(0))

        receive(momongaEvent("PreToolUse", client: "c-a", run: "r3", pid: 100, session: "s1", tool: "Edit"))

        XCTAssertEqual(book.shownClientID, "c-a")
        XCTAssertEqual(row?.state, .working)
        XCTAssertEqual(row?.currentToolName, "Edit")
    }


    func test_display_showsTheLargestOpenClientID_comparedAsALowercaseString() {
        procs.spawn(100, at: MomongaTestTime.at(0))
        receive(momongaEvent("SessionStart", client: "B-client", pid: 100, session: "s-upper"))
        receive(momongaEvent("SessionStart", client: "a-client", pid: 100, session: "s-lower"))

        XCTAssertEqual(book.shownClientID, "B-client")
        XCTAssertEqual(row?.sessionID, "s-upper")
    }

    func test_display_whenNothingIsOpen_showsTheRecordWithTheLargestLastEventID() {
        startClient("c-b", pid: 200, session: "s-b")
        startClient("c-a", pid: 100, session: "s-a")
        receive(momongaEvent("SessionEnd", client: "c-b", pid: 200, session: "s-b"))
        receive(momongaEvent("SessionEnd", client: "c-a", pid: 100, session: "s-a"))

        XCTAssertEqual(book.shownClientID, "c-a")
        XCTAssertEqual(row?.sessionID, "s-a")
        XCTAssertEqual(row?.state, .done)
    }

    func test_display_softEndingBySweep_keepsLastEventID_andDoesNotTakeTheRowOver() {
        startClient("c-b", pid: 200, session: "s-b")
        startClient("c-a", pid: 100, session: "s-a")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100, session: "s-a"))
        let lastOfA = book.records["c-a"]?.lastEventID
        receive(momongaEvent("SessionEnd", client: "c-b", pid: 200, session: "s-b"))
        procs.kill(100)

        sweep()

        XCTAssertEqual(book.records["c-a"]?.ending, .soft)
        XCTAssertEqual(book.records["c-a"]?.lastEventID, lastOfA)
        XCTAssertEqual(book.shownClientID, "c-b")
        XCTAssertEqual(row?.sessionID, "s-b")
    }

    func test_display_suspendedClientResumedAndKilledAfterANestedClientsExit_showsTheKilledClientsSession() {
        startClient("c-a", pid: 100, session: "502d32")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100, session: "502d32"))
        receive(momongaEvent("Stop", client: "c-a", run: "r1", pid: 100, session: "502d32"))
        startClient("c-b", pid: 200, session: "003667")
        receive(momongaEvent("SessionEnd", client: "c-b", pid: 200, session: "003667"))
        procs.kill(200)
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r2", pid: 100, session: "502d32"))
        XCTAssertEqual(book.shownClientID, "c-a", "precondition: the resumed client is open and shown")

        procs.kill(100)
        sweep()

        XCTAssertEqual(book.records["c-a"]?.ending, .soft)
        XCTAssertEqual(book.records["c-b"]?.ending, .final)
        XCTAssertEqual(book.shownClientID, "c-a")
        XCTAssertEqual(row?.sessionID, "502d32")
    }

    func test_display_finalEndByPaneExit_keepsLastEventID_andTheLaterSessionEndStaysShown() {
        startClient("c-b", pid: 200, session: "s-b")
        startClient("c-a", pid: 100, session: "s-a")
        receive(momongaEvent("SessionEnd", client: "c-a", pid: 100, session: "s-a"))
        let lastOfB = book.records["c-b"]?.lastEventID
        procs.kill(100)
        procs.kill(200)

        paneExit()

        XCTAssertEqual(book.records["c-b"]?.ending, .final)
        XCTAssertEqual(book.records["c-b"]?.lastEventID, lastOfB)
        XCTAssertEqual(book.shownClientID, "c-a")
        XCTAssertEqual(row?.sessionID, "s-a")
    }

    private func twoOpenClientsLastRecordingTheSmallerClientID(insertingLargerFirst: Bool) {
        if insertingLargerFirst {
            startClient("c-b", pid: 200, session: "s-b")
            startClient("c-a", pid: 100, session: "s-a")
        } else {
            startClient("c-a", pid: 100, session: "s-a")
            startClient("c-b", pid: 200, session: "s-b")
        }
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100, session: "s-a"))
        procs.kill(100)
        procs.kill(200)
    }

    func test_display_twoClientsSoftEndedInOneSweep_showsTheLargerLastEventID_notTheLargerClientID() {
        for insertingLargerFirst in [true, false] {
            setUp()
            twoOpenClientsLastRecordingTheSmallerClientID(insertingLargerFirst: insertingLargerFirst)

            sweep()

            XCTAssertEqual(book.records["c-a"]?.ending, .soft)
            XCTAssertEqual(book.records["c-b"]?.ending, .soft)
            XCTAssertEqual(book.shownClientID, "c-a", "insertingLargerFirst: \(insertingLargerFirst)")
            XCTAssertEqual(row?.sessionID, "s-a", "insertingLargerFirst: \(insertingLargerFirst)")
        }
    }

    func test_display_twoClientsFinallyEndedInOnePaneExit_showsTheLargerLastEventID_notTheLargerClientID() {
        for insertingLargerFirst in [true, false] {
            setUp()
            twoOpenClientsLastRecordingTheSmallerClientID(insertingLargerFirst: insertingLargerFirst)

            paneExit()

            XCTAssertEqual(book.records["c-a"]?.ending, .final)
            XCTAssertEqual(book.records["c-b"]?.ending, .final)
            XCTAssertEqual(book.shownClientID, "c-a", "insertingLargerFirst: \(insertingLargerFirst)")
            XCTAssertEqual(row?.sessionID, "s-a", "insertingLargerFirst: \(insertingLargerFirst)")
        }
    }

    func test_display_whileAnyRecordIsOpen_showsTheLargestOpenIDOrder_evenAfterAnotherRecordEnds() {
        startClient("c-a", pid: 100, session: "s-a")
        startClient("c-c", pid: 300, session: "s-c")
        startClient("c-b", pid: 200, session: "s-b")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100, session: "s-a"))
        procs.kill(300)

        sweep()

        XCTAssertEqual(book.records["c-c"]?.ending, .soft)
        XCTAssertEqual(book.shownClientID, "c-b")
        XCTAssertEqual(row?.sessionID, "s-b")
    }

    func test_display_ignoredEventWithALargerEventID_movesLastEventID_andTakesTheRow() {
        startClient("c-b", pid: 200, session: "s-b")
        receive(momongaEvent("SessionEnd", client: "c-b", pid: 200, session: "s-b"))
        startClient("c-a", pid: 100, session: "s-a")
        receive(momongaEvent("SessionEnd", client: "c-a", pid: 100, session: "s-a"))
        let ignoredID = MomongaEventIDs.next()

        receive(momongaEvent("UserPromptSubmit", client: "c-b", eventID: ignoredID, run: "r1", pid: 200, session: "s-b"))

        XCTAssertEqual(book.records["c-b"]?.lastEventID, ignoredID)
        XCTAssertEqual(book.records["c-b"]?.ending, .final)
        XCTAssertEqual(book.records["c-b"]?.state, .done)
        XCTAssertEqual(book.shownClientID, "c-b")
        XCTAssertEqual(row?.sessionID, "s-b")
        XCTAssertEqual(row?.state, .done)
    }

    private func softReproduction(lateStopFirst: Bool) {
        let startOfB = MomongaEventIDs.next()
        let endOfA = MomongaEventIDs.next()
        let lateStopOfB = MomongaEventIDs.next()
        procs.spawn(2, at: MomongaTestTime.at(0))
        receive(momongaEvent("SessionStart", client: "c-b", eventID: startOfB, pid: 2, session: "s-b"))
        procs.kill(2)
        let endA = momongaEvent("SessionEnd", client: "c-a", eventID: endOfA, session: "s-a")
        let stopB = momongaEvent("Stop", client: "c-b", eventID: lateStopOfB, run: "r1", pid: 2, session: "s-b")
        if lateStopFirst {
            receive(stopB)
            receive(endA)
        } else {
            receive(endA)
            receive(stopB)
        }
    }

    func test_display_softEndedClientsLateEvent_showsItInBothDeliveryOrders() {
        for lateStopFirst in [false, true] {
            setUp()
            softReproduction(lateStopFirst: lateStopFirst)

            XCTAssertEqual(book.records["c-b"]?.ending, .soft, "lateStopFirst: \(lateStopFirst)")
            XCTAssertEqual(book.records["c-a"]?.ending, .final, "lateStopFirst: \(lateStopFirst)")
            XCTAssertEqual(book.shownClientID, "c-b", "lateStopFirst: \(lateStopFirst)")
            XCTAssertEqual(row?.sessionID, "s-b", "lateStopFirst: \(lateStopFirst)")
        }
    }

    func test_display_finallyEndedClientsLateEvent_showsItInBothDeliveryOrders() {
        for lateStopFirst in [false, true] {
            setUp()
            let endOfB = MomongaEventIDs.next()
            let endOfA = MomongaEventIDs.next()
            let lateStopOfB = MomongaEventIDs.next()
            let endB = momongaEvent("SessionEnd", client: "c-b", eventID: endOfB, session: "s-b")
            let endA = momongaEvent("SessionEnd", client: "c-a", eventID: endOfA, session: "s-a")
            let stopB = momongaEvent("Stop", client: "c-b", eventID: lateStopOfB, run: "r1", session: "s-b")
            let order = lateStopFirst ? [stopB, endB, endA] : [endB, endA, stopB]

            order.forEach(receive)

            XCTAssertEqual(book.records["c-b"]?.ending, .final, "lateStopFirst: \(lateStopFirst)")
            XCTAssertEqual(book.records["c-a"]?.ending, .final, "lateStopFirst: \(lateStopFirst)")
            XCTAssertEqual(book.records["c-b"]?.lastEventID, lateStopOfB, "lateStopFirst: \(lateStopFirst)")
            XCTAssertEqual(book.shownClientID, "c-b", "lateStopFirst: \(lateStopFirst)")
        }
    }

    func test_ignoredEventOfAFinalRecord_onlyMovesLastEventID() throws {
        startClient("c-b", pid: 200, session: "s-b")
        receive(momongaEvent("UserPromptSubmit", client: "c-b", run: "r1", pid: 200, session: "s-b", cwd: "/first"))
        receive(momongaEvent("SessionEnd", client: "c-b", pid: 200, session: "s-b"))
        let before = try XCTUnwrap(book.records["c-b"])
        procs.spawn(300, at: MomongaTestTime.at(0))
        let ignoredID = MomongaEventIDs.next()

        receive(momongaEvent("PreToolUse", client: "c-b", eventID: ignoredID, run: "r2", pid: 300,
                             startedAt: MomongaTestTime.startedAtText, agent: "k1", session: "s-other",
                             cwd: "/elsewhere", projectDir: "/project", tool: "Bash", toolSummary: "ls"))

        var expected = before
        expected.lastEventID = ignoredID
        XCTAssertEqual(book.records["c-b"], expected)
    }

    func test_ignoredEventOfASoftEndedRecord_onlyMovesLastEventID() throws {
        relayedClient()
        let before = try XCTUnwrap(book.records["c-a"])
        XCTAssertEqual(before.ending, .soft, "precondition")
        let ignoredID = MomongaEventIDs.next()

        receive(momongaEvent("PreToolUse", client: "c-a", eventID: ignoredID, run: "r1", pid: 100,
                             cwd: "/elsewhere", projectDir: "/project", tool: "Read", toolSummary: "file"))

        var expected = before
        expected.lastEventID = ignoredID
        XCTAssertEqual(book.records["c-a"], expected)
    }

    func test_ignoredEventWithASmallerEventID_leavesTheRecordUnchanged() throws {
        let smaller = MomongaEventIDs.next()
        startClient("c-b", pid: 200, session: "s-b")
        receive(momongaEvent("SessionEnd", client: "c-b", pid: 200, session: "s-b"))
        let before = try XCTUnwrap(book.records["c-b"])

        receive(momongaEvent("UserPromptSubmit", client: "c-b", eventID: smaller, run: "r1", pid: 200, session: "s-b"))

        XCTAssertEqual(book.records["c-b"], before)
    }

    private func permutations<Element>(_ items: [Element]) -> [[Element]] {
        guard items.count > 1 else { return [items] }
        return items.indices.flatMap { index -> [[Element]] in
            var rest = items
            let head = rest.remove(at: index)
            return permutations(rest).map { [head] + $0 }
        }
    }

    func test_display_noOpenRecord_shownClientIsTheSameForEveryDeliveryOrder() {
        let startOfA = MomongaEventIDs.next()
        let startOfB = MomongaEventIDs.next()
        let endOfA = MomongaEventIDs.next()
        let lateStopOfB = MomongaEventIDs.next()
        let events = [
            momongaEvent("SessionStart", client: "c-a", eventID: startOfA, pid: 1, session: "s-a"),
            momongaEvent("SessionStart", client: "c-b", eventID: startOfB, pid: 2, session: "s-b"),
            momongaEvent("SessionEnd", client: "c-a", eventID: endOfA, pid: 1, session: "s-a"),
            momongaEvent("Stop", client: "c-b", eventID: lateStopOfB, run: "r1", pid: 2, session: "s-b"),
        ]
        let orders = permutations(events)
        XCTAssertEqual(orders.count, 24)

        for (index, order) in orders.enumerated() {
            setUp()
            procs.spawn(1, at: MomongaTestTime.at(0))

            order.forEach(receive)

            XCTAssertTrue(book.records.values.allSatisfy { $0.ending != .open }, "order \(index)")
            XCTAssertEqual(book.records["c-b"]?.lastEventID, lateStopOfB, "order \(index)")
            XCTAssertEqual(book.shownClientID, "c-b", "order \(index)")
        }
    }

    func test_display_lateSessionEndWithTheSmallerEventID_doesNotTakeTheRowOver() {
        startClient("c-z", pid: 100, session: "s-z")
        startClient("c-a", pid: 200, session: "s-a")
        let endOfZ = MomongaEventIDs.next()
        let endOfA = MomongaEventIDs.next()
        procs.kill(100)
        procs.kill(200)
        sweep()
        XCTAssertEqual(book.records["c-z"]?.ending, .soft, "precondition")
        XCTAssertEqual(book.records["c-a"]?.ending, .soft, "precondition")

        receive(momongaEvent("SessionEnd", client: "c-a", eventID: endOfA, pid: 200, session: "s-a"))
        receive(momongaEvent("SessionEnd", client: "c-z", eventID: endOfZ, pid: 100, session: "s-z"))

        XCTAssertEqual(book.records["c-z"]?.ending, .final)
        XCTAssertEqual(book.records["c-a"]?.ending, .final)
        XCTAssertEqual(book.records["c-z"]?.lastEventID, endOfZ)
        XCTAssertEqual(book.records["c-a"]?.lastEventID, endOfA)
        XCTAssertEqual(book.shownClientID, "c-a")
        XCTAssertEqual(row?.sessionID, "s-a")
    }

    func test_display_reversedArrival_followsEventIDsNotArrivalOrder() {
        procs.spawn(100, at: MomongaTestTime.at(0))
        procs.spawn(200, at: MomongaTestTime.at(0))
        let startOfZ = MomongaEventIDs.next()
        let endOfZ = MomongaEventIDs.next()
        let startOfA = MomongaEventIDs.next()
        let endOfA = MomongaEventIDs.next()

        receive(momongaEvent("SessionStart", client: "c-a", eventID: startOfA, pid: 200, session: "s-a"))
        receive(momongaEvent("SessionEnd", client: "c-a", eventID: endOfA, pid: 200, session: "s-a"))
        receive(momongaEvent("SessionStart", client: "c-z", eventID: startOfZ, pid: 100, session: "s-z"))
        receive(momongaEvent("SessionEnd", client: "c-z", eventID: endOfZ, pid: 100, session: "s-z"))

        XCTAssertEqual(book.shownClientID, "c-a")
        XCTAssertEqual(row?.sessionID, "s-a")
    }

    func test_eventWithoutEventID_createsNoRecord() {
        procs.spawn(100, at: MomongaTestTime.at(0))
        receive(momongaEvent("SessionStart", client: "c-a", eventID: nil, pid: 100, session: "s1"))
        receive(momongaEvent("UserPromptSubmit", client: "c-a", eventID: nil, run: "r1", pid: 100, session: "s1"))

        XCTAssertTrue(book.records.isEmpty)
        XCTAssertNil(row)
    }

    func test_eventWithoutEventID_leavesAnExistingRecordUnchanged() {
        startClient("c-a", pid: 100, session: "s1")
        let before = book.records["c-a"]

        receive(momongaEvent("UserPromptSubmit", client: "c-a", eventID: nil, run: "r1", pid: 100, session: "s1"))

        XCTAssertEqual(book.records["c-a"], before)
        XCTAssertEqual(row?.state, .idle)
    }

    func test_lastEventID_isTheAcceptedEventsID_keptAsGiven() {
        procs.spawn(100, at: MomongaTestTime.at(0))
        receive(momongaEvent("SessionStart", client: "c-a", eventID: "019ac3f0-0000-7000-8000-ffffffffff01", pid: 100))

        XCTAssertEqual(book.records["c-a"]?.lastEventID, "019ac3f0-0000-7000-8000-ffffffffff01")
    }

    func test_lastEventID_isTheMaximum_evenWhenASmallerIDArrivesLater() {
        startClient("c-a", pid: 100, session: "s1")
        let smaller = MomongaEventIDs.next()
        let larger = MomongaEventIDs.next()

        receive(momongaEvent("UserPromptSubmit", client: "c-a", eventID: larger, run: "r1", pid: 100, session: "s1"))
        receive(momongaEvent("PreToolUse", client: "c-a", eventID: smaller, run: "r1", pid: 100, session: "s1", tool: "Bash"))

        XCTAssertEqual(book.records["c-a"]?.lastEventID, larger)
    }

    func test_lastEventID_risesForAnOlderRunsEventThatTheRunRulesDrop() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r2", pid: 100, session: "s1"))
        let dropped = MomongaEventIDs.next()

        receive(momongaEvent("PreToolUse", client: "c-a", eventID: dropped, run: "r1", pid: 100, session: "s1", tool: "Bash"))

        XCTAssertEqual(book.records["c-a"]?.runID, "r2")
        XCTAssertNil(book.records["c-a"]?.currentToolName)
        XCTAssertEqual(book.records["c-a"]?.lastEventID, dropped)
    }

    func test_lastEventID_comparesLowercased() {
        procs.spawn(100, at: MomongaTestTime.at(0))
        receive(momongaEvent("SessionStart", client: "c-a", eventID: "019ac3f0-0000-7000-8000-00000000000B", pid: 100))
        receive(momongaEvent("UserPromptSubmit", client: "c-a", eventID: "019ac3f0-0000-7000-8000-00000000000a", run: "r1", pid: 100))

        XCTAssertEqual(book.records["c-a"]?.lastEventID, "019ac3f0-0000-7000-8000-00000000000B")
    }

    func test_display_noOpenRecord_comparesLastEventIDsLowercased() {
        procs.spawn(100, at: MomongaTestTime.at(0))
        procs.spawn(200, at: MomongaTestTime.at(0))
        receive(momongaEvent("SessionStart", client: "c-z", eventID: "019ac3f0-0000-7000-8000-00000000000a", pid: 100, session: "s-z"))
        receive(momongaEvent("SessionStart", client: "c-a", eventID: "019ac3f0-0000-7000-8000-00000000000B", pid: 200, session: "s-a"))
        procs.kill(100)
        procs.kill(200)

        sweep()

        XCTAssertEqual(book.shownClientID, "c-a")
    }

    func test_display_suspendedClientSoftEndedThenItsOwnSessionEndArrivesLast_showsIt() {
        startClient("c-a", pid: 100, session: "502d32")
        receive(momongaEvent("Stop", client: "c-a", run: "r1", pid: 100, session: "502d32"))
        startClient("c-b", pid: 200, session: "003667")
        receive(momongaEvent("SessionEnd", client: "c-b", pid: 200, session: "003667"))
        procs.kill(200)
        procs.kill(100)
        sweep()
        XCTAssertEqual(book.records["c-a"]?.ending, .soft, "precondition")

        receive(momongaEvent("SessionEnd", client: "c-a", pid: 100, session: "502d32"))

        XCTAssertEqual(book.records["c-a"]?.ending, .final)
        XCTAssertEqual(book.shownClientID, "c-a")
        XCTAssertEqual(row?.sessionID, "502d32")
    }

    func test_display_smallerIDArrivingLaterForOneRecord_doesNotTakeTheRowOver() {
        startClient("c-z", pid: 100, session: "s-z")
        startClient("c-a", pid: 200, session: "s-a")
        let lateOfZ = MomongaEventIDs.next()
        let endOfA = MomongaEventIDs.next()
        let endOfZ = MomongaEventIDs.next()
        receive(momongaEvent("SessionEnd", client: "c-z", eventID: endOfZ, pid: 100, session: "s-z"))
        receive(momongaEvent("SessionEnd", client: "c-a", eventID: endOfA, pid: 200, session: "s-a"))
        XCTAssertEqual(book.shownClientID, "c-z", "precondition")

        receive(momongaEvent("Stop", client: "c-z", eventID: lateOfZ, run: "r1", pid: 100, session: "s-z"))

        XCTAssertEqual(book.records["c-z"]?.lastEventID, endOfZ)
        XCTAssertEqual(book.shownClientID, "c-z")
    }

    func test_emptyBook_hasNoRowAndNoChildren() {
        XCTAssertNil(book.shownClientID)
        XCTAssertNil(row)
        XCTAssertEqual(childIDs, [])
    }

    func test_eventWithoutClientID_isIgnored() {
        procs.spawn(100, at: MomongaTestTime.at(0))
        receive(momongaEvent("SessionStart", client: nil, pid: 100, session: "s1"))
        receive(momongaEvent("UserPromptSubmit", client: nil, run: "r1", pid: 100, session: "s1"))

        XCTAssertTrue(book.records.isEmpty)
        XCTAssertNil(row)
    }

    func test_eventWithoutClientID_doesNotChangeAnExistingRow() {
        startClient("c-a", pid: 100, session: "s1")

        receive(momongaEvent("UserPromptSubmit", client: nil, run: "r1", pid: 100, session: "s1"))

        XCTAssertEqual(row?.state, .idle)
    }


    func test_row_cwd_isTheProjectDir_notTheLaterCwd() {
        procs.spawn(100, at: MomongaTestTime.at(0))
        receive(momongaEvent("SessionStart", client: "c-a", pid: 100, session: "s1", cwd: "/p", projectDir: "/p"))
        receive(momongaEvent("PreToolUse", client: "c-a", run: "r1", pid: 100, session: "s1", cwd: "/p/sub",
                             projectDir: "/p", tool: "Bash"))

        XCTAssertEqual(row?.cwd, "/p")
    }

    func test_row_cwd_withoutProjectDir_isTheFirstCwd() {
        procs.spawn(100, at: MomongaTestTime.at(0))
        receive(momongaEvent("SessionStart", client: "c-a", pid: 100, session: "s1", cwd: "/c1"))
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100, session: "s1", cwd: "/c2"))

        XCTAssertEqual(row?.cwd, "/c1")
    }

    func test_row_isBuiltFromTheShownRecord() throws {
        procs.spawn(100, at: MomongaTestTime.at(0))
        book.receive(
            momongaEvent("SessionStart", client: "c-a", pid: 100, session: "s1", cwd: "/repo/sub", projectDir: "/repo"),
            now: MomongaTestTime.at(10), liveness: procs.liveness
        )
        book.receive(
            momongaEvent("PreToolUse", client: "c-a", run: "r1", pid: 100, session: "s1", cwd: "/repo/sub",
                         tool: "Bash", toolSummary: "ls -la"),
            now: MomongaTestTime.at(20), liveness: procs.liveness
        )

        let entry = try XCTUnwrap(row)
        XCTAssertEqual(entry.surfaceID, surface)
        XCTAssertEqual(entry.kind, AgentEntry.momongaKind)
        XCTAssertEqual(entry.source, .hooks)
        XCTAssertEqual(entry.sessionID, "s1")
        XCTAssertEqual(entry.cwd, "/repo")
        XCTAssertEqual(entry.state, .working)
        XCTAssertEqual(entry.currentToolName, "Bash")
        XCTAssertEqual(entry.currentToolSummary, "ls -la")
        XCTAssertEqual(entry.lastEventAt, MomongaTestTime.at(20))
        XCTAssertEqual(book.records["c-a"]?.projectDir, "/repo")
    }

    func test_stop_clearsTheCurrentTool() {
        startClient("c-a", pid: 100, session: "s1")
        receive(momongaEvent("PreToolUse", client: "c-a", run: "r1", pid: 100, tool: "Bash"))

        receive(momongaEvent("Stop", client: "c-a", run: "r1", pid: 100))

        XCTAssertNil(row?.currentToolName)
        XCTAssertNil(row?.currentToolSummary)
    }

    private func receive(_ event: AgentEvent, at offset: TimeInterval) {
        clock = MomongaTestTime.at(offset)
        book.receive(event, now: clock, liveness: procs.liveness)
    }

    private func sweep(at offset: TimeInterval) {
        clock = MomongaTestTime.at(offset)
        book.sweep(now: clock, liveness: procs.liveness)
    }

    func test_staleSweep_demotesAnOlderNonShownWorkingRecord_withoutTouchingIt() {
        procs.spawn(100, at: MomongaTestTime.at(0))
        procs.spawn(200, at: MomongaTestTime.at(0))
        receive(momongaEvent("SessionStart", client: "c-a", pid: 100, session: "s-a"), at: 0)
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100, session: "s-a"), at: 10)
        receive(momongaEvent("SubagentStart", client: "c-a", run: "r1", pid: 100, agent: "k1", session: "s-a"), at: 20)
        receive(momongaEvent("SessionStart", client: "c-b", pid: 200, session: "s-b"), at: 600)
        XCTAssertEqual(book.shownClientID, "c-b", "precondition")
        let childrenBefore = book.records["c-a"]?.children
        XCTAssertEqual(childrenBefore?.keys.sorted(), ["k1"], "precondition")

        sweep(at: 20 + 901)

        XCTAssertEqual(book.records["c-a"]?.state, .idle)
        XCTAssertEqual(book.records["c-a"]?.lastEventAt, MomongaTestTime.at(20))
        XCTAssertEqual(book.records["c-a"]?.ending, .open)
        XCTAssertEqual(book.records["c-a"]?.children, childrenBefore)
        XCTAssertEqual(book.records["c-b"]?.state, .idle)
        XCTAssertEqual(book.shownClientID, "c-b")

        procs.kill(100)
        procs.kill(200)
        sweep(at: 20 + 902)

        XCTAssertEqual(book.records["c-a"]?.ending, .soft)
        XCTAssertEqual(book.records["c-b"]?.ending, .soft)
        XCTAssertEqual(book.shownClientID, "c-b", "c-b holds the larger lastEventID")
    }

    func test_staleSweep_workingAtExactly15Minutes_staysWorking_andPastItBecomesIdle() {
        procs.spawn(100, at: MomongaTestTime.at(0))
        receive(momongaEvent("SessionStart", client: "c-a", pid: 100, session: "s-a"), at: 0)
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100, session: "s-a"), at: 10)

        sweep(at: 10 + 15 * 60)
        XCTAssertEqual(book.records["c-a"]?.state, .working)

        sweep(at: 10 + 15 * 60 + 1)
        XCTAssertEqual(book.records["c-a"]?.state, .idle)
        XCTAssertEqual(row?.state, .idle)
        XCTAssertEqual(row?.lastEventAt, MomongaTestTime.at(10))
    }

    func test_staleSweep_neverDemotesABlockedRecord() {
        procs.spawn(100, at: MomongaTestTime.at(0))
        receive(momongaEvent("SessionStart", client: "c-a", pid: 100, session: "s-a"), at: 0)
        receive(momongaEvent("PermissionRequest", client: "c-a", run: "r1", pid: 100, session: "s-a", tool: "Bash"), at: 10)

        sweep(at: 10 + 3600)

        XCTAssertEqual(book.records["c-a"]?.state, .blocked)
    }

    func test_staleSweep_alsoSoftEndsDeadClientsInTheSameSweep() {
        procs.spawn(100, at: MomongaTestTime.at(0))
        procs.spawn(200, at: MomongaTestTime.at(0))
        receive(momongaEvent("SessionStart", client: "c-a", pid: 100, session: "s-a"), at: 0)
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", pid: 100, session: "s-a"), at: 1)
        receive(momongaEvent("SessionStart", client: "c-b", pid: 200, session: "s-b"), at: 2)
        receive(momongaEvent("UserPromptSubmit", client: "c-b", run: "r1", pid: 200, session: "s-b"), at: 3)
        procs.kill(200)

        sweep(at: 3 + 901)

        XCTAssertEqual(book.records["c-b"]?.ending, .soft)
        XCTAssertEqual(book.records["c-b"]?.state, .done)
        XCTAssertEqual(book.records["c-a"]?.ending, .open)
        XCTAssertEqual(book.records["c-a"]?.state, .idle)
        XCTAssertEqual(book.shownClientID, "c-a")
    }

    private func blockClientA(at offset: TimeInterval) {
        receive(momongaEvent("SessionStart", client: "c-a", session: "s-a"), at: 0)
        receive(momongaEvent("UserPromptSubmit", client: "c-a", run: "r1", session: "s-a"), at: 1)
        receive(momongaEvent("PreToolUse", client: "c-a", run: "r1", session: "s-a", tool: "Read", toolSummary: "a.swift"), at: 2)
        receive(momongaEvent("PermissionRequest", client: "c-a", run: "r1", session: "s-a", tool: "Bash"), at: offset)
    }

    func test_blockedSince_isSetOnEnteringBlocked_andClearedOnLeaving() {
        blockClientA(at: 10)
        XCTAssertEqual(book.records["c-a"]?.state, .blocked)
        XCTAssertEqual(book.records["c-a"]?.blockedSince, MomongaTestTime.at(10))

        receive(momongaEvent("PostToolUse", client: "c-a", run: "r1", session: "s-a", tool: "Bash"), at: 20)
        XCTAssertNil(book.records["c-a"]?.blockedSince)
    }

    func test_raceWindow_parentPreToolUseWithin1_5s_keepsBlockedAndTool_butAcceptsTheRest() {
        procs.spawn(100, at: MomongaTestTime.at(0))
        blockClientA(at: 10)
        let heldEventID = MomongaEventIDs.next()

        receive(momongaEvent("PreToolUse", client: "c-a", eventID: heldEventID, run: "r2", pid: 100, session: "s-a", tool: "Bash", toolSummary: "ls"), at: 11.4)

        let record = book.records["c-a"]
        XCTAssertEqual(record?.state, .blocked)
        XCTAssertEqual(record?.currentToolName, "Read")
        XCTAssertEqual(record?.currentToolSummary, "a.swift")
        XCTAssertEqual(record?.pid, 100)
        XCTAssertEqual(record?.runID, "r2")
        XCTAssertEqual(record?.lastEventAt, MomongaTestTime.at(11.4))
        XCTAssertEqual(record?.lastEventID, heldEventID)
        XCTAssertEqual(record?.blockedSince, MomongaTestTime.at(10))
    }

    func test_raceWindow_parentPreToolUseAt1_5s_movesToWorking() {
        blockClientA(at: 10)

        receive(momongaEvent("PreToolUse", client: "c-a", run: "r1", session: "s-a", tool: "Bash", toolSummary: "ls"), at: 11.5)

        XCTAssertEqual(book.records["c-a"]?.state, .working)
        XCTAssertEqual(book.records["c-a"]?.currentToolName, "Bash")
        XCTAssertEqual(book.records["c-a"]?.currentToolSummary, "ls")
        XCTAssertNil(book.records["c-a"]?.blockedSince)
    }

    func test_raceWindow_repeatedBlockingEventDoesNotSlideTheAnchor() {
        blockClientA(at: 10)
        receive(momongaEvent("PermissionRequest", client: "c-a", run: "r1", session: "s-a", tool: "Bash"), at: 11.0)
        XCTAssertEqual(book.records["c-a"]?.blockedSince, MomongaTestTime.at(10))

        receive(momongaEvent("PreToolUse", client: "c-a", run: "r1", session: "s-a", tool: "Bash"), at: 11.6)

        XCTAssertEqual(book.records["c-a"]?.state, .working)
    }

    func test_raceWindow_childPreToolUseWithinWindow_updatesTheChild_andKeepsTheRecordBlocked() {
        blockClientA(at: 10)

        receive(momongaEvent("PreToolUse", client: "c-a", run: "r1", agent: "k1", session: "s-a", tool: "Grep", toolSummary: "foo"), at: 10.5)

        let record = book.records["c-a"]
        XCTAssertEqual(record?.state, .blocked)
        XCTAssertEqual(record?.children["k1"]?.state, .working)
        XCTAssertEqual(record?.children["k1"]?.lastToolName, "Grep")
        XCTAssertEqual(record?.children["k1"]?.lastToolSummary, "foo")
    }

    func test_raceWindow_postToolUseStopAndUserPromptSubmit_clearBlockedImmediately() {
        let cases: [(String, AgentState)] = [("PostToolUse", .working), ("Stop", .idle), ("UserPromptSubmit", .working)]
        for (name, expected) in cases {
            setUp()
            blockClientA(at: 10)

            receive(momongaEvent(name, client: "c-a", run: "r1", session: "s-a", tool: "Bash"), at: 10.5)

            XCTAssertEqual(book.records["c-a"]?.state, expected, name)
            XCTAssertNil(book.records["c-a"]?.blockedSince, name)
        }
    }

    func test_raceWindow_isPerRecord_anotherClientsPreToolUseIsNotHeld() {
        receive(momongaEvent("SessionStart", client: "c-b", session: "s-b"), at: 0.5)
        receive(momongaEvent("UserPromptSubmit", client: "c-b", run: "r1", session: "s-b"), at: 0.6)
        blockClientA(at: 10)

        receive(momongaEvent("PreToolUse", client: "c-b", run: "r1", session: "s-b", tool: "Bash"), at: 10.5)

        XCTAssertEqual(book.records["c-b"]?.state, .working)
        XCTAssertEqual(book.records["c-b"]?.currentToolName, "Bash")
        XCTAssertEqual(book.records["c-a"]?.state, .blocked)
    }
}
