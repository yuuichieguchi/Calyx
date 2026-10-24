import AppKit
import XCTest
@testable import Calyx

@MainActor
final class PaneTitleTests: XCTestCase {

    private let home = "/Users/x"

    func test_resolve_prefersTrimmedTitle() {
        XCTAssertEqual(PaneTitleResolver.resolve(title: "  vim  ", cwd: "/Users/x/proj", home: home), "vim")
    }

    func test_resolve_blankTitle_fallsBackToAbbreviatedCwd() {
        XCTAssertEqual(PaneTitleResolver.resolve(title: "   ", cwd: "/Users/x/proj", home: home), "~/proj")
    }

    func test_resolve_nilTitle_fallsBackToAbbreviatedCwd() {
        XCTAssertEqual(PaneTitleResolver.resolve(title: nil, cwd: "/Users/x/a/b", home: home), "~/a/b")
    }

    func test_resolve_deepCwd_isAbbreviated() {
        XCTAssertEqual(PaneTitleResolver.resolve(title: nil, cwd: "/Users/x/a/b/c", home: home), "~/…/b/c")
    }

    func test_resolve_homeCwd_isTilde() {
        XCTAssertEqual(PaneTitleResolver.resolve(title: "", cwd: "/Users/x", home: home), "~")
    }

    func test_resolve_nilCwd_isTerminal() {
        XCTAssertEqual(PaneTitleResolver.resolve(title: nil, cwd: nil, home: home), "Terminal")
    }

    func test_resolve_emptyCwd_isTerminal() {
        XCTAssertEqual(PaneTitleResolver.resolve(title: " \n", cwd: "", home: home), "Terminal")
    }

    func test_tracker_initialDisplayTitle() {
        let tracker = PaneTitleTracker(
            surfaceView: SurfaceView(frame: .zero), initialTitle: nil, initialCwd: "/Users/x/proj",
            home: home, notificationCenter: NotificationCenter()
        )
        XCTAssertEqual(tracker.displayTitle, "~/proj")
    }

    func test_tracker_titleNotification_updatesSynchronously() {
        let center = NotificationCenter()
        let surface = SurfaceView(frame: .zero)
        let tracker = PaneTitleTracker(surfaceView: surface, initialTitle: nil, initialCwd: nil, home: home, notificationCenter: center)
        var changes: [String] = []
        tracker.onChange = { changes.append($0) }

        center.post(name: .ghosttySetTitle, object: surface, userInfo: ["title": "htop"])

        XCTAssertEqual(tracker.displayTitle, "htop")
        XCTAssertEqual(changes, ["htop"])
    }

    func test_tracker_pwdNotification_updatesWhenNoTitle() {
        let center = NotificationCenter()
        let surface = SurfaceView(frame: .zero)
        let tracker = PaneTitleTracker(surfaceView: surface, initialTitle: nil, initialCwd: nil, home: home, notificationCenter: center)
        var changes: [String] = []
        tracker.onChange = { changes.append($0) }

        center.post(name: .ghosttySetPwd, object: surface, userInfo: ["pwd": "/Users/x/src"])

        XCTAssertEqual(tracker.displayTitle, "~/src")
        XCTAssertEqual(changes, ["~/src"])
    }

    func test_tracker_pwdChange_underATitle_doesNotFireOnChange() {
        let center = NotificationCenter()
        let surface = SurfaceView(frame: .zero)
        let tracker = PaneTitleTracker(surfaceView: surface, initialTitle: "vim", initialCwd: "/Users/x", home: home, notificationCenter: center)
        var changes: [String] = []
        tracker.onChange = { changes.append($0) }

        center.post(name: .ghosttySetPwd, object: surface, userInfo: ["pwd": "/Users/x/other"])

        XCTAssertEqual(tracker.displayTitle, "vim")
        XCTAssertTrue(changes.isEmpty)
    }

    func test_tracker_sameTitleTwice_firesOnce() {
        let center = NotificationCenter()
        let surface = SurfaceView(frame: .zero)
        let tracker = PaneTitleTracker(surfaceView: surface, initialTitle: nil, initialCwd: nil, home: home, notificationCenter: center)
        var changes: [String] = []
        tracker.onChange = { changes.append($0) }

        center.post(name: .ghosttySetTitle, object: surface, userInfo: ["title": "make"])
        center.post(name: .ghosttySetTitle, object: surface, userInfo: ["title": "make"])

        XCTAssertEqual(changes, ["make"])
    }

    func test_tracker_ignoresOtherSurfaces() {
        let center = NotificationCenter()
        let surface = SurfaceView(frame: .zero)
        let other = SurfaceView(frame: .zero)
        let tracker = PaneTitleTracker(surfaceView: surface, initialTitle: "mine", initialCwd: nil, home: home, notificationCenter: center)
        var changes: [String] = []
        tracker.onChange = { changes.append($0) }

        center.post(name: .ghosttySetTitle, object: other, userInfo: ["title": "theirs"])
        center.post(name: .ghosttySetPwd, object: other, userInfo: ["pwd": "/tmp"])

        XCTAssertEqual(tracker.displayTitle, "mine")
        XCTAssertTrue(changes.isEmpty)
    }
}
