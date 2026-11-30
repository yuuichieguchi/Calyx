//
//  EndpointLivenessTests.swift
//  CalyxTests
//
//  Spec Feature C, J1 / C.3 G1: `EndpointLiveness` is the Calyx process's
//  liveness identifier written into agent-endpoint.json -- its pid and
//  its start time as `%a %b %e %H:%M:%S %Y` in UTC / C locale, runs of
//  spaces collapsed to one and the ends trimmed. Every reader compares it
//  with `TZ=UTC LC_ALL=C ps -p <pid> -o lstart=` normalised the same way,
//  so `current()` is checked here against that very command, run on every
//  test run (V3-4 verified the equality over 894 processes).
//
//  Coverage:
//  - current() is non-nil, its pid is getpid(), its startText equals the
//    normalised ps output (computed independently, TestHostLiveness)
//  - startText has the J1 shape (regex)
//  - normalize collapses runs of spaces and trims
//  - Equatable compares both fields
//  - AgentEndpointFile.write(...liveness:...) stores exactly the given
//    liveness (not current()), as "pid" (number) and "pidStart" (string)
//
//  NOT covered (no seam): "pid 0 / proc_pidinfo failure -> nil" (C.4).
//  `current()` takes no argument and always queries getpid(); forcing a
//  proc_pidinfo failure needs an injection point the planned API does not
//  have.
//

import XCTest
@testable import Calyx

final class EndpointLivenessTests: XCTestCase {

    private let shapePattern = #"^[A-Z][a-z]{2} [A-Z][a-z]{2} [0-9]{1,2} [0-9]{2}:[0-9]{2}:[0-9]{2} [0-9]{4}$"#

    func test_current_isTheTestHostsPidAndItsNormalisedPsStartTime() throws {
        let liveness = try XCTUnwrap(EndpointLiveness.current())
        XCTAssertEqual(liveness.pid, getpid())
        let fromPs = try XCTUnwrap(TestHostLiveness.startText(ofPid: getpid()), "precondition: ps reports this process")
        XCTAssertEqual(liveness.startText, fromPs,
                       "startText must equal `TZ=UTC LC_ALL=C ps -p <pid> -o lstart=` normalised")
    }

    func test_current_startTextHasTheJ1Shape() throws {
        let text = try XCTUnwrap(EndpointLiveness.current()).startText
        XCTAssertNotNil(text.range(of: shapePattern, options: .regularExpression),
                        "startText must look like `Tue Oct 7 01:02:03 2026`, got \(text)")
    }

    func test_normalize_collapsesRunsOfSpacesAndTrims() {
        XCTAssertEqual(EndpointLiveness.normalize("Tue Oct  7 01:02:03 2026 "), "Tue Oct 7 01:02:03 2026")
        XCTAssertEqual(EndpointLiveness.normalize("  Mon Jan 12 23:59:59 2026"), "Mon Jan 12 23:59:59 2026")
        XCTAssertEqual(EndpointLiveness.normalize("Wed Feb   3 00:00:00 2027   "), "Wed Feb 3 00:00:00 2027")
        XCTAssertEqual(EndpointLiveness.normalize("Thu Mar 5 10:11:12 2026"), "Thu Mar 5 10:11:12 2026",
                       "an already-normal text is unchanged")
    }

    func test_equatable_comparesPidAndStartText() {
        let a = EndpointLiveness(pid: 10, startText: "Tue Oct 7 01:02:03 2026")
        XCTAssertEqual(a, EndpointLiveness(pid: 10, startText: "Tue Oct 7 01:02:03 2026"))
        XCTAssertNotEqual(a, EndpointLiveness(pid: 11, startText: "Tue Oct 7 01:02:03 2026"))
        XCTAssertNotEqual(a, EndpointLiveness(pid: 10, startText: "Tue Oct 7 01:02:04 2026"))
    }

    func test_endpointFileWrite_storesTheGivenLiveness() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("EndpointLivenessTests-" + UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try AgentEndpointFile.write(
            port: 41830, token: "t", wakeProofKey: IPCWakeProofKey.random(),
            liveness: EndpointLiveness(pid: 4242, startText: "Tue Oct 7 01:02:03 2026"),
            directory: dir
        )
        let data = try Data(contentsOf: URL(fileURLWithPath: dir + "/agent-endpoint.json"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["pid"] as? Int, 4242)
        XCTAssertNil(json["pid"] as? String)
        XCTAssertEqual(json["pidStart"] as? String, "Tue Oct 7 01:02:03 2026")
    }

    // MARK: - startMilliseconds

    func test_startMilliseconds_ofALiveChildProcess_isNearItsSpawnTime_andNilAfterItIsReaped() throws {
        let before = Int64(Date().timeIntervalSince1970 * 1000)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        try process.run()
        let after = Int64(Date().timeIntervalSince1970 * 1000)
        defer { if process.isRunning { process.terminate() } }

        let start = try XCTUnwrap(EndpointLiveness.startMilliseconds(ofPid: process.processIdentifier))
        XCTAssertGreaterThanOrEqual(start, before - 1000)
        XCTAssertLessThanOrEqual(start, after + 1000)

        process.terminate()
        process.waitUntilExit()

        XCTAssertNil(EndpointLiveness.startMilliseconds(ofPid: process.processIdentifier))
    }

    func test_startMilliseconds_ofThisProcess_matchesKernProcStart() throws {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        XCTAssertEqual(sysctl(&mib, 4, &info, &size, nil, 0), 0, "precondition")
        let tv = info.kp_proc.p_un.__p_starttime
        let kernMs = Int64(tv.tv_sec) * 1000 + Int64(tv.tv_usec) / 1000

        let start = try XCTUnwrap(EndpointLiveness.startMilliseconds(ofPid: getpid()))
        XCTAssertLessThanOrEqual(abs(start - kernMs), 2000)
        XCTAssertLessThanOrEqual(start, Int64(Date().timeIntervalSince1970 * 1000))
    }

    func test_startMilliseconds_ofThisProcess_hasTheSecondsCurrentPrints() throws {
        let start = try XCTUnwrap(EndpointLiveness.startMilliseconds(ofPid: getpid()))
        let seconds = start >= 0 ? start / 1000 : (start - 999) / 1000
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        XCTAssertEqual(formatter.string(from: Date(timeIntervalSince1970: TimeInterval(seconds))),
                       try XCTUnwrap(EndpointLiveness.current()).startText)
    }

    func test_startMilliseconds_fromSecondsAndMicroseconds_floorsInIntegers() {
        let cases: [(UInt64, UInt64, Int64)] = [
            (2_150_784_492, 2000, 2_150_784_492_002),
            (8_783_607_853, 3999, 8_783_607_853_003),
            (1_077_404_185, 999, 1_077_404_185_000),
            (1_077_404_185, 1000, 1_077_404_185_001),
            (0, 999, 0),
        ]
        for (seconds, microseconds, expected) in cases {
            XCTAssertEqual(EndpointLiveness.startMilliseconds(seconds: seconds, microseconds: microseconds), expected,
                           "\(seconds) s \(microseconds) us")
        }
    }

    func test_startMilliseconds_fromSecondsAndMicroseconds_unrepresentable_isInt64Min() {
        XCTAssertEqual(EndpointLiveness.startMilliseconds(seconds: UInt64.max, microseconds: 0), Int64.min)
    }

    func test_startMilliseconds_microsecondsAboveInt64Max_whoseResultFits_isTheResult() {
        XCTAssertEqual(EndpointLiveness.startMilliseconds(seconds: 0, microseconds: 9_223_372_036_854_775_808),
                       9_223_372_036_854_775)
        XCTAssertEqual(EndpointLiveness.startMilliseconds(seconds: 0, microseconds: UInt64.max),
                       18_446_744_073_709_551)
    }

    func test_startMilliseconds_resultExactlyInt64Max_isInt64Max_andOnePastIsInt64Min() {
        XCTAssertEqual(EndpointLiveness.startMilliseconds(seconds: 9_223_372_036_854_775, microseconds: 807_999),
                       Int64.max)
        XCTAssertEqual(EndpointLiveness.startMilliseconds(seconds: 9_223_372_036_854_775, microseconds: 808_000),
                       Int64.min)
    }

    func test_startMilliseconds_secondsTimesThousandOverflowingUInt64_isInt64Min() {
        XCTAssertEqual(EndpointLiveness.startMilliseconds(seconds: UInt64.max / 1000 + 1, microseconds: 0), Int64.min)
    }

    func test_startMilliseconds_fromSecondsAndMicroseconds_nearInt64Max_doesNotTrap() {
        let seconds = UInt64(Int64.max / 1000)
        let exact = Int64.max / 1000
        let (product, overflowA) = exact.multipliedReportingOverflow(by: 1000)
        let (sum, overflowB) = product.addingReportingOverflow(999)
        let expected = overflowA || overflowB ? Int64.min : sum
        XCTAssertEqual(expected, Int64.min, "precondition: 9223372036854775999 exceeds Int64.max")
        XCTAssertEqual(EndpointLiveness.startMilliseconds(seconds: seconds, microseconds: 999_999), expected)
    }
}
