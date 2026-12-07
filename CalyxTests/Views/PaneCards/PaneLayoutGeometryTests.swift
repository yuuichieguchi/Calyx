import AppKit
import XCTest
@testable import Calyx

final class PaneLayoutGeometryTests: XCTestCase {

    private static let containerBounds = CGRect(x: 0, y: 0, width: 800, height: 600)

    private func assertInsets(
        _ actual: NSEdgeInsets,
        top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(actual.top, top, accuracy: 0.0001, "top", file: file, line: line)
        XCTAssertEqual(actual.left, left, accuracy: 0.0001, "left", file: file, line: line)
        XCTAssertEqual(actual.bottom, bottom, accuracy: 0.0001, "bottom", file: file, line: line)
        XCTAssertEqual(actual.right, right, accuracy: 0.0001, "right", file: file, line: line)
    }

    private func assertWhole(_ value: CGFloat, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(value, value.rounded(), "\(message) must sit on a whole point, got \(value)", file: file, line: line)
    }

    private var cardsInsets: NSEdgeInsets {
        PaneLayoutGeometry.outerInsets(cardTopFollowsHeaderPills: true, style: .cards)
    }

    private var expectedCardsLeft: CGFloat { PaneGap.visible }
    private var expectedCardsTop: CGFloat { 1 }

    func test_lineStyleValues() {
        let style = PaneLayoutStyle.lines
        XCTAssertEqual(style.separatorThickness, 1)
        XCTAssertEqual(style.cornerRadius, 0)
        XCTAssertEqual(style.headerHeight, 0)
        XCTAssertTrue(style.drawsSeparatorLine)
        XCTAssertFalse(style.snapsToPoints)
        XCTAssertFalse(style.showsHeader)
    }

    func test_cardStyleValues() {
        let style = PaneLayoutStyle.cards
        XCTAssertEqual(style.separatorThickness, 12)
        XCTAssertEqual(style.cornerRadius, 12)
        XCTAssertEqual(style.headerHeight, 28)
        XCTAssertFalse(style.drawsSeparatorLine)
        XCTAssertTrue(style.snapsToPoints)
        XCTAssertTrue(style.showsHeader)
        XCTAssertNotEqual(PaneLayoutStyle.cards, PaneLayoutStyle.lines)
    }

    func test_visibleGapIs12() {
        XCTAssertEqual(PaneGap.visible, 12)
    }

    func test_trailingContentInset() {
        XCTAssertEqual(SidebarContentView.trailingContentInset, 12)
    }

    func test_outerInsets_cards_followingPills() {
        assertInsets(
            PaneLayoutGeometry.outerInsets(cardTopFollowsHeaderPills: true, style: .cards),
            top: 1, left: 12, bottom: 12, right: 12
        )
    }

    func test_outerInsets_cards_notFollowingPills() {
        assertInsets(
            PaneLayoutGeometry.outerInsets(cardTopFollowsHeaderPills: false, style: .cards),
            top: 12, left: 12, bottom: 12, right: 12
        )
    }

    func test_outerInsets_cards_gapBelowHeaderPillsEqualsGapAboveThem() {
        XCTAssertEqual(
            WindowHeaderLayout.height + cardsInsets.top - WindowHeaderLayout.pillBottom,
            WindowHeaderLayout.pillTop,
            accuracy: 0.0001
        )
        assertWhole(cardsInsets.top, "cards top inset")
    }

    func test_contentCardInsets_cards_matchOuterInsets() throws {
        for follows in [false, true] {
            let insets = try XCTUnwrap(PaneLayoutGeometry.contentCardInsets(cardTopFollowsHeaderPills: follows, style: .cards))
            assertInsets(insets, top: follows ? 1 : 12, left: 12, bottom: 12, right: 12)
        }
    }

    func test_contentCardInsets_lines_isNil() {
        for follows in [false, true] {
            XCTAssertNil(PaneLayoutGeometry.contentCardInsets(cardTopFollowsHeaderPills: follows, style: .lines))
        }
    }

    func test_sidebarCardInsets_lines_isNil() {
        for follows in [false, true] {
            XCTAssertNil(PaneLayoutGeometry.sidebarCardInsets(cardTopFollowsHeaderPills: follows, style: .lines))
        }
    }

    func test_sidebarCardInsets_cards_followingPills() throws {
        let insets = try XCTUnwrap(PaneLayoutGeometry.sidebarCardInsets(cardTopFollowsHeaderPills: true, style: .cards))
        assertInsets(insets, top: 1, left: 12, bottom: 12, right: 0)
    }

    func test_sidebarCardInsets_cards_notFollowingPills() throws {
        let insets = try XCTUnwrap(PaneLayoutGeometry.sidebarCardInsets(cardTopFollowsHeaderPills: false, style: .cards))
        assertInsets(insets, top: 12, left: 12, bottom: 12, right: 0)
    }

    func test_sidebarCard_gapBelowHeaderPillsEqualsGapAboveThem() throws {
        let sidebar = try XCTUnwrap(PaneLayoutGeometry.sidebarCardInsets(cardTopFollowsHeaderPills: true, style: .cards))
        XCTAssertEqual(WindowHeaderLayout.height + sidebar.top - WindowHeaderLayout.pillBottom, WindowHeaderLayout.pillTop, accuracy: 0.0001)
        XCTAssertEqual(sidebar.top, cardsInsets.top, accuracy: 0.0001)
        XCTAssertEqual(sidebar.bottom, cardsInsets.bottom, accuracy: 0.0001)
    }

    func test_sidebarCard_gapsToWindowEdgesAndPaneCardsAreTheVisibleGap() throws {
        let sidebar = try XCTUnwrap(PaneLayoutGeometry.sidebarCardInsets(cardTopFollowsHeaderPills: true, style: .cards))
        XCTAssertEqual(sidebar.left, PaneGap.visible, accuracy: 0.0001)
        XCTAssertEqual(sidebar.bottom, PaneGap.visible, accuracy: 0.0001)
        XCTAssertEqual(sidebar.right + cardsInsets.left, PaneGap.visible, accuracy: 0.0001)
    }

    func test_outerInsets_lines_areZeroInEveryCombination() {
        for follows in [false, true] {
            assertInsets(
                PaneLayoutGeometry.outerInsets(cardTopFollowsHeaderPills: follows, style: .lines),
                top: 0, left: 0, bottom: 0, right: 0
            )
        }
    }

    func test_contentRect_appliesEachEdgeInset() {
        let insets = NSEdgeInsets(top: 5, left: 7, bottom: 11, right: 13)
        XCTAssertEqual(
            PaneLayoutGeometry.contentRect(bounds: Self.containerBounds, insets: insets),
            CGRect(x: 7, y: 5, width: 780, height: 584)
        )
    }

    func test_contentRect_zeroInsetsIsBounds() {
        XCTAssertEqual(
            PaneLayoutGeometry.contentRect(bounds: Self.containerBounds, insets: NSEdgeInsetsZero),
            Self.containerBounds
        )
    }

    func test_contentRect_neverNullOrNegative_whenInsetsExceedBounds() {
        let rect = PaneLayoutGeometry.contentRect(
            bounds: CGRect(x: 0, y: 0, width: 10, height: 10),
            insets: NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        )
        XCTAssertFalse(rect.isNull)
        XCTAssertGreaterThanOrEqual(rect.width, 0)
        XCTAssertGreaterThanOrEqual(rect.height, 0)
    }

    func test_splitRects_lines_horizontal_matchesTodaysMath() {
        let result = PaneLayoutGeometry.splitRects(in: Self.containerBounds, ratio: 0.5, direction: .horizontal, style: .lines)
        XCTAssertEqual(result.first, CGRect(x: 0, y: 0, width: 399.5, height: 600))
        XCTAssertEqual(result.separator, CGRect(x: 399.5, y: 0, width: 1, height: 600))
        XCTAssertEqual(result.second, CGRect(x: 400.5, y: 0, width: 399.5, height: 600))
    }

    func test_splitRects_lines_vertical_matchesTodaysMath() {
        let result = PaneLayoutGeometry.splitRects(in: Self.containerBounds, ratio: 0.5, direction: .vertical, style: .lines)
        XCTAssertEqual(result.first, CGRect(x: 0, y: 0, width: 800, height: 299.5))
        XCTAssertEqual(result.separator, CGRect(x: 0, y: 299.5, width: 800, height: 1))
        XCTAssertEqual(result.second, CGRect(x: 0, y: 300.5, width: 800, height: 299.5))
    }

    func test_splitRects_lines_enforcesMinimumPaneSize() {
        let result = PaneLayoutGeometry.splitRects(in: Self.containerBounds, ratio: 0.01, direction: .horizontal, style: .lines)
        XCTAssertEqual(result.first, CGRect(x: 0, y: 0, width: 50, height: 600))
        XCTAssertEqual(result.separator, CGRect(x: 50, y: 0, width: 1, height: 600))
        XCTAssertEqual(result.second, CGRect(x: 51, y: 0, width: 749, height: 600))
    }

    func test_splitRects_lines_offsetRect_keepsOrigin() {
        let rect = CGRect(x: 100, y: 40, width: 400, height: 200)
        let result = PaneLayoutGeometry.splitRects(in: rect, ratio: 0.25, direction: .horizontal, style: .lines)
        XCTAssertEqual(result.first, CGRect(x: 100, y: 40, width: 99.5, height: 200))
        XCTAssertEqual(result.separator, CGRect(x: 199.5, y: 40, width: 1, height: 200))
        XCTAssertEqual(result.second, CGRect(x: 200.5, y: 40, width: 299.5, height: 200))
    }

    func test_dividerHitFrame_horizontal_expandsAcrossXBy3() {
        XCTAssertEqual(
            PaneLayoutGeometry.dividerHitFrame(separator: CGRect(x: 399.5, y: 0, width: 1, height: 600), direction: .horizontal),
            CGRect(x: 396.5, y: 0, width: 7, height: 600)
        )
    }

    func test_dividerHitFrame_vertical_expandsAcrossYBy3() {
        XCTAssertEqual(
            PaneLayoutGeometry.dividerHitFrame(separator: CGRect(x: 0, y: 299.5, width: 800, height: 1), direction: .vertical),
            CGRect(x: 0, y: 296.5, width: 800, height: 7)
        )
    }

    func test_dividerHitFrame_cardsSeparator() {
        XCTAssertEqual(
            PaneLayoutGeometry.dividerHitFrame(separator: CGRect(x: 388, y: 0, width: 12, height: 600), direction: .horizontal),
            CGRect(x: 385, y: 0, width: 18, height: 600)
        )
    }

    func test_singleLeafCard_fillsContentRect() {
        let content = PaneLayoutGeometry.contentRect(bounds: Self.containerBounds, insets: cardsInsets)
        XCTAssertEqual(content.minX, expectedCardsLeft, accuracy: 0.0001)
        XCTAssertEqual(content.minY, expectedCardsTop, accuracy: 0.0001)
        XCTAssertEqual(content.maxX, 800 - 12, accuracy: 0.0001)
        XCTAssertEqual(content.maxY, 600 - 12, accuracy: 0.0001)
    }

    func test_splitRects_cards_horizontalHalf_tilesContentWithA12ptSnappedGap() {
        let content = PaneLayoutGeometry.contentRect(bounds: Self.containerBounds, insets: cardsInsets)
        let result = PaneLayoutGeometry.splitRects(in: content, ratio: 0.5, direction: .horizontal, style: .cards)

        XCTAssertEqual(result.separator.width, 12)
        XCTAssertEqual(result.first.minX, content.minX, accuracy: 0.0001)
        XCTAssertEqual(result.first.maxX, result.separator.minX, accuracy: 0.0001)
        XCTAssertEqual(result.second.minX, result.separator.maxX, accuracy: 0.0001)
        XCTAssertEqual(result.second.maxX, content.maxX, accuracy: 0.0001)
        for rect in [result.first, result.separator, result.second] {
            XCTAssertEqual(rect.minY, content.minY, accuracy: 0.0001)
            XCTAssertEqual(rect.height, content.height, accuracy: 0.0001)
        }
        assertWhole(result.separator.minX, "separator x")
        assertWhole(result.first.width, "first width")
        assertWhole(result.second.width, "second width")
        XCTAssertEqual(result.separator.midX, content.minX + content.width * 0.5, accuracy: 1)
        XCTAssertEqual(result.first.width, (content.width - 12) / 2, accuracy: 1)
        XCTAssertEqual(result.second.width, (content.width - 12) / 2, accuracy: 1)
    }

    func test_splitRects_cards_verticalHalf_tilesContentWithA12ptSnappedGap() {
        let content = PaneLayoutGeometry.contentRect(bounds: Self.containerBounds, insets: cardsInsets)
        let result = PaneLayoutGeometry.splitRects(in: content, ratio: 0.5, direction: .vertical, style: .cards)

        XCTAssertEqual(result.separator.height, 12)
        XCTAssertEqual(result.first.minY, content.minY, accuracy: 0.0001)
        XCTAssertEqual(result.first.maxY, result.separator.minY, accuracy: 0.0001)
        XCTAssertEqual(result.second.minY, result.separator.maxY, accuracy: 0.0001)
        XCTAssertEqual(result.second.maxY, content.maxY, accuracy: 0.0001)
        for rect in [result.first, result.separator, result.second] {
            XCTAssertEqual(rect.minX, content.minX, accuracy: 0.0001)
            XCTAssertEqual(rect.width, content.width, accuracy: 0.0001)
        }
        assertWhole(result.separator.minY, "separator y")
        assertWhole(result.second.minY, "second y")
        XCTAssertEqual(result.separator.midY, content.minY + content.height * 0.5, accuracy: 1)
    }

    func test_splitRects_cards_enforcesMinimumPaneSize() {
        let content = CGRect(x: 0, y: 12, width: 788, height: 576)
        let result = PaneLayoutGeometry.splitRects(in: content, ratio: 0.01, direction: .horizontal, style: .cards)
        XCTAssertEqual(result.first, CGRect(x: 0, y: 12, width: 50, height: 576))
        XCTAssertEqual(result.separator, CGRect(x: 50, y: 12, width: 12, height: 576))
        XCTAssertEqual(result.second, CGRect(x: 62, y: 12, width: 726, height: 576))
    }

    func test_splitRects_cards_fractionalCenterSnapsToWholePoints() {
        let content = CGRect(x: 0, y: 0, width: 801, height: 600)
        let result = PaneLayoutGeometry.splitRects(in: content, ratio: 0.5, direction: .horizontal, style: .cards)
        assertWhole(result.separator.minX, "separator x")
        assertWhole(result.first.width, "first width")
        assertWhole(result.second.width, "second width")
        XCTAssertEqual(result.separator.width, 12)
        XCTAssertEqual(result.first.maxX, result.separator.minX, accuracy: 0.0001)
        XCTAssertEqual(result.second.maxX, 801, accuracy: 0.0001)
        XCTAssertEqual(result.separator.midX, 400.5, accuracy: 1)
    }

    func test_cardInterior_cards_splitsHeaderAndTerminal() {
        let interior = PaneLayoutGeometry.cardInterior(size: CGSize(width: 400, height: 300), style: .cards)
        XCTAssertEqual(interior.header, CGRect(x: 0, y: 0, width: 400, height: 28))
        XCTAssertEqual(interior.terminal, CGRect(x: 0, y: 28, width: 400, height: 272))
    }

    func test_cardInterior_cards_tooShortForHeader_dropsHeader() {
        let interior = PaneLayoutGeometry.cardInterior(size: CGSize(width: 400, height: 28), style: .cards)
        XCTAssertNil(interior.header)
        XCTAssertEqual(interior.terminal, CGRect(x: 0, y: 0, width: 400, height: 28))
    }

    func test_cardInterior_cards_justTallEnough_keepsHeader() {
        let interior = PaneLayoutGeometry.cardInterior(size: CGSize(width: 400, height: 29), style: .cards)
        XCTAssertEqual(interior.header, CGRect(x: 0, y: 0, width: 400, height: 28))
        XCTAssertEqual(interior.terminal, CGRect(x: 0, y: 28, width: 400, height: 1))
    }

    func test_cardInterior_lines_hasNoHeader() {
        let interior = PaneLayoutGeometry.cardInterior(size: CGSize(width: 400, height: 300), style: .lines)
        XCTAssertNil(interior.header)
        XCTAssertEqual(interior.terminal, CGRect(x: 0, y: 0, width: 400, height: 300))
    }

    func test_singleTerminalSize_lines_matchesContainerBounds() {
        let size = PaneLayoutGeometry.singleTerminalSize(
            containerBounds: Self.containerBounds,
            insets: NSEdgeInsetsZero,
            style: .lines
        )
        XCTAssertEqual(size, NSSize(width: 800, height: 600))
    }

    func test_singleTerminalSize_cards_subtractsInsetsAndHeaderHeight() {
        let size = PaneLayoutGeometry.singleTerminalSize(
            containerBounds: Self.containerBounds,
            insets: cardsInsets,
            style: .cards
        )
        XCTAssertEqual(size, NSSize(width: 776, height: 559))
    }

    func test_singleTerminalSize_zeroBounds_returnsNil() {
        XCTAssertNil(PaneLayoutGeometry.singleTerminalSize(
            containerBounds: .zero,
            insets: cardsInsets,
            style: .cards
        ))
    }

    func test_leafTerminalSizes_nestedSplits_matchesRecursiveLayout() {
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let tree = SplitTree(root: .split(SplitData(
            direction: .horizontal,
            ratio: 0.5,
            first: .leaf(id: a),
            second: .split(SplitData(
                direction: .vertical,
                ratio: 0.5,
                first: .leaf(id: b),
                second: .leaf(id: c)
            ))
        )), focusedLeafID: a)

        let lineSizes = PaneLayoutGeometry.leafTerminalSizes(
            for: tree,
            containerBounds: Self.containerBounds,
            insets: NSEdgeInsetsZero,
            style: .lines
        )
        let firstH = PaneLayoutGeometry.splitRects(in: Self.containerBounds, ratio: 0.5, direction: .horizontal, style: .lines)
        let secondV = PaneLayoutGeometry.splitRects(in: firstH.second, ratio: 0.5, direction: .vertical, style: .lines)
        XCTAssertEqual(lineSizes[a], firstH.first.size)
        XCTAssertEqual(lineSizes[b], secondV.first.size)
        XCTAssertEqual(lineSizes[c], secondV.second.size)

        let cardSizes = PaneLayoutGeometry.leafTerminalSizes(
            for: tree,
            containerBounds: Self.containerBounds,
            insets: cardsInsets,
            style: .cards
        )
        let content = PaneLayoutGeometry.contentRect(bounds: Self.containerBounds, insets: cardsInsets)
        let cardH = PaneLayoutGeometry.splitRects(in: content, ratio: 0.5, direction: .horizontal, style: .cards)
        let cardV = PaneLayoutGeometry.splitRects(in: cardH.second, ratio: 0.5, direction: .vertical, style: .cards)
        XCTAssertEqual(cardSizes[a], PaneLayoutGeometry.cardInterior(size: cardH.first.size, style: .cards).terminal.size)
        XCTAssertEqual(cardSizes[b], PaneLayoutGeometry.cardInterior(size: cardV.first.size, style: .cards).terminal.size)
        XCTAssertEqual(cardSizes[c], PaneLayoutGeometry.cardInterior(size: cardV.second.size, style: .cards).terminal.size)
    }

    func test_splitNewLeafTerminalSize_horizontalAndVertical_andUnknownLeaf() {
        let existing = UUID()
        let tree = SplitTree(leafID: existing)

        let hSize = PaneLayoutGeometry.splitNewLeafTerminalSize(
            splitting: existing,
            in: tree,
            direction: .horizontal,
            containerBounds: Self.containerBounds,
            insets: cardsInsets,
            style: .cards
        )
        let content = PaneLayoutGeometry.contentRect(bounds: Self.containerBounds, insets: cardsInsets)
        let hRects = PaneLayoutGeometry.splitRects(in: content, ratio: 0.5, direction: .horizontal, style: .cards)
        XCTAssertEqual(hSize, PaneLayoutGeometry.cardInterior(size: hRects.second.size, style: .cards).terminal.size)

        let vSize = PaneLayoutGeometry.splitNewLeafTerminalSize(
            splitting: existing,
            in: tree,
            direction: .vertical,
            containerBounds: Self.containerBounds,
            insets: NSEdgeInsetsZero,
            style: .lines
        )
        let vRects = PaneLayoutGeometry.splitRects(in: Self.containerBounds, ratio: 0.5, direction: .vertical, style: .lines)
        XCTAssertEqual(vSize, vRects.second.size)

        XCTAssertNil(PaneLayoutGeometry.splitNewLeafTerminalSize(
            splitting: UUID(),
            in: tree,
            direction: .horizontal,
            containerBounds: Self.containerBounds,
            insets: NSEdgeInsetsZero,
            style: .lines
        ))
    }
}
