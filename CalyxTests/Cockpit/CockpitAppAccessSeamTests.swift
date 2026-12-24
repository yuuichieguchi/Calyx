//
//  CockpitAppAccessSeamTests.swift
//  CalyxTests
//
//  Covers the CalyxWindowController seams Cockpit's
//  LiveCockpitAppAccess (Calyx/Features/Cockpit/CockpitAppAccess.swift)
//  will call: performSplit(surfaceID:direction:app:) (extracted from
//  handleNewSplitNotification) and
//  CalyxWindowController.normalizedCwdOverride(_:) (factored out of
//  createNewTab's inline spawnCwd expression, backing its future
//  spawnCwdOverride parameter). LiveCockpitAppAccess itself is mostly
//  untested here -- see CockpitAppAccess.swift's header for why -- with
//  one exception: `LiveCockpitAppAccessCurrentWindowTests` (bottom of
//  this file) DOES drive `LiveCockpitAppAccess.availablePaletteCommands()`
//  directly, because it resolves through `AppDelegate.currentWindowController`,
//  not a live `isKeyWindow` lookup, so no real, shown window is needed at all -- only
//  `NSApp.delegate` swapped to a real `AppDelegate()` and a controller
//  designated via `currentWindowTracker.didBecomeKey(_:)`.
//
//  DEVIATIONS FROM THE ORIGINAL SPEC (forced by this test host's
//  existing constraints, already documented in
//  CalyxWindowControllerCreateManagedSurfaceRemoteHostTests'/
//  AppDelegateSpawnRemoteSessionTabWindowLookupTests' own headers --
//  not new discoveries):
//  - performSplit takes an explicit `app: ghostty_app_t` parameter
//    (like createManagedSurface itself does) rather than resolving
//    GhosttyAppController.shared.app internally -- that global is nil
//    in this test host, so an internally-resolving performSplit could
//    never be driven by a unit test even once correctly implemented.
//
//  Issue #43 fix (round, item 4): `resolveNewTabSpawnCwd(override:)`
//  became `static func normalizedCwdOverride(_ override: String?) ->
//  String?` -- it no longer reads `activeTab?.pwd` at all (that
//  fallback moved to the caller's own `sessionFallbackCwd` argument,
//  see `createManagedSurface`'s doc comment), so it is now a pure,
//  static, directly-testable helper with nothing left to fake an active
//  tab for. This supersedes the deviation this section used to
//  document: this file used to route around `createNewTab`'s own `guard
//  let app = GhosttyAppController.shared.app ... else { return }` (nil
//  in this test host) by testing `resolveNewTabSpawnCwd` in isolation
//  instead of driving `createNewTab` end-to-end -- Stage B's
//  `performCreateNewTab(app:...)` seam falsified the premise that
//  `createNewTab` can't be driven end-to-end at all (it takes `app`
//  directly, sidestepping that same guard); `CockpitTabCreateCwdWiringTests`
//  now drives the full override-to-spawned-shell path through it. This
//  file keeps `normalizedCwdOverride(_:)`'s own unit tests only because
//  it remains a distinct, independently-testable pure function, not
//  because `createNewTab` remains undrivable.
//
//  Coverage:
//  - performSplit(direction: .horizontal) inserts a new split node
//    under the source leaf and returns the newly created surface's id
//    (via the existing _createManagedSurfaceHookForTesting hook); an
//    unknown surfaceID (not a leaf in the active tab's current
//    splitTree) returns nil and leaves the tree untouched -- folded
//    into this same test rather than standalone, since a stub that
//    always returns nil coincidentally already satisfies that exact
//    case on its own, so a standalone test for it alone could never be
//    forced to fail here
//  - performSplit(direction: .vertical) does the same shape with a
//    vertical split
//  - CalyxWindowController.normalizedCwdOverride(_:): a non-nil,
//    non-blank override returns the trimmed-and-tilde-expanded path;
//    `nil`, an empty string, a whitespace-only string, and a
//    newline-only string all return `nil` -- NOT the active tab's own pwd any more,
//    since this helper is `static` and reads no instance state. The
//    pre-fix "with no override, the active tab's own pwd must still be
//    used" pin no longer lives here: it moved to
//    `CockpitTabCreateCwdWiringTests` (cases b and e), which drives the
//    actual fallback (`sessionFallbackCwd`/`livePaneCwd`) at the
//    `createManagedSurface` level instead.
//  - cockpitExecutePaletteCommand(id:): an unavailable
//    command is found but not executed (handler never called); an
//    available command is executed and its handler called exactly
//    once; an unknown id returns nil
//  - cockpitSendCommand/cockpitSendKeys:
//    both agree with ownsSplitLeaf on tab resolution -- a split-tree
//    leaf with no registry entry and a genuinely-foreign id both
//    return false without crashing
//  - LiveCockpitAppAccess.availablePaletteCommands(): it resolves
//    `designatedWindowController(_:)` through
//    `AppDelegate.currentWindowController`, so this IS drivable from
//    this test host, unlike this file's own header note above
//    about `LiveCockpitAppAccess` in general -- `NSApp.delegate` is
//    swapped to a real `AppDelegate()` (mirrors
//    `SessionCommandPaletteRecoverPreviousSessionTests.withAppDelegate`'s
//    own established convention for driving a real `AppDelegate` from
//    this test host), with a controller inserted via
//    `_testInsertWindowController` and designated current via
//    `currentWindowTracker.didBecomeKey(_:)` alone -- never shown, so
//    its own `window?.isKeyWindow` stays false the entire time.
//

import XCTest
import AppKit
import GhosttyKit
@testable import Calyx

@MainActor
final class CockpitAppAccessSeamTests: XCTestCase {

    /// Never dereferenced: `_createManagedSurfaceHookForTesting`
    /// intercepts every call this test drives through
    /// `createManagedSurface`/`performSplit` before the real ghostty FFI
    /// call that would otherwise use this value -- mirrors
    /// `CalyxWindowControllerCreateManagedSurfaceRemoteHostTests`'s
    /// identical `dummyApp`.
    private let dummyApp: ghostty_app_t = UnsafeMutableRawPointer(bitPattern: 1)!

    private func makeController() -> (controller: CalyxWindowController, tab: Tab) {
        let window = CalyxWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        let tab = Tab(title: "Shell")
        let group = TabGroup(name: "Default", tabs: [tab], activeTabID: tab.id)
        let session = WindowSession(groups: [group], activeGroupID: group.id)
        let controller = CalyxWindowController(window: window, windowSession: session, restoring: true)
        return (controller, tab)
    }

    // MARK: - performSplit

    func test_performSplit_right_insertsHorizontalAtSourceLeaf_returnsNewUUID() {
        let (controller, tab) = makeController()
        let sourceSurfaceID = UUID()
        tab.splitTree = SplitTree(leafID: sourceSurfaceID)
        let newSurfaceID = UUID()
        controller._createManagedSurfaceHookForTesting = { newSurfaceID }

        let result = controller.performSplit(surfaceID: sourceSurfaceID, direction: .horizontal, app: dummyApp)

        XCTAssertEqual(result, newSurfaceID as UUID?, "performSplit must return the newly created surface's id")

        if case .split(let data) = tab.splitTree.root {
            XCTAssertEqual(data.direction, .horizontal)
            let leafIDs = Set([data.first.leafID, data.second.leafID].compactMap { $0 })
            XCTAssertEqual(leafIDs, Set([sourceSurfaceID, newSurfaceID]))
        } else {
            XCTFail("performSplit must insert a new split node under the source leaf")
        }

        // An unknown surface id must return nil and leave the tree
        // untouched -- folded in here rather than a standalone test, see
        // this file's header for why.
        let treeBeforeUnknown = tab.splitTree
        let unknownResult = controller.performSplit(surfaceID: UUID(), direction: .horizontal, app: dummyApp)
        XCTAssertNil(unknownResult)
        XCTAssertEqual(tab.splitTree, treeBeforeUnknown)
    }

    func test_performSplit_down_insertsVertical() {
        let (controller, tab) = makeController()
        let sourceSurfaceID = UUID()
        tab.splitTree = SplitTree(leafID: sourceSurfaceID)
        let newSurfaceID = UUID()
        controller._createManagedSurfaceHookForTesting = { newSurfaceID }

        let result = controller.performSplit(surfaceID: sourceSurfaceID, direction: .vertical, app: dummyApp)

        XCTAssertEqual(result, newSurfaceID as UUID?)

        if case .split(let data) = tab.splitTree.root {
            XCTAssertEqual(data.direction, .vertical)
        } else {
            XCTFail("performSplit must insert a new split node under the source leaf")
        }
    }

    // MARK: - normalizedCwdOverride

    func test_normalizedCwdOverride_nonBlankReturnsNormalizedPath_blankOrNilReturnsNil() {
        XCTAssertNil(CalyxWindowController.normalizedCwdOverride(nil),
                     "regression pin: with no override, this must return nil -- the active tab's own pwd " +
                     "fallback moved to the caller's own sessionFallbackCwd argument (see " +
                     "CockpitTabCreateCwdWiringTests cases b and e)")

        XCTAssertEqual(CalyxWindowController.normalizedCwdOverride("/Users/dev/custom-cwd"), "/Users/dev/custom-cwd",
                       "an explicit Cockpit-supplied cwd override must be returned unchanged")

        // An empty or whitespace-only override must fall
        // back to nil exactly like a nil override -- an MCP caller
        // passing "" almost certainly means "no override", not "spawn
        // at the empty path".
        XCTAssertNil(CalyxWindowController.normalizedCwdOverride(""),
                     "an empty-string override must be treated the same as no override")
        XCTAssertNil(CalyxWindowController.normalizedCwdOverride("   "),
                     "a whitespace-only override must be treated the same as no override")

        // .whitespaces alone doesn't cover newlines
        // -- a newline-only override must ALSO fall back, and a
        // leading/trailing-whitespace-or-newline override (plausible
        // from an agent-constructed payload built from raw shell
        // output, e.g. `$(pwd)`) must be trimmed before use, not passed
        // through raw.
        XCTAssertNil(CalyxWindowController.normalizedCwdOverride("\n"),
                     "a newline-only override must be treated the same as no override")
        XCTAssertEqual(CalyxWindowController.normalizedCwdOverride("  /tmp \n"), "/tmp",
                       "a trailing/leading-whitespace-or-newline override must be trimmed before use")
    }

    // MARK: - cockpitSendCommand / cockpitSendKeys

    /// `cockpitSendCommand`/`cockpitSendKeys`
    /// must resolve their tab the SAME way `ownsSplitLeaf`/`performSplit`
    /// do (split-tree leaf membership), not the registry-based
    /// `findTab(surfaceID:)` -- otherwise `LiveCockpitAppAccess
    /// .paneExists`/`listPanes` (leaf-based) can report a pane that
    /// `sendCommand`/`sendKeys` then rejects for the same id. This test
    /// host cannot construct a live `GhosttySurfaceController` (see this
    /// file's own header / `SurfaceLocator.swift`'s), so the actual send
    /// can't be observed directly; instead this pins that `ownsSplitLeaf`
    /// (the F3-unified check) and both send seams agree on tab
    /// resolution: a leaf with no registry entry is reached (fails only
    /// at controller resolution, returns false, does not crash) exactly
    /// like a genuinely-foreign id is (fails at tab resolution, also
    /// returns false) -- the fix itself (`findTab(bySplitLeaf:)`
    /// replacing `findTab(surfaceID:)`) is verified by reading the diff.
    func test_cockpitSendCommand_and_cockpitSendKeys_agreeWithOwnsSplitLeaf() {
        let (controller, tab) = makeController()
        let sourceSurfaceID = UUID()
        tab.splitTree = SplitTree(leafID: sourceSurfaceID) // leaf present, NO registry entry

        XCTAssertTrue(controller.ownsSplitLeaf(sourceSurfaceID),
                      "precondition: the leaf is reachable via the F3-unified split-tree membership check")
        XCTAssertFalse(controller.cockpitSendCommand(surfaceID: sourceSurfaceID, command: "ls", doubleReturn: false),
                       "no live registry controller for this leaf -- must return false, not crash")
        XCTAssertFalse(controller.cockpitSendKeys(surfaceID: sourceSurfaceID, text: "ls"),
                       "no live registry controller for this leaf -- must return false, not crash")

        let foreignID = UUID()
        XCTAssertFalse(controller.ownsSplitLeaf(foreignID), "precondition: not a leaf in any tab this window owns")
        XCTAssertFalse(controller.cockpitSendCommand(surfaceID: foreignID, command: "ls", doubleReturn: false))
        XCTAssertFalse(controller.cockpitSendKeys(surfaceID: foreignID, text: "ls"))
    }

    // MARK: - cockpitExecutePaletteCommand

    /// An MCP caller can name any command id directly,
    /// with no upstream filter like `CommandPaletteView`'s own
    /// `search(query:)` (which excludes unavailable commands before the
    /// user could ever select one) -- this seam must gate on
    /// `isAvailable()` itself and never run an unavailable command's
    /// handler (crash risk from unmet preconditions).
    func test_cockpitExecutePaletteCommand_unavailableCommand_notExecuted_returnsExecutedFalse() {
        let (controller, _) = makeController()
        var handlerCallCount = 0
        controller.commandRegistry.register(PaletteCommand(
            id: "test.unavailable",
            title: "Unavailable Test Command",
            isAvailable: { false },
            handler: { handlerCallCount += 1 }
        ))

        let result = controller.cockpitExecutePaletteCommand(id: "test.unavailable")

        XCTAssertEqual(result?.command.id, "test.unavailable")
        XCTAssertEqual(result?.executed, false, "an unavailable command must report executed == false")
        XCTAssertEqual(handlerCallCount, 0, "an unavailable command's handler must never be called")
    }

    func test_cockpitExecutePaletteCommand_availableCommand_executed_returnsExecutedTrue() {
        let (controller, _) = makeController()
        var handlerCallCount = 0
        controller.commandRegistry.register(PaletteCommand(
            id: "test.available",
            title: "Available Test Command",
            isAvailable: { true },
            handler: { handlerCallCount += 1 }
        ))

        let result = controller.cockpitExecutePaletteCommand(id: "test.available")

        XCTAssertEqual(result?.command.id, "test.available")
        XCTAssertEqual(result?.executed, true)
        XCTAssertEqual(handlerCallCount, 1, "an available command's handler must be called exactly once")
    }

    func test_cockpitExecutePaletteCommand_unknownID_returnsNil() {
        let (controller, _) = makeController()

        XCTAssertNil(controller.cockpitExecutePaletteCommand(id: "test.doesNotExist"))
    }

    // MARK: - cockpitMoveTab

    private func makeMultiGroupController() -> (
        controller: CalyxWindowController,
        session: WindowSession,
        groupA: TabGroup,
        groupB: TabGroup,
        tabA0: Tab,
        tabA1: Tab,
        tabB0: Tab,
        leafA0First: UUID,
        leafA0Second: UUID,
        leafA1: UUID,
        leafB0: UUID
    ) {
        let window = CalyxWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        let leafA0First = UUID()
        let leafA0Second = UUID()
        let leafA1 = UUID()
        let leafB0 = UUID()

        let tabA0 = Tab(title: "A0")
        tabA0.splitTree = SplitTree(root: .split(SplitData(
            direction: .horizontal,
            ratio: 0.5,
            first: .leaf(id: leafA0First),
            second: .leaf(id: leafA0Second)
        )), focusedLeafID: leafA0First)
        let tabA1 = Tab(title: "A1")
        tabA1.splitTree = SplitTree(leafID: leafA1)
        let tabB0 = Tab(title: "B0")
        tabB0.splitTree = SplitTree(leafID: leafB0)

        let groupA = TabGroup(name: "Alpha", tabs: [tabA0, tabA1], activeTabID: tabA0.id)
        let groupB = TabGroup(name: "Beta", tabs: [tabB0], activeTabID: tabB0.id)
        let session = WindowSession(groups: [groupA, groupB], activeGroupID: groupA.id)
        let controller = CalyxWindowController(window: window, windowSession: session, restoring: true)
        return (controller, session, groupA, groupB, tabA0, tabA1, tabB0, leafA0First, leafA0Second, leafA1, leafB0)
    }

    func test_cockpitMoveTab_nonDisplayedTab_toExistingGroup_appendsAndPreservesFocus() throws {
        let f = makeMultiGroupController()
        let before = f.controller._activateCurrentTabCountForTesting

        let result = try f.controller.cockpitMoveTab(
            target: .tabID(f.tabA1.id),
            toGroupNamed: "Beta",
            createIfMissing: false
        )

        XCTAssertEqual(result, CockpitMovedTab(
            tabID: f.tabA1.id,
            fromGroupName: "Alpha",
            groupName: "Beta",
            moved: true,
            createdGroup: false
        ))
        XCTAssertEqual(f.groupA.tabs.map(\.id), [f.tabA0.id])
        XCTAssertEqual(f.groupB.tabs.map(\.id), [f.tabB0.id, f.tabA1.id])
        XCTAssertEqual(f.session.activeGroupID, f.groupA.id)
        XCTAssertEqual(f.groupA.activeTabID, f.tabA0.id)
        XCTAssertEqual(f.groupB.activeTabID, f.tabB0.id)
        XCTAssertEqual(f.controller._activateCurrentTabCountForTesting - before, 0)
        XCTAssertEqual(f.controller.windowSnapshot().groups[1].tabs.map(\.id), [f.tabB0.id, f.tabA1.id])
    }

    func test_cockpitMoveTab_displayedTab_bySplitLeaf_staysDisplayedAndRemovesEmptiedGroup() throws {
        let f = makeMultiGroupController()
        // Remove A1 so A0 is the sole tab in Alpha
        f.groupA.removeTab(id: f.tabA1.id)
        let before = f.controller._activateCurrentTabCountForTesting

        let result = try f.controller.cockpitMoveTab(
            target: .surfaceID(f.leafA0Second),
            toGroupNamed: "Beta",
            createIfMissing: false
        )

        XCTAssertEqual(result, CockpitMovedTab(
            tabID: f.tabA0.id,
            fromGroupName: "Alpha",
            groupName: "Beta",
            moved: true,
            createdGroup: false
        ))
        XCTAssertEqual(f.session.groups.map(\.id), [f.groupB.id])
        XCTAssertEqual(f.groupB.tabs.map(\.id), [f.tabB0.id, f.tabA0.id])
        XCTAssertEqual(f.session.activeGroupID, f.groupB.id)
        XCTAssertTrue(f.session.activeGroup?.activeTab === f.tabA0)
        XCTAssertEqual(f.controller._activateCurrentTabCountForTesting - before, 0)
    }

    func test_cockpitMoveTab_sameGroup_isIdempotentNoOp() throws {
        let f = makeMultiGroupController()

        let result = try f.controller.cockpitMoveTab(
            target: .surfaceID(f.leafA1),
            toGroupNamed: "Alpha",
            createIfMissing: true
        )

        XCTAssertEqual(result, CockpitMovedTab(
            tabID: f.tabA1.id,
            fromGroupName: "Alpha",
            groupName: "Alpha",
            moved: false,
            createdGroup: false
        ))
        XCTAssertEqual(f.groupA.tabs.map(\.id), [f.tabA0.id, f.tabA1.id])
        XCTAssertEqual(f.session.activeGroupID, f.groupA.id)
        XCTAssertEqual(f.groupA.activeTabID, f.tabA0.id)
    }

    func test_cockpitMoveTab_missingGroup_withoutCreate_throwsGroupNotFound() {
        let f = makeMultiGroupController()

        XCTAssertThrowsError(
            try f.controller.cockpitMoveTab(
                target: .tabID(f.tabA1.id),
                toGroupNamed: "Gamma",
                createIfMissing: false
            )
        ) { error in
            XCTAssertEqual(
                error as? CockpitAccessError,
                .groupNotFound(name: "Gamma", available: ["Alpha", "Beta"])
            )
        }
        XCTAssertEqual(f.session.groups.map(\.name), ["Alpha", "Beta"])
        XCTAssertEqual(f.groupA.tabs.map(\.id), [f.tabA0.id, f.tabA1.id])
    }

    func test_cockpitMoveTab_missingGroup_withCreate_createsGroupAndMovesTab() throws {
        let f = makeMultiGroupController()
        let before = f.controller._activateCurrentTabCountForTesting

        // Non-displayed tab keeps active group & tab unchanged
        let nonDisplayedResult = try f.controller.cockpitMoveTab(
            target: .tabID(f.tabA1.id),
            toGroupNamed: "Gamma",
            createIfMissing: true
        )
        XCTAssertEqual(nonDisplayedResult, CockpitMovedTab(
            tabID: f.tabA1.id,
            fromGroupName: "Alpha",
            groupName: "Gamma",
            moved: true,
            createdGroup: true
        ))
        XCTAssertEqual(f.session.groups.map(\.name), ["Alpha", "Beta", "Gamma"])
        XCTAssertEqual(f.session.activeGroupID, f.groupA.id)
        XCTAssertEqual(f.groupA.activeTabID, f.tabA0.id)
        XCTAssertEqual(f.controller._activateCurrentTabCountForTesting - before, 0)

        // Displayed tab moves to a newly created group and stays displayed without reactivation
        let displayedResult = try f.controller.cockpitMoveTab(
            target: .surfaceID(f.leafA0First),
            toGroupNamed: "Delta",
            createIfMissing: true
        )
        XCTAssertEqual(displayedResult, CockpitMovedTab(
            tabID: f.tabA0.id,
            fromGroupName: "Alpha",
            groupName: "Delta",
            moved: true,
            createdGroup: true
        ))
        XCTAssertEqual(f.session.groups.map(\.name), ["Beta", "Gamma", "Delta"])
        XCTAssertEqual(f.session.activeGroup?.name, "Delta")
        XCTAssertTrue(f.session.activeGroup?.activeTab === f.tabA0)
        XCTAssertEqual(f.controller._activateCurrentTabCountForTesting - before, 0)
    }

    func test_cockpitMoveTab_closingOrUnknownTab_isRejected_andDoesNotCreateGroup() {
        let f = makeMultiGroupController()
        let unknownTabID = UUID()
        let unknownSurfaceID = UUID()

        XCTAssertThrowsError(
            try f.controller.cockpitMoveTab(target: .tabID(unknownTabID), toGroupNamed: "Beta", createIfMissing: false)
        ) { error in
            XCTAssertEqual(error as? CockpitAccessError, .tabNotFound(unknownTabID))
        }
        XCTAssertThrowsError(
            try f.controller.cockpitMoveTab(target: .surfaceID(unknownSurfaceID), toGroupNamed: "Beta", createIfMissing: false)
        ) { error in
            XCTAssertEqual(error as? CockpitAccessError, .paneNotFound(unknownSurfaceID))
        }

        let mock = ConfirmQuitMockAppDelegate()
        let original = NSApp.delegate
        NSApp.delegate = mock
        defer { NSApp.delegate = original }
        withExtendedLifetime(mock) {
            f.controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        }

        XCTAssertThrowsError(
            try f.controller.cockpitMoveTab(target: .tabID(f.tabA1.id), toGroupNamed: "NewGroup", createIfMissing: true)
        ) { error in
            XCTAssertEqual(error as? CockpitAccessError, .tabNotFound(f.tabA1.id))
        }
        XCTAssertThrowsError(
            try f.controller.cockpitMoveTab(target: .surfaceID(f.leafA0First), toGroupNamed: "NewGroup", createIfMissing: true)
        ) { error in
            XCTAssertEqual(error as? CockpitAccessError, .paneNotFound(f.leafA0First))
        }
        XCTAssertEqual(f.session.groups.map(\.name), ["Alpha", "Beta"],
                       "rejected closing tabs must never leave behind a newly created empty group")
    }

    // MARK: - Nested tab groups (issue #62)

    private let dummyAppForNested: ghostty_app_t = UnsafeMutableRawPointer(bitPattern: 1)!

    func test_cockpitCreateTab_withParentGroup_createsAndDisambiguatesNestedGroups_preservingCollapse() throws {
        let f = makeMultiGroupController()
        f.groupA.name = "Auto Order Entry"
        f.groupB.name = "Inventory Sync"
        f.controller._createManagedSurfaceHookForTesting = { UUID() }

        let created1 = try f.controller.cockpitCreateTab(
            groupName: "Agents",
            parentGroupName: "Auto Order Entry",
            cwd: nil,
            app: dummyAppForNested
        )
        XCTAssertEqual(created1.groupName, "Agents")
        XCTAssertEqual(created1.parentGroupName, "Auto Order Entry")
        let agentsA = try XCTUnwrap(f.session.childGroups(of: f.groupA.id).first)

        // Collapse both parent and child; creating another tab must preserve collapse (I7).
        f.groupA.isCollapsed = true
        agentsA.isCollapsed = true
        let created2 = try f.controller.cockpitCreateTab(
            groupName: "Agents",
            parentGroupName: "Auto Order Entry",
            cwd: nil,
            app: dummyAppForNested
        )
        XCTAssertEqual(created2.parentGroupName, "Auto Order Entry")
        XCTAssertEqual(agentsA.tabs.count, 2)
        XCTAssertTrue(f.groupA.isCollapsed, "cockpitCreateTab must not expand collapsed parent group")
        XCTAssertTrue(agentsA.isCollapsed, "cockpitCreateTab must not expand collapsed nested group")

        // Same subgroup name under a different parent creates a separate subgroup.
        let created3 = try f.controller.cockpitCreateTab(
            groupName: "Agents",
            parentGroupName: "Inventory Sync",
            cwd: nil,
            app: dummyAppForNested
        )
        let agentsB = try XCTUnwrap(f.session.childGroups(of: f.groupB.id).first)
        XCTAssertNotEqual(agentsA.id, agentsB.id)
        XCTAssertEqual(created3.parentGroupName, "Inventory Sync")

        // Missing parent + child are created together.
        let created4 = try f.controller.cockpitCreateTab(
            groupName: "Workers",
            parentGroupName: "Brand New Project",
            cwd: nil,
            app: dummyAppForNested
        )
        XCTAssertEqual(created4.parentGroupName, "Brand New Project")
        XCTAssertEqual(created4.groupName, "Workers")
        XCTAssertEqual(f.session.topLevelGroups.map(\.name), ["Auto Order Entry", "Inventory Sync", "Brand New Project"])

        // Attempting to nest under a child group throws nestingDepthExceeded without stray groups.
        let countBefore = f.session.groups.count
        XCTAssertThrowsError(
            try f.controller.cockpitCreateTab(
                groupName: "TooDeep",
                parentGroupName: "Agents",
                cwd: nil,
                app: dummyAppForNested
            )
        ) { error in
            XCTAssertEqual(error as? CockpitAccessError, .nestingDepthExceeded("Agents"))
        }
        XCTAssertEqual(f.session.groups.count, countBefore)
    }

    func test_cockpitMoveTab_nestedGroups_preservesCollapseAndDisambiguatesNames() throws {
        let f = makeMultiGroupController()
        f.groupA.name = "Project A"
        f.groupB.name = "Project B"
        let agentsA = TabGroup(name: "Agents", isCollapsed: true, tabs: [Tab(title: "WA")], parentGroupID: f.groupA.id)
        let agentsB = TabGroup(name: "Agents", isCollapsed: true, tabs: [Tab(title: "WB")], parentGroupID: f.groupB.id)
        f.session.addGroup(agentsA)
        f.session.addGroup(agentsB)
        f.groupA.isCollapsed = true

        // Move tabA1 into Project A / Agents (both collapsed -> must stay collapsed).
        let moved1 = try f.controller.cockpitMoveTab(
            target: .tabID(f.tabA1.id),
            toGroupNamed: "Agents",
            parentGroupNamed: "Project A",
            createIfMissing: false
        )
        XCTAssertTrue(moved1.moved)
        XCTAssertEqual(moved1.fromGroupName, "Project A")
        XCTAssertNil(moved1.fromParentGroupName)
        XCTAssertEqual(moved1.groupName, "Agents")
        XCTAssertEqual(moved1.parentGroupName, "Project A")
        XCTAssertTrue(f.groupA.isCollapsed)
        XCTAssertTrue(agentsA.isCollapsed)

        // Moving between Project A / Agents and Project B / Agents (same child name!) really moves.
        let moved2 = try f.controller.cockpitMoveTab(
            target: .tabID(f.tabA1.id),
            toGroupNamed: "Agents",
            parentGroupNamed: "Project B",
            createIfMissing: false
        )
        XCTAssertTrue(moved2.moved)
        XCTAssertEqual(moved2.fromParentGroupName, "Project A")
        XCTAssertEqual(moved2.parentGroupName, "Project B")
        XCTAssertTrue(agentsB.tabs.contains { $0.id == f.tabA1.id })
        XCTAssertTrue(agentsB.isCollapsed)

        // Moving parent's sole remaining tab into its own child keeps parent alive.
        let moved3 = try f.controller.cockpitMoveTab(
            target: .tabID(f.tabA0.id),
            toGroupNamed: "Agents",
            parentGroupNamed: "Project A",
            createIfMissing: false
        )
        XCTAssertTrue(moved3.moved)
        XCTAssertTrue(f.session.groups.contains { $0.id == f.groupA.id })
        XCTAssertTrue(f.groupA.tabs.isEmpty)

        // Missing nested group reports "Parent / Child" format in available list.
        XCTAssertThrowsError(
            try f.controller.cockpitMoveTab(
                target: .tabID(f.tabA0.id),
                toGroupNamed: "Missing",
                parentGroupNamed: "Project A",
                createIfMissing: false
            )
        ) { error in
            XCTAssertEqual(
                error as? CockpitAccessError,
                .groupNotFound(
                    name: "Project A / Missing",
                    available: ["Project A", "Project A / Agents", "Project B", "Project B / Agents"]
                )
            )
        }

        // Nesting under a child group is rejected.
        XCTAssertThrowsError(
            try f.controller.cockpitMoveTab(
                target: .tabID(f.tabA0.id),
                toGroupNamed: "Deep",
                parentGroupNamed: "Agents",
                createIfMissing: true
            )
        ) { error in
            XCTAssertEqual(error as? CockpitAccessError, .nestingDepthExceeded("Agents"))
        }
    }

    func test_performCreateNewSubgroup_closeGroups_switchToGroup_andRenameHost() throws {
        let f = makeMultiGroupController()
        f.controller._createManagedSurfaceHookForTesting = { UUID() }
        f.groupA.isCollapsed = true

        f.controller.performCreateNewSubgroup(app: dummyAppForNested, underParentID: f.groupA.id)

        XCTAssertFalse(f.groupA.isCollapsed, "Interactive New Subgroup expands its parent")
        let sub1 = try XCTUnwrap(f.session.childGroups(of: f.groupA.id).first)
        XCTAssertEqual(f.session.activeGroupID, sub1.id)

        // Creating a second subgroup while sub1 is active places it under the same top-level parent.
        f.controller.performCreateNewSubgroup(app: dummyAppForNested)
        let subs = f.session.childGroups(of: f.groupA.id)
        XCTAssertEqual(subs.count, 2)
        let sub2 = subs[1]

        // renameHost: active child returns .tabBar even when parent is collapsed;
        // inactive child returns nil when parent is collapsed and .sidebar when expanded.
        f.session.showSidebar = true
        f.session.sidebarMode = .tabs
        f.groupA.isCollapsed = true
        XCTAssertEqual(f.controller.renameHost(for: sub2.tabs[0], in: sub2), .tabBar)
        XCTAssertNil(f.controller.renameHost(for: sub1.tabs[0], in: sub1))
        f.groupA.isCollapsed = false
        XCTAssertEqual(f.controller.renameHost(for: sub1.tabs[0], in: sub1), .sidebar)

        // switchToGroup on a 0-direct-tab parent lands on its first non-empty child.
        f.groupA.tabs.removeAll()
        f.session.activeGroupID = f.groupB.id
        f.controller.switchToGroup(id: f.groupA.id)
        XCTAssertEqual(f.session.activeGroupID, sub1.id)

        // closeGroups .others on sub1 closes only sibling subgroup sub2 (not groupB).
        f.controller.closeGroups(relativeTo: sub1.id, mode: .others)
        XCTAssertEqual(f.session.childGroups(of: f.groupA.id).map(\.id), [sub1.id])
        XCTAssertTrue(f.session.groups.contains { $0.id == f.groupB.id })

        // closeGroups .this on top-level groupA closes groupA and its child sub1 together.
        f.controller.closeGroups(relativeTo: f.groupA.id, mode: .this)
        XCTAssertEqual(f.session.groups.map(\.id), [f.groupB.id])
        XCTAssertEqual(f.session.activeGroupID, f.groupB.id)
    }
}

// MARK: - LiveCockpitAppAccess: current-window resolution (no key window)

/// See `CockpitAppAccessSeamTests`'s own header for why this one
/// `LiveCockpitAppAccess` entry point CAN be driven from this test
/// host, unlike every other one it documents as untestable here: once
/// `designatedWindowController(_:)` resolves through
/// `AppDelegate.currentWindowController` instead of a live `isKeyWindow`
/// lookup, no window needs to be SHOWN at all -- only designated via
/// `currentWindowTracker.didBecomeKey(_:)`.
@MainActor
final class LiveCockpitAppAccessCurrentWindowTests: XCTestCase {

    private func makeController(title: String = "Host") -> CalyxWindowController {
        let window = CalyxWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        let tab = Tab(title: title)
        let group = TabGroup(name: "Default", tabs: [tab], activeTabID: tab.id)
        let session = WindowSession(groups: [group], activeGroupID: group.id)
        return CalyxWindowController(window: window, windowSession: session, restoring: true)
    }

    /// Mirrors `SessionCommandPaletteRecoverPreviousSessionTests
    /// .withAppDelegate`'s own doc comment: `NSApp.delegate` is a weak
    /// reference, so the caller must keep a strong reference to
    /// `appDelegate` alive for the whole call.
    private func withAppDelegate(_ body: (AppDelegate) throws -> Void) rethrows {
        let appDelegate = AppDelegate()
        let original = NSApp.delegate
        NSApp.delegate = appDelegate
        defer { NSApp.delegate = original }
        try withExtendedLifetime(appDelegate) {
            try body(appDelegate)
        }
    }

    func test_availablePaletteCommands_noKeyWindow_currentWindow_resolvesThroughCurrentWindowController() {
        withAppDelegate { appDelegate in
            let host = makeController()
            appDelegate._testInsertWindowController(host)
            _ = appDelegate.currentWindowTracker.didBecomeKey(host)
            XCTAssertTrue(appDelegate.currentWindowController === host, "precondition: host is the current window")
            XCTAssertFalse(host.window?.isKeyWindow ?? false, "precondition: this controller's window is never shown, so it is never the real key window")

            let access = LiveCockpitAppAccess()
            let commands = access.availablePaletteCommands()

            XCTAssertFalse(commands.isEmpty,
                           "availablePaletteCommands() must resolve through AppDelegate.currentWindowController rather than a live isKeyWindow lookup, so it still reports this window's registered commands even though nothing is actually key")
        }
    }

    func test_moveTab_resolvesOwningWindowAcrossAllWindows_withoutTouchingCurrentWindow() throws {
        try withAppDelegate { appDelegate in
            let windowA = makeController(title: "WindowA")

            let leafB1 = UUID()
            let tabB1 = Tab(title: "B1")
            tabB1.splitTree = SplitTree(leafID: leafB1)
            let tabB2 = Tab(title: "B2")
            tabB2.splitTree = SplitTree(leafID: UUID())
            let groupB1 = TabGroup(name: "Source", tabs: [tabB1, tabB2], activeTabID: tabB2.id)
            let groupB2 = TabGroup(name: "Dest", tabs: [], activeTabID: nil)
            let sessionB = WindowSession(groups: [groupB1, groupB2], activeGroupID: groupB1.id)
            let windowB = CalyxWindowController(
                window: CalyxWindow(
                    contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                    backing: .buffered,
                    defer: false
                ),
                windowSession: sessionB,
                restoring: true
            )

            appDelegate._testInsertWindowController(windowA)
            appDelegate._testInsertWindowController(windowB)
            _ = appDelegate.currentWindowTracker.didBecomeKey(windowA)
            XCTAssertTrue(appDelegate.currentWindowController === windowA)

            let access = LiveCockpitAppAccess()
            let movedBySurface = try access.moveTab(
                target: .surfaceID(leafB1),
                groupName: "Dest",
                parentGroupName: nil,
                createIfMissing: false
            )
            XCTAssertEqual(movedBySurface.tabID, tabB1.id)
            XCTAssertEqual(movedBySurface.fromGroupName, "Source")
            XCTAssertEqual(movedBySurface.groupName, "Dest")
            XCTAssertTrue(movedBySurface.moved)
            XCTAssertEqual(groupB2.tabs.map(\.id), [tabB1.id])
            XCTAssertTrue(appDelegate.currentWindowController === windowA)
            XCTAssertEqual(windowA.windowSession.groups.map(\.name), ["Default"])

            let movedByTabID = try access.moveTab(
                target: .tabID(tabB2.id),
                groupName: "Created",
                parentGroupName: nil,
                createIfMissing: true
            )
            XCTAssertEqual(movedByTabID.tabID, tabB2.id)
            XCTAssertTrue(movedByTabID.createdGroup)
            XCTAssertTrue(appDelegate.currentWindowController === windowA)
            XCTAssertEqual(sessionB.groups.map(\.name), ["Dest", "Created"])
        }
    }
}
