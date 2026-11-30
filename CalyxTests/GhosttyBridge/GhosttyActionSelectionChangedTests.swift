import Testing
import GhosttyKit
@testable import Calyx

@MainActor
@Suite("GhosttyAction SELECTION_CHANGED")
struct GhosttyActionSelectionChangedTests {
    private let dummyApp: ghostty_app_t = UnsafeMutableRawPointer(bitPattern: 1)!

    @Test("SELECTION_CHANGED is handled for an app target")
    func appTargetIsHandled() {
        var target = ghostty_target_s()
        target.tag = GHOSTTY_TARGET_APP
        var action = ghostty_action_s()
        action.tag = GHOSTTY_ACTION_SELECTION_CHANGED

        #expect(GhosttyActionRouter.handleAction(app: dummyApp, target: target, action: action))
    }
}
