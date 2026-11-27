import AppKit

@MainActor
final class PaneCardView: NSView {

    let leafID: UUID
    let scrollWrapper: SurfaceScrollView

    var style: PaneLayoutStyle {
        didSet {
            guard oldValue != style else { return }
            applyChrome()
            layoutContents()
        }
    }

    var palette: PaneCardPalette {
        didSet {
            guard oldValue != palette else { return }
            header.palette = palette
            applyChrome()
        }
    }

    var isActive = false {
        didSet { header.showsButtons = isActive }
    }

    var allowsZoom = false {
        didSet { header.allowsZoom = allowsZoom }
    }

    var isZoomed = false {
        didSet { header.isZoomed = isZoomed }
    }

    var title: String {
        get { header.title }
        set { header.title = newValue }
    }

    var onHeaderAction: ((PaneHeaderAction) -> Void)?

    private let header: PaneHeaderView
    private var titleTracker: PaneTitleTracker?

    init(
        leafID: UUID,
        scrollWrapper: SurfaceScrollView,
        style: PaneLayoutStyle = .lines,
        palette: PaneCardPalette = .initial
    ) {
        self.leafID = leafID
        self.scrollWrapper = scrollWrapper
        self.style = style
        self.palette = palette
        self.header = PaneHeaderView(leafID: leafID, palette: palette)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .continuous

        scrollWrapper.autoresizingMask = []
        addSubview(scrollWrapper)
        addSubview(header)

        header.onAction = { [weak self] action in
            self?.onHeaderAction?(action)
        }
        header.onBackgroundClick = { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.scrollWrapper.surfaceView)
        }

        applyChrome()
        layoutContents()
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

    func track(_ tracker: PaneTitleTracker) {
        titleTracker = tracker
        title = tracker.displayTitle
        tracker.onChange = { [weak self] newTitle in
            self?.title = newTitle
        }
    }

    private func applyChrome() {
        guard let layer else { return }
        switch style {
        case .lines:
            layer.cornerRadius = 0
            layer.masksToBounds = false
            layer.borderWidth = 0
            layer.backgroundColor = nil
        case .cards:
            layer.cornerRadius = style.cornerRadius
            layer.masksToBounds = true
            layer.borderWidth = 1
            layer.backgroundColor = palette.fill.cgColor
        }
        layer.borderColor = palette.border.cgColor
    }

    private func layoutContents() {
        let interior = PaneLayoutGeometry.cardInterior(size: bounds.size, style: style)
        if let headerFrame = interior.header {
            if header.frame != headerFrame {
                header.frame = headerFrame
            }
            if header.isHidden {
                header.isHidden = false
            }
        } else if !header.isHidden {
            header.isHidden = true
        }
        if scrollWrapper.frame != interior.terminal {
            scrollWrapper.frame = interior.terminal
        }
    }
}
