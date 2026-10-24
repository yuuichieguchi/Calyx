import AppKit

enum PaneHeaderAction: Sendable, Equatable {
    case splitRight
    case splitDown
    case toggleZoom
    case close
}

@MainActor
final class PaneHeaderView: NSView {

    private static let horizontalPadding: CGFloat = 10
    private static let iconSize: CGFloat = 14
    private static let iconTitleSpacing: CGFloat = 6
    private static let buttonSize: CGFloat = 22
    private static let buttonSpacing: CGFloat = 2
    private static let trailingPadding: CGFloat = 6
    private static let symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)

    var onAction: ((PaneHeaderAction) -> Void)?
    var onBackgroundClick: (() -> Void)?

    var title: String {
        get { titleLabel.stringValue }
        set { titleLabel.stringValue = newValue }
    }

    var palette: PaneCardPalette {
        didSet { applyPalette() }
    }

    var showsButtons = false {
        didSet { updateButtons() }
    }

    var allowsZoom = false {
        didSet { updateButtons() }
    }

    var isZoomed = false {
        didSet { updateButtons() }
    }

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let splitRightButton: NSButton
    private let splitDownButton: NSButton
    private let zoomButton: NSButton
    private let closeButton: NSButton
    private let zoomImage = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: "Zoom Pane")
    private let unzoomImage = NSImage(systemSymbolName: "arrow.down.right.and.arrow.up.left", accessibilityDescription: "Unzoom Pane")

    private var orderedButtons: [NSButton] { [splitRightButton, splitDownButton, zoomButton, closeButton] }

    init(leafID: UUID, palette: PaneCardPalette) {
        self.palette = palette
        splitRightButton = Self.makeButton(symbol: "rectangle.split.2x1", label: "Split Right", identifier: AccessibilityID.PaneHeader.splitRightButton(leafID))
        splitDownButton = Self.makeButton(symbol: "rectangle.split.1x2", label: "Split Down", identifier: AccessibilityID.PaneHeader.splitDownButton(leafID))
        zoomButton = Self.makeButton(symbol: nil, label: "Zoom Pane", identifier: AccessibilityID.PaneHeader.zoomButton(leafID))
        closeButton = Self.makeButton(symbol: "xmark", label: "Close Pane", identifier: AccessibilityID.PaneHeader.closeButton(leafID))
        super.init(frame: .zero)

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier(AccessibilityID.PaneHeader.container(leafID))

        iconView.image = NSImage(systemSymbolName: "terminal", accessibilityDescription: nil)
        iconView.symbolConfiguration = Self.symbolConfiguration
        iconView.imageScaling = .scaleProportionallyDown
        addSubview(iconView)

        titleLabel.setAccessibilityIdentifier(AccessibilityID.PaneHeader.title(leafID))
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        addSubview(titleLabel)

        splitRightButton.target = self
        splitRightButton.action = #selector(splitRightClicked(_:))
        splitDownButton.target = self
        splitDownButton.action = #selector(splitDownClicked(_:))
        zoomButton.target = self
        zoomButton.action = #selector(zoomClicked(_:))
        closeButton.target = self
        closeButton.action = #selector(closeClicked(_:))
        orderedButtons.forEach(addSubview)

        applyPalette()
        updateButtons()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        let sizeChanged = newSize != frame.size
        super.setFrameSize(newSize)
        if sizeChanged {
            layoutContents()
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton ? hit : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onBackgroundClick?()
    }

    private static func makeButton(symbol: String?, label: String, identifier: String) -> NSButton {
        let button = NSButton()
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.symbolConfiguration = symbolConfiguration
        if let symbol {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        }
        button.title = ""
        button.refusesFirstResponder = true
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.setAccessibilityIdentifier(identifier)
        return button
    }

    private func applyPalette() {
        iconView.contentTintColor = palette.icon
        titleLabel.textColor = palette.title
        orderedButtons.forEach { $0.contentTintColor = palette.icon }
    }

    private func updateButtons() {
        splitRightButton.isHidden = !showsButtons
        splitDownButton.isHidden = !showsButtons
        closeButton.isHidden = !showsButtons
        zoomButton.isHidden = !(showsButtons && allowsZoom)
        let zoomLabel = isZoomed ? "Unzoom Pane" : "Zoom Pane"
        zoomButton.image = isZoomed ? unzoomImage : zoomImage
        zoomButton.toolTip = zoomLabel
        zoomButton.setAccessibilityLabel(zoomLabel)
        layoutContents()
    }

    private func layoutContents() {
        let height = bounds.height
        let width = bounds.width
        iconView.frame = CGRect(
            x: Self.horizontalPadding,
            y: (height - Self.iconSize) / 2,
            width: Self.iconSize,
            height: Self.iconSize
        )

        var buttonX = width - Self.trailingPadding
        for button in orderedButtons.reversed() where !button.isHidden {
            buttonX -= Self.buttonSize
            button.frame = CGRect(x: buttonX, y: (height - Self.buttonSize) / 2, width: Self.buttonSize, height: Self.buttonSize)
            buttonX -= Self.buttonSpacing
        }

        let titleX = iconView.frame.maxX + Self.iconTitleSpacing
        let titleHeight = titleLabel.intrinsicContentSize.height
        titleLabel.frame = CGRect(
            x: titleX,
            y: (height - titleHeight) / 2,
            width: max(0, buttonX - Self.iconTitleSpacing - titleX),
            height: titleHeight
        )
    }

    @objc private func splitRightClicked(_ sender: NSButton) { onAction?(.splitRight) }
    @objc private func splitDownClicked(_ sender: NSButton) { onAction?(.splitDown) }
    @objc private func zoomClicked(_ sender: NSButton) { onAction?(.toggleZoom) }
    @objc private func closeClicked(_ sender: NSButton) { onAction?(.close) }
}
