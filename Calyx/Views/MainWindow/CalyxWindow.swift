import AppKit

@MainActor
class CalyxWindow: NSWindow {

    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        setupWindow()
    }

    private func setupWindow() {
        title = "Calyx"
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        minSize = NSSize(width: 400, height: 300)
        isReleasedWhenClosed = false

        styleMask.insert(.fullSizeContentView)
        tabbingMode = .disallowed

        isOpaque = false
        backgroundColor = .clear

        let headerToolbar = NSToolbar(identifier: "CalyxWindowHeader")
        headerToolbar.allowsUserCustomization = false
        headerToolbar.allowsDisplayModeCustomization = false
        headerToolbar.autosavesConfiguration = false
        toolbar = headerToolbar
        toolbarStyle = .unifiedCompact
        titlebarSeparatorStyle = .none
    }

    override func toggleToolbarShown(_ sender: Any?) {}

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleToolbarShown(_:)), #selector(runToolbarCustomizationPalette(_:)):
            menuItem.isHidden = true
            return false
        default:
            return super.validateMenuItem(menuItem)
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// Issue #45 (see `NSWindow+CalyxClose.swift`'s header comment for
    /// the full root-cause writeup): routes Cmd+W to whichever of this
    /// window's focused pane/tab/window is the correct close target,
    /// instead of `NSApplication.targetForAction:`'s key-window-chain
    /// resolution silently falling through to a DIFFERENT (main)
    /// window's `CalyxWindowController.closeTab(_:)`. Pure trampoline —
    /// this file owns only window chrome, so the actual decision lives
    /// in `CalyxWindowController.performCloseFocusedTarget(_:)`
    /// (`windowController as? CalyxWindowController`, mirroring
    /// `SurfaceView.isActiveTabSplit`'s identical reverse lookup).
    override func calyxPerformClose(_ sender: Any?) {
        guard let controller = windowController as? CalyxWindowController else {
            super.calyxPerformClose(sender)
            return
        }
        controller.performCloseFocusedTarget(sender)
    }
}
