import AppKit
import XCTest
@testable import Calyx

@MainActor
final class PaneCardViewTests: XCTestCase {

    private static let cardSize = CGSize(width: 400, height: 300)

    private struct Fixture {
        let leafID: UUID
        let surfaceView: SurfaceView
        let wrapper: SurfaceScrollView
        let card: PaneCardView
    }

    private func makeFixture(style: PaneLayoutStyle) -> Fixture {
        let leafID = UUID()
        let surfaceView = SurfaceView(frame: .zero)
        let wrapper = SurfaceScrollView(surfaceView: surfaceView)
        let card = PaneCardView(leafID: leafID, scrollWrapper: wrapper, style: style)
        card.frame = CGRect(origin: .zero, size: Self.cardSize)
        card.layoutSubtreeIfNeeded()
        return Fixture(leafID: leafID, surfaceView: surfaceView, wrapper: wrapper, card: card)
    }

    private func descendant(of view: NSView, identifier: String) -> NSView? {
        for subview in view.subviews {
            if subview.accessibilityIdentifier() == identifier { return subview }
            if let found = descendant(of: subview, identifier: identifier) { return found }
        }
        return nil
    }

    private func button(_ identifier: String, in card: PaneCardView) throws -> NSButton {
        try XCTUnwrap(descendant(of: card, identifier: identifier) as? NSButton, "missing button \(identifier)")
    }

    private func isEffectivelyVisible(_ view: NSView, within root: NSView) -> Bool {
        var current: NSView? = view
        while let node = current, node !== root {
            if node.isHidden { return false }
            current = node.superview
        }
        return true
    }

    private func allButtonIDs(_ leafID: UUID) -> [String] {
        [
            AccessibilityID.PaneHeader.splitRightButton(leafID),
            AccessibilityID.PaneHeader.splitDownButton(leafID),
            AccessibilityID.PaneHeader.zoomButton(leafID),
            AccessibilityID.PaneHeader.closeButton(leafID),
        ]
    }

    func test_init_defaultsToLines() {
        let wrapper = SurfaceScrollView(surfaceView: SurfaceView(frame: .zero))
        let leafID = UUID()
        let card = PaneCardView(leafID: leafID, scrollWrapper: wrapper)
        XCTAssertEqual(card.style, .lines)
        XCTAssertEqual(card.leafID, leafID)
        XCTAssertTrue(card.scrollWrapper === wrapper)
        XCTAssertTrue(card.isFlipped)
    }

    func test_lines_wrapperFillsBounds_noHeader_noChrome() {
        let fixture = makeFixture(style: .lines)
        XCTAssertTrue(fixture.wrapper.superview === fixture.card)
        XCTAssertEqual(fixture.wrapper.frame, fixture.card.bounds)
        let header = descendant(of: fixture.card, identifier: AccessibilityID.PaneHeader.container(fixture.leafID))
        XCTAssertTrue(header == nil || header!.isHidden, "lines style must not show a header")
        let layer = fixture.card.layer
        XCTAssertEqual(layer?.cornerRadius ?? 0, 0)
        XCTAssertFalse(layer?.masksToBounds ?? false)
        XCTAssertEqual(layer?.borderWidth ?? 0, 0)
    }

    func test_cards_headerAndWrapperFrames() throws {
        let fixture = makeFixture(style: .cards)
        let header = try XCTUnwrap(descendant(of: fixture.card, identifier: AccessibilityID.PaneHeader.container(fixture.leafID)))
        XCTAssertFalse(header.isHidden)
        XCTAssertEqual(header.frame, CGRect(x: 0, y: 0, width: 400, height: 28))
        XCTAssertEqual(fixture.wrapper.frame, CGRect(x: 0, y: 28, width: 400, height: 272))
    }

    func test_cards_layerIsRoundedMaskedAndBordered() throws {
        let fixture = makeFixture(style: .cards)
        let layer = try XCTUnwrap(fixture.card.layer)
        XCTAssertEqual(layer.cornerRadius, 12)
        XCTAssertEqual(layer.cornerCurve, .continuous)
        XCTAssertTrue(layer.masksToBounds)
        XCTAssertEqual(layer.borderWidth, 1)
    }

    func test_cards_resizeRelayoutsWrapper() throws {
        let fixture = makeFixture(style: .cards)
        fixture.card.setFrameSize(CGSize(width: 500, height: 200))
        fixture.card.layoutSubtreeIfNeeded()
        let header = try XCTUnwrap(descendant(of: fixture.card, identifier: AccessibilityID.PaneHeader.container(fixture.leafID)))
        XCTAssertEqual(header.frame, CGRect(x: 0, y: 0, width: 500, height: 28))
        XCTAssertEqual(fixture.wrapper.frame, CGRect(x: 0, y: 28, width: 500, height: 172))
    }

    func test_switchingStyle_cardsToLines_restoresPlainLayout() {
        let fixture = makeFixture(style: .cards)
        fixture.card.style = .lines
        fixture.card.layoutSubtreeIfNeeded()
        XCTAssertEqual(fixture.wrapper.frame, fixture.card.bounds)
        XCTAssertEqual(fixture.card.layer?.cornerRadius ?? 0, 0)
        XCTAssertEqual(fixture.card.layer?.borderWidth ?? 0, 0)
        XCTAssertFalse(fixture.card.layer?.masksToBounds ?? false)
        let header = descendant(of: fixture.card, identifier: AccessibilityID.PaneHeader.container(fixture.leafID))
        XCTAssertTrue(header == nil || header!.isHidden)
    }

    func test_cards_tooShortCard_hidesHeaderAndFillsWithWrapper() {
        let fixture = makeFixture(style: .cards)
        fixture.card.setFrameSize(CGSize(width: 400, height: 28))
        fixture.card.layoutSubtreeIfNeeded()
        XCTAssertEqual(fixture.wrapper.frame, CGRect(x: 0, y: 0, width: 400, height: 28))
        let header = descendant(of: fixture.card, identifier: AccessibilityID.PaneHeader.container(fixture.leafID))
        XCTAssertTrue(header == nil || header!.isHidden)
    }

    func test_buttons_visibleOnlyWhenActive() throws {
        let fixture = makeFixture(style: .cards)
        fixture.card.allowsZoom = true
        fixture.card.isActive = true
        for id in allButtonIDs(fixture.leafID) {
            XCTAssertTrue(isEffectivelyVisible(try button(id, in: fixture.card), within: fixture.card), "\(id) visible when active")
        }
        fixture.card.isActive = false
        for id in allButtonIDs(fixture.leafID) {
            XCTAssertTrue(try button(id, in: fixture.card).isHidden, "\(id) hidden when inactive")
        }
    }

    func test_zoomButton_hiddenWhenZoomNotAllowed() throws {
        let fixture = makeFixture(style: .cards)
        fixture.card.isActive = true
        fixture.card.allowsZoom = false
        XCTAssertTrue(try button(AccessibilityID.PaneHeader.zoomButton(fixture.leafID), in: fixture.card).isHidden)
        XCTAssertFalse(try button(AccessibilityID.PaneHeader.splitRightButton(fixture.leafID), in: fixture.card).isHidden)
        XCTAssertFalse(try button(AccessibilityID.PaneHeader.closeButton(fixture.leafID), in: fixture.card).isHidden)
    }

    func test_buttonLabels() throws {
        let fixture = makeFixture(style: .cards)
        fixture.card.isActive = true
        fixture.card.allowsZoom = true
        XCTAssertEqual(try button(AccessibilityID.PaneHeader.splitRightButton(fixture.leafID), in: fixture.card).accessibilityLabel(), "Split Right")
        XCTAssertEqual(try button(AccessibilityID.PaneHeader.splitDownButton(fixture.leafID), in: fixture.card).accessibilityLabel(), "Split Down")
        XCTAssertEqual(try button(AccessibilityID.PaneHeader.closeButton(fixture.leafID), in: fixture.card).accessibilityLabel(), "Close Pane")
    }

    func test_zoomButton_reflectsIsZoomed() throws {
        let fixture = makeFixture(style: .cards)
        fixture.card.isActive = true
        fixture.card.allowsZoom = true
        let zoom = try button(AccessibilityID.PaneHeader.zoomButton(fixture.leafID), in: fixture.card)

        fixture.card.isZoomed = false
        XCTAssertEqual(zoom.accessibilityLabel(), "Zoom Pane")
        let unzoomedImage = zoom.image

        fixture.card.isZoomed = true
        XCTAssertEqual(zoom.accessibilityLabel(), "Unzoom Pane")
        XCTAssertNotNil(zoom.image)
        XCTAssertFalse(zoom.image === unzoomedImage, "the zoom button image must change with isZoomed")
    }

    func test_buttons_refuseFirstResponder() throws {
        let fixture = makeFixture(style: .cards)
        fixture.card.isActive = true
        fixture.card.allowsZoom = true
        for id in allButtonIDs(fixture.leafID) {
            XCTAssertTrue(try button(id, in: fixture.card).refusesFirstResponder, "\(id) must refuse first responder")
        }
    }

    func test_buttonClicks_fireHeaderActions() throws {
        let fixture = makeFixture(style: .cards)
        fixture.card.isActive = true
        fixture.card.allowsZoom = true
        var received: [PaneHeaderAction] = []
        fixture.card.onHeaderAction = { received.append($0) }

        try button(AccessibilityID.PaneHeader.splitRightButton(fixture.leafID), in: fixture.card).performClick(nil)
        try button(AccessibilityID.PaneHeader.splitDownButton(fixture.leafID), in: fixture.card).performClick(nil)
        try button(AccessibilityID.PaneHeader.zoomButton(fixture.leafID), in: fixture.card).performClick(nil)
        try button(AccessibilityID.PaneHeader.closeButton(fixture.leafID), in: fixture.card).performClick(nil)

        XCTAssertEqual(received, [.splitRight, .splitDown, .toggleZoom, .close])
    }

    func test_title_isShownInHeaderLabel() throws {
        let fixture = makeFixture(style: .cards)
        fixture.card.title = "~/projects/calyx"
        let label = try XCTUnwrap(descendant(of: fixture.card, identifier: AccessibilityID.PaneHeader.title(fixture.leafID)) as? NSTextField)
        XCTAssertEqual(label.stringValue, "~/projects/calyx")
        XCTAssertEqual(fixture.card.title, "~/projects/calyx")
    }

    func test_palette_isAppliedToBorderAndTitle() throws {
        let fixture = makeFixture(style: .cards)
        let palette = PaneCardPalette.make(themeColor: .systemBlue, terminalForeground: .systemRed)
        fixture.card.palette = palette
        fixture.card.layoutSubtreeIfNeeded()
        XCTAssertEqual(fixture.card.palette, palette)
        let border = try XCTUnwrap(fixture.card.layer?.borderColor.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB))
        let expected = try XCTUnwrap(palette.border.usingColorSpace(.sRGB))
        XCTAssertEqual(border.redComponent, expected.redComponent, accuracy: 0.01)
        XCTAssertEqual(border.greenComponent, expected.greenComponent, accuracy: 0.01)
        XCTAssertEqual(border.blueComponent, expected.blueComponent, accuracy: 0.01)
        XCTAssertEqual(border.alphaComponent, expected.alphaComponent, accuracy: 0.01)
        let label = try XCTUnwrap(descendant(of: fixture.card, identifier: AccessibilityID.PaneHeader.title(fixture.leafID)) as? NSTextField)
        XCTAssertEqual(label.textColor, palette.title)
    }

    private func assertLayerBackground(_ card: PaneCardView, equals color: NSColor, file: StaticString = #filePath, line: UInt = #line) throws {
        let actual = try XCTUnwrap(card.layer?.backgroundColor.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB), file: file, line: line)
        let expected = try XCTUnwrap(color.usingColorSpace(.sRGB), file: file, line: line)
        XCTAssertEqual(actual.redComponent, expected.redComponent, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(actual.greenComponent, expected.greenComponent, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(actual.blueComponent, expected.blueComponent, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(actual.alphaComponent, expected.alphaComponent, accuracy: 0.001, file: file, line: line)
    }

    private func hasNoVisibleFill(_ card: PaneCardView) -> Bool {
        guard let background = card.layer?.backgroundColor else { return true }
        return background.alpha == 0
    }

    func test_cards_layerBackgroundIsPaletteFill() throws {
        let fixture = makeFixture(style: .cards)
        try assertLayerBackground(fixture.card, equals: fixture.card.palette.fill)
    }

    func test_lines_hasNoFill() {
        let fixture = makeFixture(style: .lines)
        XCTAssertTrue(hasNoVisibleFill(fixture.card))
    }

    func test_switchingStyle_togglesFill() throws {
        let fixture = makeFixture(style: .cards)
        fixture.card.style = .lines
        fixture.card.layoutSubtreeIfNeeded()
        XCTAssertTrue(hasNoVisibleFill(fixture.card))
        fixture.card.style = .cards
        fixture.card.layoutSubtreeIfNeeded()
        try assertLayerBackground(fixture.card, equals: fixture.card.palette.fill)
    }

    func test_cards_newPaletteUpdatesFill() throws {
        let fixture = makeFixture(style: .cards)
        let palette = PaneCardPalette.make(themeColor: .white, terminalForeground: .black)
        fixture.card.palette = palette
        fixture.card.layoutSubtreeIfNeeded()
        try assertLayerBackground(fixture.card, equals: palette.fill)
    }

    func test_cards_paletteDifferingOnlyInFillUpdatesFill() throws {
        let fixture = makeFixture(style: .cards)
        let current = fixture.card.palette
        let fill = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5)
        let palette = PaneCardPalette(border: current.border, fill: fill, title: current.title, icon: current.icon)
        fixture.card.palette = palette
        fixture.card.layoutSubtreeIfNeeded()
        try assertLayerBackground(fixture.card, equals: fill)
    }

    func test_headerBackgroundMouseDown_makesSurfaceFirstResponder() throws {
        let fixture = makeFixture(style: .cards)
        fixture.card.isActive = false
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        host.addSubview(fixture.card)
        fixture.card.frame = host.bounds
        fixture.card.layoutSubtreeIfNeeded()
        window.makeFirstResponder(nil)
        XCTAssertFalse(window.firstResponder === fixture.surfaceView, "precondition")

        let pointInCard = NSPoint(x: fixture.card.bounds.width - 40, y: 14)
        let pointInWindow = fixture.card.convert(pointInCard, to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: pointInWindow,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ))
        let frameView = try XCTUnwrap(host.superview)
        let hit = try XCTUnwrap(frameView.hitTest(frameView.convert(pointInWindow, from: nil)))
        hit.mouseDown(with: event)

        XCTAssertTrue(window.firstResponder === fixture.surfaceView, "a header-background click must focus the pane's surface")
    }
}
