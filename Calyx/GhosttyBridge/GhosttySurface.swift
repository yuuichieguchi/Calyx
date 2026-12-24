// GhosttySurface.swift
// Calyx
//
// Wraps ghostty_surface_t lifecycle. One instance per terminal pane.

@preconcurrency import AppKit
import GhosttyKit
import os

private let logger = Logger(subsystem: "com.calyx.terminal", category: "GhosttySurface")

// MARK: - SearchQuerySender Protocol

@MainActor
protocol SearchQuerySender: AnyObject {
    @discardableResult func performSearch(query: String) -> Bool
    @discardableResult func performAction(_ action: String) -> Bool
}

// MARK: - GhosttySurfaceController

@MainActor
final class GhosttySurfaceController: Identifiable, GhosttyColorSchemeReceiving {

    /// Scrollbar state sent from ghostty core.
    struct ScrollbarState {
        let total: UInt64
        let offset: UInt64
        let len: UInt64
    }

    #if DEBUG
    static var surfaceNewFunction: (ghostty_app_t, UnsafePointer<ghostty_surface_config_s>) -> ghostty_surface_t? = { app, config in
        GhosttyFFI.surfaceNew(app, config: config)
    }
    #else
    static let surfaceNewFunction: (ghostty_app_t, UnsafePointer<ghostty_surface_config_s>) -> ghostty_surface_t? = { app, config in
        GhosttyFFI.surfaceNew(app, config: config)
    }
    #endif

    #if DEBUG
    static var surfaceFreeFunction: (ghostty_surface_t) -> Void = GhosttyFFI.surfaceFree
    #else
    static let surfaceFreeFunction: (ghostty_surface_t) -> Void = GhosttyFFI.surfaceFree
    #endif

    #if DEBUG
    static var surfaceSetFocusFunction: (ghostty_surface_t, Bool) -> Void = { GhosttyFFI.surfaceSetFocus($0, focused: $1) }
    static var surfaceRefreshFunction: (ghostty_surface_t) -> Void = GhosttyFFI.surfaceRefresh
    static var surfaceSetContentScaleFunction: (ghostty_surface_t, Double, Double) -> Void = { GhosttyFFI.surfaceSetContentScale($0, xScale: $1, yScale: $2) }
    static var surfaceSetSizeFunction: (ghostty_surface_t, UInt32, UInt32) -> Void = { GhosttyFFI.surfaceSetSize($0, width: $1, height: $2) }
    static var surfaceSizeFunction: (ghostty_surface_t) -> ghostty_surface_size_s = GhosttyFFI.surfaceSize
    static var surfaceSetDisplayIDFunction: (ghostty_surface_t, UInt32) -> Void = { GhosttyFFI.surfaceSetDisplayID($0, displayID: $1) }
    static var surfaceKeyFunction: (ghostty_surface_t, ghostty_input_key_s) -> Bool = { GhosttyFFI.surfaceKey($0, event: $1) }
    static var surfaceKeyTranslationModsFunction: (ghostty_surface_t, ghostty_input_mods_e) -> ghostty_input_mods_e = { GhosttyFFI.surfaceKeyTranslationMods($0, mods: $1) }
    static var surfacePreeditFunction: (ghostty_surface_t, UnsafePointer<CChar>?, UInt) -> Void = { GhosttyFFI.surfacePreedit($0, text: $1, len: $2) }
    #else
    static let surfaceSetFocusFunction: (ghostty_surface_t, Bool) -> Void = { GhosttyFFI.surfaceSetFocus($0, focused: $1) }
    static let surfaceRefreshFunction: (ghostty_surface_t) -> Void = GhosttyFFI.surfaceRefresh
    static let surfaceSetContentScaleFunction: (ghostty_surface_t, Double, Double) -> Void = { GhosttyFFI.surfaceSetContentScale($0, xScale: $1, yScale: $2) }
    static let surfaceSetSizeFunction: (ghostty_surface_t, UInt32, UInt32) -> Void = { GhosttyFFI.surfaceSetSize($0, width: $1, height: $2) }
    static let surfaceSizeFunction: (ghostty_surface_t) -> ghostty_surface_size_s = GhosttyFFI.surfaceSize
    static let surfaceSetDisplayIDFunction: (ghostty_surface_t, UInt32) -> Void = { GhosttyFFI.surfaceSetDisplayID($0, displayID: $1) }
    static let surfaceKeyFunction: (ghostty_surface_t, ghostty_input_key_s) -> Bool = { GhosttyFFI.surfaceKey($0, event: $1) }
    static let surfaceKeyTranslationModsFunction: (ghostty_surface_t, ghostty_input_mods_e) -> ghostty_input_mods_e = { GhosttyFFI.surfaceKeyTranslationMods($0, mods: $1) }
    static let surfacePreeditFunction: (ghostty_surface_t, UnsafePointer<CChar>?, UInt) -> Void = { GhosttyFFI.surfacePreedit($0, text: $1, len: $2) }
    #endif

    /// Unique identifier for this surface.
    let id = UUID()

    /// The underlying ghostty surface handle.
    nonisolated(unsafe) private(set) var surface: ghostty_surface_t? = nil

    /// Weak reference back to the hosting view.
    weak let surfaceView: SurfaceView?

    /// The current cell size (updated via CELL_SIZE action).
    var cellSize: NSSize = .zero

    /// Latest scrollbar state from ghostty core.
    var scrollbar: ScrollbarState?

    /// The current surface size information.
    var surfaceSize: ghostty_surface_size_s? = nil

    /// Whether the surface needs confirmation before closing.
    var needsConfirmQuit: Bool {
        guard let surface else { return false }
        return GhosttyFFI.surfaceNeedsConfirmQuit(surface)
    }

    /// Whether the process in this surface has exited.
    var processExited: Bool {
        guard let surface else { return true }
        return GhosttyFFI.surfaceProcessExited(surface)
    }

    // MARK: - Initialization

    /// Create a new surface controller.
    /// - Parameters:
    ///   - app: The ghostty app handle.
    ///   - baseConfig: The surface configuration struct.
    ///   - view: The NSView that will host this surface.
    init?(app: ghostty_app_t, baseConfig: ghostty_surface_config_s, view: SurfaceView) {
        self.surfaceView = view

        // Create the surface configuration, setting up the platform fields.
        var config = baseConfig
        config.platform_tag = GHOSTTY_PLATFORM_MACOS
        config.platform.macos = ghostty_platform_macos_s(
            nsview: Unmanaged.passUnretained(view).toOpaque()
        )
        config.userdata = Unmanaged.passUnretained(view).toOpaque()

        if config.scale_factor <= 0 {
            config.scale_factor = 1.0
            logger.warning("scale_factor not set by caller, using fallback 1.0")
        }

        ShellIntegrationActivation.syncFolderForNewPane()

        // Inject CALYX_SURFACE_ID so the calyx-agent-hook script (installed
        // by ClaudeHooksConfigManager) can report this pane's Claude Code
        // lifecycle events back to the Agents sidebar, and
        // CALYX_ENDPOINT_FILE so every generated hook/plugin/shell-
        // integration script (AgentHookScript, ApprovalHookScript,
        // OpenCodePluginManager, PiExtensionManager,
        // ShellIntegrationInstaller) reads the exact agent-endpoint.json
        // this process wrote, rather than a `$HOME`-derived literal --
        // this pane's shell starts via `login -flp <system-username>`,
        // which resets `$HOME` to the real system user regardless of
        // CalyxPathRoot.testRoot, so a scoped launch (unit-test host,
        // `--calyx-path-root=`) would otherwise disagree with every
        // script it spawns about where that file lives.
        // `ghostty_surface_new` copies env_vars into its own arena during
        // the call (apprt/embedded.zig's dupeZ), so the C strings built
        // below only need to stay alive for the duration of that call —
        // the nested `withCString`/`withUnsafeMutableBufferPointer`
        // closures provide exactly that. Any env_vars already on
        // `baseConfig` are preserved, with CALYX_SURFACE_ID and
        // CALYX_ENDPOINT_FILE prepended, followed by
        // CALYX_SECURE_INPUT_SOCKET when SecureInputChannel is listening
        // (lets `calyx-session attach` report password prompts that the
        // raw outer pty hides from ghostty's termios detection).
        var existingEnvKeys: [String] = []
        var existingEnvValues: [String] = []
        if baseConfig.env_var_count > 0, let vars = baseConfig.env_vars {
            for i in 0..<baseConfig.env_var_count {
                let envVar = vars[i]
                guard let key = String(cString: envVar.key, encoding: .utf8),
                      let value = String(cString: envVar.value, encoding: .utf8) else { continue }
                existingEnvKeys.append(key)
                existingEnvValues.append(value)
            }
        }
        var calyxEnvKeys = ["CALYX_SURFACE_ID", "CALYX_ENDPOINT_FILE"]
        var calyxEnvValues = [id.uuidString, AgentEndpointFile.path]
        if let secureInputSocket = SecureInputChannel.shared.ensureStarted() {
            calyxEnvKeys.append("CALYX_SECURE_INPUT_SOCKET")
            calyxEnvValues.append(secureInputSocket)
        }
        let envKeys = calyxEnvKeys + existingEnvKeys
        let envValues = calyxEnvValues + existingEnvValues

        let newSurface: ghostty_surface_t? = envKeys.withCStrings { keyPointers in
            envValues.withCStrings { valuePointers in
                var envVars = zip(keyPointers, valuePointers).map { ghostty_env_var_s(key: $0, value: $1) }
                return envVars.withUnsafeMutableBufferPointer { buffer -> ghostty_surface_t? in
                    config.env_vars = buffer.baseAddress
                    config.env_var_count = buffer.count
                    return Self.surfaceNewFunction(app, &config)
                }
            }
        }

        // Create the surface.
        guard let newSurface else {
            logger.error("ghostty_surface_new failed")
            return nil
        }
        self.surface = newSurface
        view.ghosttyHorizontalPadding = GhosttyAppController.shared.configManager.ghosttyHorizontalPadding

        // Set the display ID if we have a window on a screen.
        if let screen = view.window?.screen {
            Self.surfaceSetDisplayIDFunction(newSurface, screen.displayID ?? 0)
        }

        Self.surfaceSetContentScaleFunction(newSurface, config.scale_factor, config.scale_factor)

        // Set initial size from the view's frame (in backing pixels).
        // When detached from a window, convertToBacking(_:) falls back to 1x;
        // scale by config.scale_factor so Retina panes don't start at half size.
        // Skip if frame is zero — layout will provide the real size later.
        let backingSize: NSSize
        if view.window != nil {
            backingSize = view.convertToBacking(view.frame).size
        } else {
            let scale = CGFloat(config.scale_factor)
            backingSize = NSSize(
                width: view.frame.width * scale,
                height: view.frame.height * scale
            )
        }
        if backingSize.width.isFinite, backingSize.height.isFinite,
           backingSize.width > 0, backingSize.height > 0 {
            Self.surfaceSetSizeFunction(
                newSurface,
                UInt32(backingSize.width),
                UInt32(backingSize.height)
            )
        }

        logger.info("Surface created: \(self.id)")
    }

    #if DEBUG
    init(surfaceForTesting surface: ghostty_surface_t, view: SurfaceView) {
        self.surfaceView = view
        self.surface = surface
    }
    #endif

    var pendingClipboardConfirmation: ClipboardConfirmationToken? {
        didSet {
            let current = pendingClipboardConfirmation
            if let oldValue, oldValue !== current {
                oldValue.resolve(.superseded)
            }
            guard oldValue != nil || current != nil else { return }
            GhosttyClipboard.deliveryScheduler { [weak self] in
                guard let self else { return }
                GhosttyClipboard.presenterLookup(self)?.deliver(current, for: self)
            }
        }
    }

    func freeSurface() {
        guard let surface else { return }
        GhosttyClipboard.presenterLookup(self)?.surfaceWillLeave(self)
        pendingClipboardConfirmation?.resolve(.teardown, using: surface)
        pendingClipboardConfirmation = nil
        Self.surfaceFreeFunction(surface)
        self.surface = nil
    }

    isolated deinit {
        freeSurface()
    }

    // MARK: - Size & Scale

    /// Update the surface size in framebuffer pixels.
    func updateSize(width: UInt32, height: UInt32) {
        guard let surface else { return }
        Self.surfaceSetSizeFunction(surface, width, height)

        // Update cached size metrics.
        self.surfaceSize = Self.surfaceSizeFunction(surface)
    }

    /// Update the content scale factors.
    func setContentScale(_ scale: Double) {
        guard let surface else { return }
        Self.surfaceSetContentScaleFunction(surface, scale, scale)
    }

    /// Set the content scale with independent x/y factors.
    func setContentScale(x xScale: Double, y yScale: Double) {
        guard let surface else { return }
        Self.surfaceSetContentScaleFunction(surface, xScale, yScale)
    }

    // MARK: - Focus & Visibility

    /// Set whether the surface is focused.
    func setFocus(_ focused: Bool) {
        guard let surface else { return }
        Self.surfaceSetFocusFunction(surface, focused)
    }

    /// Set whether the surface is occluded.
    func setOcclusion(_ occluded: Bool) {
        guard let surface else { return }
        GhosttyFFI.surfaceSetOcclusion(surface, occluded: occluded)
    }

    /// Request a redraw for the current surface.
    func refresh() {
        guard let surface else { return }
        Self.surfaceRefreshFunction(surface)
    }

    /// Set the display ID (used for vsync with CVDisplayLink).
    func setDisplayID(_ displayID: UInt32) {
        guard let surface else { return }
        Self.surfaceSetDisplayIDFunction(surface, displayID)
    }

    func setColorScheme(_ scheme: ghostty_color_scheme_e) {
        guard let surface else { return }
        GhosttyFFI.surfaceSetColorScheme(surface, scheme: scheme)
    }

    // MARK: - Close

    /// Request the surface to close.
    func requestClose() {
        guard let surface else { return }
        GhosttyFFI.surfaceRequestClose(surface)
    }

    // MARK: - Input

    /// Send a key event to the surface.
    @discardableResult
    func sendKey(_ event: ghostty_input_key_s) -> Bool {
        guard let surface else { return false }
        return Self.surfaceKeyFunction(surface, event)
    }

    /// Check if a key event matches a surface binding.
    func keyIsBinding(_ event: ghostty_input_key_s) -> Bool {
        guard let surface else { return false }
        return GhosttyFFI.surfaceKeyIsBinding(surface, event: event)
    }

    /// Get the key translation mods for input handling.
    func keyTranslationMods(_ mods: ghostty_input_mods_e) -> ghostty_input_mods_e {
        guard let surface else { return mods }
        return Self.surfaceKeyTranslationModsFunction(surface, mods)
    }

    /// Send composed text to the surface.
    func sendText(_ text: String) {
        guard let surface else { return }
        let len = text.utf8CString.count
        guard len > 0 else { return }
        text.withCString { ptr in
            GhosttyFFI.surfaceText(surface, text: ptr, len: UInt(len - 1))
        }
    }

    /// Send preedit text to the surface.
    func sendPreedit(_ text: String?) {
        guard let surface else { return }
        if let text, !text.isEmpty {
            let len = text.utf8CString.count
            text.withCString { ptr in
                Self.surfacePreeditFunction(surface, ptr, UInt(len - 1))
            }
        } else {
            Self.surfacePreeditFunction(surface, nil, 0)
        }
    }

    /// Send a mouse button event.
    @discardableResult
    func sendMouseButton(state: ghostty_input_mouse_state_e, button: ghostty_input_mouse_button_e, mods: ghostty_input_mods_e) -> Bool {
        guard let surface else { return false }
        return GhosttyFFI.surfaceMouseButton(surface, state: state, button: button, mods: mods)
    }

    /// Send a mouse position event.
    func sendMousePos(x: Double, y: Double, mods: ghostty_input_mods_e) {
        guard let surface else { return }
        GhosttyFFI.surfaceMousePos(surface, x: x, y: y, mods: mods)
    }

    /// Send a mouse scroll event.
    func sendMouseScroll(x: Double, y: Double, mods: ghostty_input_scroll_mods_t) {
        guard let surface else { return }
        GhosttyFFI.surfaceMouseScroll(surface, x: x, y: y, mods: mods)
    }

    /// Send a mouse pressure event.
    func sendMousePressure(stage: UInt32, pressure: Double) {
        guard let surface else { return }
        GhosttyFFI.surfaceMousePressure(surface, stage: stage, pressure: pressure)
    }

    /// Check if the mouse is captured by the terminal.
    var mouseCaptured: Bool {
        guard let surface else { return false }
        return GhosttyFFI.surfaceMouseCaptured(surface)
    }

    // MARK: - Selection / Clipboard

    /// Check if the surface has a selection.
    var hasSelection: Bool {
        guard let surface else { return false }
        return GhosttyFFI.surfaceHasSelection(surface)
    }

    // MARK: - Splits

    /// Split the surface in the given direction.
    func split(_ direction: ghostty_action_split_direction_e) {
        guard let surface else { return }
        GhosttyFFI.surfaceSplit(surface, direction: direction)
    }

    /// Move focus to a different split.
    func splitFocus(_ direction: ghostty_action_goto_split_e) {
        guard let surface else { return }
        GhosttyFFI.surfaceSplitFocus(surface, direction: direction)
    }

    /// Resize a split.
    func splitResize(_ direction: ghostty_action_resize_split_direction_e, amount: UInt16) {
        guard let surface else { return }
        GhosttyFFI.surfaceSplitResize(surface, direction: direction, amount: amount)
    }

    /// Equalize all splits.
    func splitEqualize() {
        guard let surface else { return }
        GhosttyFFI.surfaceSplitEqualize(surface)
    }

    // MARK: - Actions

    /// Perform a keybinding action by string.
    @discardableResult
    func performAction(_ action: String) -> Bool {
        guard let surface else { return false }
        let len = action.utf8CString.count
        guard len > 0 else { return false }
        return action.withCString { ptr in
            GhosttyFFI.surfaceBindingAction(surface, action: ptr, len: UInt(len - 1))
        }
    }

    // MARK: - Search

    /// Sanitize a search query by stripping control characters (< 0x20).
    static func sanitizeSearchQuery(_ query: String) -> String {
        String(query.unicodeScalars.filter { $0.value >= 0x20 })
    }

    /// Send a search query safely. Strips control characters, logs failures.
    @discardableResult
    func performSearch(query: String) -> Bool {
        let sanitized = Self.sanitizeSearchQuery(query)
        let ok = performAction("search:" + sanitized)
        if !ok { logger.warning("performSearch failed for query") }
        return ok
    }

    // MARK: - IME

    /// Get the IME candidate window position.
    func imePoint() -> (x: Double, y: Double, width: Double, height: Double) {
        guard let surface else { return (0, 0, 0, 0) }
        var x: Double = 0
        var y: Double = 0
        var width: Double = 0
        var height: Double = 0
        GhosttyFFI.surfaceIMEPoint(surface, x: &x, y: &y, width: &width, height: &height)
        return (x, y, width, height)
    }

    // MARK: - Config Update

    /// Update this surface's configuration.
    func updateConfig(_ config: ghostty_config_t) {
        guard let surface else { return }
        GhosttyFFI.surfaceUpdateConfig(surface, config: config)
    }

    /// Get the inherited surface configuration (for creating splits/tabs).
    func inheritedConfig() -> ghostty_surface_config_s? {
        guard let surface else { return nil }
        return GhosttyFFI.surfaceInheritedConfig(surface)
    }
}

// MARK: - SearchQuerySender Conformance

extension GhosttySurfaceController: SearchQuerySender {}

// MARK: - Array<String> C String Helper

private extension Array where Element == String {
    /// Provides a valid `UnsafePointer<Int8>?` for every element,
    /// simultaneously, for the duration of `body`. Ghostty's own macOS
    /// target has an equivalent (`Array<String>.withCStrings` in
    /// `Array+Extension.swift`), but that lives in a separate Xcode
    /// project/target and isn't reusable from Calyx.
    ///
    /// `pointers` is preallocated and written into by index rather than
    /// grown with `accumulated + [cString]` on each recursive step: array
    /// concatenation copies the whole accumulated array every time, which
    /// makes that shape of recursion O(n²) in element count. Writing by
    /// index keeps each step O(1), for O(n) overall.
    func withCStrings<T>(_ body: ([UnsafePointer<Int8>?]) throws -> T) rethrows -> T {
        var pointers = [UnsafePointer<Int8>?](repeating: nil, count: count)
        func step(_ index: Int) throws -> T {
            guard index < count else { return try body(pointers) }
            return try self[index].withCString { cString in
                pointers[index] = cString
                return try step(index + 1)
            }
        }
        return try step(0)
    }
}

// MARK: - NSScreen Extension

extension NSScreen {
    /// The CGDirectDisplayID for this screen.
    var displayID: UInt32? {
        guard let id = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return id.uint32Value
    }
}
