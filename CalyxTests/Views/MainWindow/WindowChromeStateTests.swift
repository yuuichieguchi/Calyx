import AppKit
import XCTest
@testable import Calyx

@MainActor
final class WindowChromeStateTests: XCTestCase {

    func test_headerLayout_followsMeasuredTrafficLightsAndFullScreen() {
        let state = WindowChromeState()
        state.trafficLightsTrailingX = 90
        state.isFullScreen = false
        XCTAssertEqual(state.headerLayout.chipsLeading, 102)
        state.isFullScreen = true
        XCTAssertEqual(state.headerLayout.chipsLeading, 102)
    }

    func test_headerLayout_fallsBackWithoutMeasurement() {
        let state = WindowChromeState()
        state.trafficLightsTrailingX = nil
        state.isFullScreen = false
        XCTAssertEqual(state.headerLayout.chipsLeading, 84)
    }
}
