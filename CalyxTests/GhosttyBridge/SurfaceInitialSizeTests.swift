import AppKit
import GhosttyKit
import QuartzCore
import XCTest
@testable import Calyx

@MainActor
final class SurfaceInitialSizeTests: XCTestCase {

    private let fakeSurface: ghostty_surface_t = UnsafeMutableRawPointer(bitPattern: 0x3000)!
    private let dummyApp: ghostty_app_t = UnsafeMutableRawPointer(bitPattern: 0x4000)!

    private var originalNew: ((ghostty_app_t, UnsafePointer<ghostty_surface_config_s>) -> ghostty_surface_t?)!
    private var originalFree: ((ghostty_surface_t) -> Void)!
    private var originalSetContentScale: ((ghostty_surface_t, Double, Double) -> Void)!
    private var originalSetSize: ((ghostty_surface_t, UInt32, UInt32) -> Void)!
    private var originalSize: ((ghostty_surface_t) -> ghostty_surface_size_s)!
    private var originalSetDisplayID: ((ghostty_surface_t, UInt32) -> Void)!
    private var originalRefresh: ((ghostty_surface_t) -> Void)!

    private var recordedSetSizes: [(width: UInt32, height: UInt32)] = []
    private var refreshCallCount = 0
    private var trackedControllers: [GhosttySurfaceController] = []
    private var openWindows: [NSWindow] = []

    override func setUp() async throws {
        try await super.setUp()
        originalNew = GhosttySurfaceController.surfaceNewFunction
        originalFree = GhosttySurfaceController.surfaceFreeFunction
        originalSetContentScale = GhosttySurfaceController.surfaceSetContentScaleFunction
        originalSetSize = GhosttySurfaceController.surfaceSetSizeFunction
        originalSize = GhosttySurfaceController.surfaceSizeFunction
        originalSetDisplayID = GhosttySurfaceController.surfaceSetDisplayIDFunction
        originalRefresh = GhosttySurfaceController.surfaceRefreshFunction

        recordedSetSizes = []
        refreshCallCount = 0

        GhosttySurfaceController.surfaceNewFunction = { [fakeSurface] _, _ in fakeSurface }
        GhosttySurfaceController.surfaceFreeFunction = { _ in }
        GhosttySurfaceController.surfaceSetContentScaleFunction = { _, _, _ in }
        GhosttySurfaceController.surfaceSetSizeFunction = { [weak self] _, width, height in
            self?.recordedSetSizes.append((width: width, height: height))
        }
        GhosttySurfaceController.surfaceSizeFunction = { _ in
            ghostty_surface_size_s(columns: 80, rows: 24, width_px: 0, height_px: 0, cell_width_px: 0, cell_height_px: 0)
        }
        GhosttySurfaceController.surfaceSetDisplayIDFunction = { _, _ in }
        GhosttySurfaceController.surfaceRefreshFunction = { [weak self] _ in
            self?.refreshCallCount += 1
        }
    }

    override func tearDown() async throws {
        for window in openWindows {
            window.close()
        }
        openWindows = []
        for controller in trackedControllers {
            controller.freeSurface()
        }
        trackedControllers = []

        GhosttySurfaceController.surfaceNewFunction = originalNew
        GhosttySurfaceController.surfaceFreeFunction = originalFree
        GhosttySurfaceController.surfaceSetContentScaleFunction = originalSetContentScale
        GhosttySurfaceController.surfaceSetSizeFunction = originalSetSize
        GhosttySurfaceController.surfaceSizeFunction = originalSize
        GhosttySurfaceController.surfaceSetDisplayIDFunction = originalSetDisplayID
        GhosttySurfaceController.surfaceRefreshFunction = originalRefresh
        try await super.tearDown()
    }

    func test_controllerInit_detachedNonZeroFrame_setsScaledBackingSizeImmediately() throws {
        let view = SurfaceView(frame: NSRect(x: 0, y: 0, width: 580, height: 560))
        var config = ghostty_surface_config_s()
        config.scale_factor = 2.0

        let controller = try XCTUnwrap(GhosttySurfaceController(app: dummyApp, baseConfig: config, view: view))
        trackedControllers.append(controller)

        XCTAssertEqual(recordedSetSizes.count, 1)
        XCTAssertEqual(recordedSetSizes.first?.width, 1160)
        XCTAssertEqual(recordedSetSizes.first?.height, 1120)
    }

    func test_controllerInit_zeroFrame_skipsSurfaceSetSize() throws {
        let view = SurfaceView(frame: .zero)
        var config = ghostty_surface_config_s()
        config.scale_factor = 2.0

        let controller = try XCTUnwrap(GhosttySurfaceController(app: dummyApp, baseConfig: config, view: view))
        trackedControllers.append(controller)

        XCTAssertTrue(recordedSetSizes.isEmpty)
    }

    func test_surfaceView_setFrameSize_whileDetached_doesNotSendHalfSizeResize() throws {
        let view = SurfaceView(frame: NSRect(x: 0, y: 0, width: 580, height: 560))
        var config = ghostty_surface_config_s()
        config.scale_factor = 2.0

        let controller = try XCTUnwrap(GhosttySurfaceController(app: dummyApp, baseConfig: config, view: view))
        trackedControllers.append(controller)
        view.surfaceController = controller
        recordedSetSizes.removeAll()

        view.setFrameSize(NSSize(width: 600, height: 500))

        XCTAssertTrue(recordedSetSizes.isEmpty, "detached view must not call surfaceSetSize with 1x fallback")
    }

    func test_surfaceView_viewDidMoveToWindow_syncsDrawableSizeSurfaceSizeAndInitialRefresh() throws {
        let view = SurfaceView(frame: NSRect(x: 0, y: 0, width: 580, height: 560))
        var config = ghostty_surface_config_s()
        config.scale_factor = 2.0

        let controller = try XCTUnwrap(GhosttySurfaceController(app: dummyApp, baseConfig: config, view: view))
        trackedControllers.append(controller)
        view.surfaceController = controller
        recordedSetSizes.removeAll()

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        openWindows.append(window)

        window.contentView?.addSubview(view)

        let expectedBackingSize = view.convertToBacking(NSRect(origin: .zero, size: view.frame.size)).size
        let metalLayer = try XCTUnwrap(view.layer as? CAMetalLayer)
        XCTAssertEqual(metalLayer.drawableSize, expectedBackingSize)
        XCTAssertFalse(recordedSetSizes.isEmpty)
        XCTAssertTrue(recordedSetSizes.allSatisfy {
            $0.width == UInt32(expectedBackingSize.width) &&
            $0.height == UInt32(expectedBackingSize.height)
        })
        XCTAssertEqual(refreshCallCount, 1)

        // Attaching or re-triggering viewDidMoveToWindow again must not repeat the initial refresh.
        view.removeFromSuperview()
        window.contentView?.addSubview(view)
        XCTAssertEqual(refreshCallCount, 1)
    }

    func test_windowController_expectedSingleTerminalSize_accountsForSidebarAndLayout() throws {
        let registry = SurfaceRegistry()
        let leafID = UUID()
        registry._testInsert(view: SurfaceView(frame: .zero), id: leafID)
        let tab = Tab(title: "Test", splitTree: SplitTree(leafID: leafID), registry: registry)
        let group = TabGroup(name: "Group 1", tabs: [tab], activeTabID: tab.id)
        let session = WindowSession(groups: [group], activeGroupID: group.id)

        let window = CalyxWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        let wc = CalyxWindowController(window: window, windowSession: session, restoring: true)
        openWindows.append(window)
        window.layoutIfNeeded()

        let expectedSize = try XCTUnwrap(wc.expectedSingleTerminalSize())
        XCTAssertGreaterThan(expectedSize.width, 0)
        XCTAssertGreaterThan(expectedSize.height, 0)
        XCTAssertLessThan(
            expectedSize.width,
            800 - session.sidebarWidth + 1,
            "single terminal width must exclude the visible sidebar"
        )
    }
}
