import AppKit
import XCTest
@testable import Calyx

final class WindowHeaderLayoutTests: XCTestCase {

    func test_constants() {
        XCTAssertEqual(WindowHeaderLayout.height, 40)
        XCTAssertEqual(WindowHeaderLayout.fallbackTrafficLightsTrailingX, 72)
    }

    func test_pillHeight_isTwelvePointMediumLineHeightPlusTwelve() {
        XCTAssertEqual(WindowHeaderLayout.pillHeight, 27)
    }

    func test_pillTopAndBottom_areWholePointsCenteredWithinHalfAPoint() {
        XCTAssertEqual(WindowHeaderLayout.pillTop, 7)
        XCTAssertEqual(WindowHeaderLayout.pillBottom, 34)
        XCTAssertEqual(WindowHeaderLayout.pillTop, WindowHeaderLayout.pillTop.rounded())
        XCTAssertEqual(WindowHeaderLayout.pillBottom, WindowHeaderLayout.pillBottom.rounded())
        let pillCenter = (WindowHeaderLayout.pillTop + WindowHeaderLayout.pillBottom) / 2
        XCTAssertEqual(pillCenter, WindowHeaderLayout.height / 2, accuracy: 0.5)
    }

    func test_cards_contentCardGapBelowThePillsEqualsGapAboveThem() throws {
        let insets = try XCTUnwrap(PaneLayoutGeometry.contentCardInsets(cardTopFollowsHeaderPills: true, style: .cards))
        XCTAssertEqual(WindowHeaderLayout.height + insets.top - WindowHeaderLayout.pillBottom, WindowHeaderLayout.pillTop, accuracy: 0.0001)
    }

    func test_cards_sidebarCardGapBelowThePillsEqualsGapAboveThem() throws {
        let insets = try XCTUnwrap(PaneLayoutGeometry.sidebarCardInsets(cardTopFollowsHeaderPills: true, style: .cards))
        XCTAssertEqual(WindowHeaderLayout.height + insets.top - WindowHeaderLayout.pillBottom, WindowHeaderLayout.pillTop, accuracy: 0.0001)
    }

    func test_cards_cardTopInsetFollowingThePills_isNonNegativeAndBalancesTheGaps() throws {
        let content = try XCTUnwrap(PaneLayoutGeometry.contentCardInsets(cardTopFollowsHeaderPills: true, style: .cards))
        let sidebar = try XCTUnwrap(PaneLayoutGeometry.sidebarCardInsets(cardTopFollowsHeaderPills: true, style: .cards))
        for inset in [content.top, sidebar.top, PaneLayoutGeometry.outerInsets(cardTopFollowsHeaderPills: true, style: .cards).top] {
            XCTAssertGreaterThanOrEqual(inset, 0)
            XCTAssertEqual(inset, 1)
            XCTAssertEqual(WindowHeaderLayout.height + inset - WindowHeaderLayout.pillBottom, WindowHeaderLayout.pillTop, accuracy: 0.0001)
        }
    }

    func test_cards_whileRecoveryBarShown_cardTopsUseTheVisibleGap() throws {
        let content = try XCTUnwrap(PaneLayoutGeometry.contentCardInsets(cardTopFollowsHeaderPills: false, style: .cards))
        let sidebar = try XCTUnwrap(PaneLayoutGeometry.sidebarCardInsets(cardTopFollowsHeaderPills: false, style: .cards))
        XCTAssertEqual(content.top, 12)
        XCTAssertEqual(sidebar.top, 12)
    }

    func test_leadingClearance_usesMeasuredValueWhenWindowed() {
        XCTAssertEqual(WindowHeaderLayout(trafficLightsTrailingX: 80, isFullScreen: false).leadingClearance, 80)
    }

    func test_leadingClearance_fallsBackWhenNilZeroOrNegative() {
        XCTAssertEqual(WindowHeaderLayout(trafficLightsTrailingX: nil, isFullScreen: false).leadingClearance, 72)
        XCTAssertEqual(WindowHeaderLayout(trafficLightsTrailingX: 0, isFullScreen: false).leadingClearance, 72)
        XCTAssertEqual(WindowHeaderLayout(trafficLightsTrailingX: -5, isFullScreen: false).leadingClearance, 72)
    }

    func test_leadingClearance_usesMeasuredValueInFullScreen() {
        XCTAssertEqual(WindowHeaderLayout(trafficLightsTrailingX: 80, isFullScreen: true).leadingClearance, 80)
        XCTAssertEqual(WindowHeaderLayout(trafficLightsTrailingX: 72, isFullScreen: true).leadingClearance, 72)
    }

    func test_chipsLeading_windowed() {
        XCTAssertEqual(WindowHeaderLayout(trafficLightsTrailingX: 72, isFullScreen: false).chipsLeading, 84)
        XCTAssertEqual(WindowHeaderLayout(trafficLightsTrailingX: 90, isFullScreen: false).chipsLeading, 102)
    }

    func test_chipsLeading_fallback() {
        XCTAssertEqual(WindowHeaderLayout(trafficLightsTrailingX: nil, isFullScreen: false).chipsLeading, 84)
    }

    func test_chipsLeading_fullScreen_clearsTrafficLights() {
        XCTAssertEqual(WindowHeaderLayout(trafficLightsTrailingX: 72, isFullScreen: true).chipsLeading, 84)
        XCTAssertEqual(WindowHeaderLayout(trafficLightsTrailingX: 90, isFullScreen: true).chipsLeading, 102)
    }

    func test_chipsTrailingInset() {
        XCTAssertEqual(WindowHeaderLayout.chipsTrailingInset(style: .cards), 0)
        XCTAssertEqual(WindowHeaderLayout.chipsTrailingInset(style: .lines), 12)
    }

    func test_tabStripLeadingInset_sidebarVisible_windowed() {
        let layout = WindowHeaderLayout(trafficLightsTrailingX: 90, isFullScreen: false)
        XCTAssertEqual(layout.tabStripLeadingInset(sidebarVisible: true, style: .cards), 12)
        XCTAssertEqual(layout.tabStripLeadingInset(sidebarVisible: true, style: .lines), 4)
    }

    func test_tabStripLeadingInset_sidebarVisible_fullScreen() {
        let layout = WindowHeaderLayout(trafficLightsTrailingX: 90, isFullScreen: true)
        XCTAssertEqual(layout.tabStripLeadingInset(sidebarVisible: true, style: .cards), 12)
        XCTAssertEqual(layout.tabStripLeadingInset(sidebarVisible: true, style: .lines), 4)
    }

    func test_tabStripLeadingInset_sidebarHidden_windowed_clearsTrafficLights() {
        let layout = WindowHeaderLayout(trafficLightsTrailingX: 90, isFullScreen: false)
        XCTAssertEqual(layout.tabStripLeadingInset(sidebarVisible: false, style: .cards), 102)
        XCTAssertEqual(layout.tabStripLeadingInset(sidebarVisible: false, style: .lines), 102)
    }

    func test_tabStripLeadingInset_sidebarHidden_fullScreen_clearsTrafficLights() {
        let layout = WindowHeaderLayout(trafficLightsTrailingX: 90, isFullScreen: true)
        XCTAssertEqual(layout.tabStripLeadingInset(sidebarVisible: false, style: .cards), 102)
        XCTAssertEqual(layout.tabStripLeadingInset(sidebarVisible: false, style: .lines), 102)
    }
}
