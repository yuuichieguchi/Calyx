import XCTest
import AppKit
import GhosttyKit
@testable import Calyx

@MainActor
final class SurfaceFreeOnDeallocTests: XCTestCase {

    private let fakeSurface: ghostty_surface_t = UnsafeMutableRawPointer(bitPattern: 0x1000)!
    private var freedSurfaces: [ghostty_surface_t] = []
    private var originalFree: ((ghostty_surface_t) -> Void)!

    override func setUp() {
        super.setUp()
        freedSurfaces = []
        originalFree = GhosttySurfaceController.surfaceFreeFunction
        GhosttySurfaceController.surfaceFreeFunction = { [unowned self] surface in
            self.freedSurfaces.append(surface)
        }
    }

    override func tearDown() {
        GhosttySurfaceController.surfaceFreeFunction = originalFree
        super.tearDown()
    }

    private func makeViewWithController() -> (SurfaceView, GhosttySurfaceController) {
        let view = SurfaceView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let controller = GhosttySurfaceController(surfaceForTesting: fakeSurface, view: view)
        view.surfaceController = controller
        return (view, controller)
    }

    func test_viewDealloc_whileControllerHeldElsewhere_freesSurfaceSynchronouslyOnce() {
        var registryHeldController: GhosttySurfaceController?
        weak var weakView: SurfaceView?
        autoreleasepool {
            let (view, controller) = makeViewWithController()
            registryHeldController = controller
            weakView = view
        }

        XCTAssertNil(weakView)
        XCTAssertEqual(freedSurfaces, [fakeSurface])
        XCTAssertNil(registryHeldController?.surface)
        XCTAssertNotNil(registryHeldController)

        registryHeldController = nil
        XCTAssertEqual(freedSurfaces, [fakeSurface])
    }

    func test_viewDealloc_withControllerSolelyOwned_freesExactlyOnce() {
        weak var weakView: SurfaceView?
        weak var weakController: GhosttySurfaceController?
        autoreleasepool {
            let (view, controller) = makeViewWithController()
            weakView = view
            weakController = controller
        }

        XCTAssertNil(weakView)
        XCTAssertNil(weakController)
        XCTAssertEqual(freedSurfaces, [fakeSurface])
    }

    func test_freeSurface_calledTwice_freesOnce() {
        let (view, controller) = makeViewWithController()

        controller.freeSurface()
        controller.freeSurface()

        XCTAssertEqual(freedSurfaces, [fakeSurface])
        XCTAssertNil(controller.surface)
        withExtendedLifetime(view) {}
    }

    func test_controllerDealloc_withoutView_freesSynchronouslyOnce() {
        let view = SurfaceView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        weak var weakController: GhosttySurfaceController?
        autoreleasepool {
            let controller = GhosttySurfaceController(surfaceForTesting: fakeSurface, view: view)
            weakController = controller
        }

        XCTAssertNil(weakController)
        XCTAssertEqual(freedSurfaces, [fakeSurface])
        withExtendedLifetime(view) {}
    }
}
