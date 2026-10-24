import AppKit
import XCTest
@testable import Calyx

@MainActor
final class SplitDividerViewShowsLineTests: XCTestCase {

    private func makeDivider() -> SplitDividerView {
        let divider = SplitDividerView(direction: .horizontal)
        divider.frame = CGRect(x: 0, y: 0, width: 18, height: 600)
        divider.layoutSubtreeIfNeeded()
        return divider
    }

    func test_showsLine_defaultsToTrue_withVisibleStrip() {
        let divider = makeDivider()
        XCTAssertTrue(divider.showsLine)
        XCTAssertFalse(divider.subviews.isEmpty)
        XCTAssertTrue(divider.subviews.contains { !$0.isHidden })
    }

    func test_showsLineFalse_hidesStrip_keepsSplitterRole() {
        let divider = makeDivider()
        divider.showsLine = false
        divider.layoutSubtreeIfNeeded()
        XCTAssertTrue(divider.subviews.allSatisfy(\.isHidden))
        XCTAssertEqual(divider.accessibilityRole(), .splitter)
        XCTAssertTrue(divider.isAccessibilityElement())
    }

    func test_showsLineTrueAgain_restoresStrip() {
        let divider = makeDivider()
        divider.showsLine = false
        divider.showsLine = true
        divider.layoutSubtreeIfNeeded()
        XCTAssertTrue(divider.subviews.contains { !$0.isHidden })
    }
}
