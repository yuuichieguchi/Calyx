import XCTest
import AppKit
import GhosttyKit
@testable import Calyx

@MainActor
final class CalyxWindowControllerCloseConfirmationTests: XCTestCase {

    private final class SilentAppDelegate: ConfirmQuitMockAppDelegate {
        override func requestSave() {}

        override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            .terminateCancel
        }
    }

    private struct Pane {
        let id: UUID
        let view: SurfaceView
    }

    private var prompts: [CloseConfirmation.Prompt] = []
    private var answer = false
    private var onPrompt: (() -> Void)?
    private var mockDelegate: SilentAppDelegate?
    private var originalDelegate: NSApplicationDelegate?

    override func setUp() {
        super.setUp()
        prompts = []
        answer = false
        onPrompt = nil
        let mock = SilentAppDelegate()
        mockDelegate = mock
        originalDelegate = NSApp.delegate
        NSApp.delegate = mock
        CloseConfirmation._responderForTesting = { [unowned self] prompt in
            prompts.append(prompt)
            onPrompt?()
            return answer
        }
    }

    override func tearDown() {
        CloseConfirmation._responderForTesting = nil
        onPrompt = nil
        NSApp.delegate = originalDelegate
        mockDelegate = nil
        originalDelegate = nil
        super.tearDown()
    }

    private func makeTab(_ title: String, running: [Bool]) -> (tab: Tab, panes: [Pane]) {
        let registry = SurfaceRegistry()
        let panes = running.map { _ in Pane(id: UUID(), view: SurfaceView(frame: .zero)) }
        for (pane, isRunning) in zip(panes, running) {
            registry._testInsert(view: pane.view, id: pane.id)
            registry._testSetNeedsConfirmQuit(pane.id, isRunning)
        }
        let splitTree: SplitTree
        if panes.count == 2 {
            let root = SplitNode.split(SplitData(
                direction: .horizontal, ratio: 0.5, first: .leaf(id: panes[0].id), second: .leaf(id: panes[1].id)
            ))
            splitTree = SplitTree(root: root, focusedLeafID: panes[0].id)
        } else {
            splitTree = SplitTree(leafID: panes[0].id)
        }
        return (Tab(title: title, splitTree: splitTree, registry: registry), panes)
    }

    private func makeController(groups: [TabGroup]) -> CalyxWindowController {
        let session = WindowSession(groups: groups, activeGroupID: groups[0].id)
        let window = CalyxWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        return CalyxWindowController(window: window, windowSession: session, restoring: true)
    }

    private func makeGroup(_ name: String, _ tabs: [Tab]) -> TabGroup {
        TabGroup(name: name, tabs: tabs, activeTabID: tabs[0].id)
    }

    private func tabIDs(_ controller: CalyxWindowController) -> [UUID] {
        controller.windowSession.groups.flatMap { $0.tabs.map(\.id) }
    }

    private struct PaneFixture {
        let controller: CalyxWindowController
        let tab: Tab
        let target: Pane
        let sibling: Pane
    }

    private func makePaneFixture(targetRunning: Bool = true) -> PaneFixture {
        let (tab, panes) = makeTab("T", running: [targetRunning, false])
        let controller = makeController(groups: [makeGroup("G", [tab])])
        return PaneFixture(controller: controller, tab: tab, target: panes[0], sibling: panes[1])
    }


    func test_pane_processAlive_cancel_promptsOnceAndKeepsSurface() {
        let f = makePaneFixture()
        answer = false

        f.controller.processCloseSurface(surfaceView: f.target.view, processAlive: true)

        XCTAssertEqual(prompts, [.closeTerminal])
        XCTAssertEqual(f.tab.splitTree.allLeafIDs(), [f.target.id, f.sibling.id])
    }

    func test_pane_processAlive_close_removesSurface() {
        let f = makePaneFixture()
        answer = true

        f.controller.processCloseSurface(surfaceView: f.target.view, processAlive: true)

        XCTAssertEqual(prompts, [.closeTerminal])
        XCTAssertEqual(f.tab.splitTree.allLeafIDs(), [f.sibling.id])
    }

    func test_pane_processNotAlive_closesWithoutPrompt() {
        let f = makePaneFixture()

        f.controller.processCloseSurface(surfaceView: f.target.view, processAlive: false)

        XCTAssertEqual(prompts, [])
        XCTAssertEqual(f.tab.splitTree.allLeafIDs(), [f.sibling.id])
    }

    func test_pane_notification_readsProcessAliveFromUserInfo() {
        let f = makePaneFixture()
        answer = false

        NotificationCenter.default.post(
            name: .ghosttyCloseSurface, object: f.target.view, userInfo: ["process_alive": true]
        )

        XCTAssertEqual(prompts, [.closeTerminal])
        XCTAssertEqual(f.tab.splitTree.allLeafIDs(), [f.target.id, f.sibling.id])
    }

    func test_pane_beingDestroyed_isNoOpWithoutPrompt() {
        let f = makePaneFixture()
        answer = true
        f.tab.registry._testMarkBeingDestroyed(f.target.id)

        f.controller.processCloseSurface(surfaceView: f.target.view, processAlive: true)

        XCTAssertEqual(prompts, [])
        XCTAssertEqual(f.tab.splitTree.allLeafIDs(), [f.target.id, f.sibling.id])
    }

    func test_pane_unownedSurface_isNoOpWithoutPrompt() {
        let f = makePaneFixture()
        answer = true

        f.controller.processCloseSurface(surfaceView: SurfaceView(frame: .zero), processAlive: true)

        XCTAssertEqual(prompts, [])
        XCTAssertEqual(f.tab.splitTree.allLeafIDs(), [f.target.id, f.sibling.id])
    }

    func test_pane_closeRequestDuringTabPrompt_isIgnoredThenTabCloses() {
        let (closing, closingPanes) = makeTab("Closing", running: [true])
        let (other, _) = makeTab("Other", running: [false])
        let controller = makeController(groups: [makeGroup("G", [closing, other])])
        answer = true
        var nestedPromptCount: Int?
        onPrompt = { [unowned self] in
            let before = prompts.count
            controller.processCloseSurface(surfaceView: closingPanes[0].view, processAlive: true)
            nestedPromptCount = prompts.count - before
        }

        controller.closeTabs(relativeTo: closing.id, mode: GHOSTTY_ACTION_CLOSE_TAB_MODE_THIS)

        XCTAssertEqual(prompts, [.closeTab])
        XCTAssertEqual(nestedPromptCount, 0)
        XCTAssertEqual(tabIDs(controller), [other.id])
    }


    func test_tab_running_cancel_keepsTabAndLeaksNoClaim() {
        let (running, _) = makeTab("Running", running: [true])
        let (other, _) = makeTab("Other", running: [false])
        let controller = makeController(groups: [makeGroup("G", [running, other])])
        answer = false

        controller.closeTabs(relativeTo: running.id, mode: GHOSTTY_ACTION_CLOSE_TAB_MODE_THIS)

        XCTAssertEqual(prompts, [.closeTab])
        XCTAssertEqual(tabIDs(controller), [running.id, other.id])
        XCTAssertFalse(controller._closingTabIDsForTesting.contains(running.id))

        answer = true
        controller.closeTabs(relativeTo: running.id, mode: GHOSTTY_ACTION_CLOSE_TAB_MODE_THIS)

        XCTAssertEqual(prompts, [.closeTab, .closeTab])
        XCTAssertEqual(tabIDs(controller), [other.id])
    }

    func test_tab_running_close_removesTab() {
        let (running, _) = makeTab("Running", running: [false, true])
        let (other, _) = makeTab("Other", running: [false])
        let controller = makeController(groups: [makeGroup("G", [running, other])])
        answer = true

        controller.closeTabs(relativeTo: running.id, mode: GHOSTTY_ACTION_CLOSE_TAB_MODE_THIS)

        XCTAssertEqual(prompts, [.closeTab])
        XCTAssertEqual(tabIDs(controller), [other.id])
    }

    func test_tab_notRunning_closesWithoutPrompt() {
        let (idle, _) = makeTab("Idle", running: [false])
        let (other, _) = makeTab("Other", running: [true])
        let controller = makeController(groups: [makeGroup("G", [idle, other])])
        answer = false

        controller.closeTabs(relativeTo: idle.id, mode: GHOSTTY_ACTION_CLOSE_TAB_MODE_THIS)

        XCTAssertEqual(prompts, [])
        XCTAssertEqual(tabIDs(controller), [other.id])
    }

    func test_tab_objcCloseTabAction_promptsForActiveRunningTab() {
        let (running, _) = makeTab("Running", running: [true])
        let (other, _) = makeTab("Other", running: [false])
        let controller = makeController(groups: [makeGroup("G", [running, other])])
        answer = false

        controller.closeTab(nil)

        XCTAssertEqual(prompts, [.closeTab])
        XCTAssertEqual(tabIDs(controller), [running.id, other.id])
    }


    private func makeThreeTabController(running: [Bool]) -> (CalyxWindowController, [Tab]) {
        let tabs = running.enumerated().map { makeTab("T\($0.offset)", running: [$0.element]).tab }
        return (makeController(groups: [makeGroup("G", tabs)]), tabs)
    }

    func test_otherTabs_cancel_closesNothing() {
        let (controller, tabs) = makeThreeTabController(running: [false, true, false])
        answer = false

        controller.closeTabs(relativeTo: tabs[0].id, mode: GHOSTTY_ACTION_CLOSE_TAB_MODE_OTHER)

        XCTAssertEqual(prompts, [.closeOtherTabs])
        XCTAssertEqual(tabIDs(controller), tabs.map(\.id))
    }

    func test_otherTabs_close_closesAllOthers() {
        let (controller, tabs) = makeThreeTabController(running: [false, true, true])
        answer = true

        controller.closeTabs(relativeTo: tabs[0].id, mode: GHOSTTY_ACTION_CLOSE_TAB_MODE_OTHER)

        XCTAssertEqual(prompts, [.closeOtherTabs])
        XCTAssertEqual(tabIDs(controller), [tabs[0].id])
    }

    func test_otherTabs_onlyTargetRunning_closesWithoutPrompt() {
        let (controller, tabs) = makeThreeTabController(running: [true, false, false])

        controller.closeTabs(relativeTo: tabs[0].id, mode: GHOSTTY_ACTION_CLOSE_TAB_MODE_OTHER)

        XCTAssertEqual(prompts, [])
        XCTAssertEqual(tabIDs(controller), [tabs[0].id])
    }

    func test_processCloseTab_other_promptsViaGhosttyActionPath() {
        let (controller, tabs) = makeThreeTabController(running: [false, false, true])
        let group = controller.windowSession.groups[0]
        answer = false

        controller.processCloseTab(tab: tabs[0], group: group, mode: GHOSTTY_ACTION_CLOSE_TAB_MODE_OTHER)

        XCTAssertEqual(prompts, [.closeOtherTabs])
        XCTAssertEqual(tabIDs(controller), tabs.map(\.id))
    }

    func test_rightTabs_cancel_closesNothing() {
        let (controller, tabs) = makeThreeTabController(running: [false, false, true])
        answer = false

        controller.closeTabs(relativeTo: tabs[0].id, mode: GHOSTTY_ACTION_CLOSE_TAB_MODE_RIGHT)

        XCTAssertEqual(prompts, [.closeTabsOnTheRight])
        XCTAssertEqual(tabIDs(controller), tabs.map(\.id))
    }

    func test_rightTabs_close_closesTabsToTheRight() {
        let (controller, tabs) = makeThreeTabController(running: [false, true, false])
        answer = true

        controller.closeTabs(relativeTo: tabs[0].id, mode: GHOSTTY_ACTION_CLOSE_TAB_MODE_RIGHT)

        XCTAssertEqual(prompts, [.closeTabsOnTheRight])
        XCTAssertEqual(tabIDs(controller), [tabs[0].id])
    }

    func test_rightTabs_runningTabOnlyToTheLeft_closesWithoutPrompt() {
        let (controller, tabs) = makeThreeTabController(running: [true, false, false])

        controller.closeTabs(relativeTo: tabs[1].id, mode: GHOSTTY_ACTION_CLOSE_TAB_MODE_RIGHT)

        XCTAssertEqual(prompts, [])
        XCTAssertEqual(tabIDs(controller), [tabs[0].id, tabs[1].id])
    }


    private struct GroupsFixture {
        let controller: CalyxWindowController
        let a: TabGroup
        let b: TabGroup
        let c: TabGroup
    }

    private func makeGroupsFixture(aRunning: Bool = false, bRunning: Bool, cRunning: Bool = false) -> GroupsFixture {
        let a = makeGroup("A", [makeTab("a0", running: [aRunning]).tab, makeTab("a1", running: [false]).tab])
        let b = makeGroup("B", [makeTab("b0", running: [bRunning]).tab])
        let c = makeGroup("C", [makeTab("c0", running: [cRunning]).tab])
        return GroupsFixture(controller: makeController(groups: [a, b, c]), a: a, b: b, c: c)
    }

    private func groupIDs(_ controller: CalyxWindowController) -> [UUID] {
        controller.windowSession.groups.map(\.id)
    }

    func test_closeGroupThis_cancel_closesNothing() {
        let f = makeGroupsFixture(bRunning: true)
        answer = false

        f.controller.closeGroups(relativeTo: f.b.id, mode: .this)

        XCTAssertEqual(prompts, [.closeGroup])
        XCTAssertEqual(groupIDs(f.controller), [f.a.id, f.b.id, f.c.id])
    }

    func test_closeGroupThis_close_removesGroup() {
        let f = makeGroupsFixture(bRunning: true)
        answer = true

        f.controller.closeGroups(relativeTo: f.b.id, mode: .this)

        XCTAssertEqual(prompts, [.closeGroup])
        XCTAssertEqual(groupIDs(f.controller), [f.a.id, f.c.id])
    }

    func test_closeGroupThis_notRunning_closesWithoutPrompt() {
        let f = makeGroupsFixture(aRunning: true, bRunning: false, cRunning: true)

        f.controller.closeGroups(relativeTo: f.b.id, mode: .this)

        XCTAssertEqual(prompts, [])
        XCTAssertEqual(groupIDs(f.controller), [f.a.id, f.c.id])
    }

    func test_closeAllTabsInGroup_running_cancel_closesNothing() {
        let f = makeGroupsFixture(bRunning: true)
        answer = false

        f.controller.closeAllTabsInGroup(id: f.b.id)

        XCTAssertEqual(prompts, [.closeGroup])
        XCTAssertEqual(groupIDs(f.controller), [f.a.id, f.b.id, f.c.id])
    }

    func test_closeOtherGroups_cancel_closesNothing() {
        let f = makeGroupsFixture(bRunning: false, cRunning: true)
        answer = false

        f.controller.closeGroups(relativeTo: f.a.id, mode: .others)

        XCTAssertEqual(prompts, [.closeOtherGroups])
        XCTAssertEqual(groupIDs(f.controller), [f.a.id, f.b.id, f.c.id])
    }

    func test_closeOtherGroups_close_keepsOnlyTarget() {
        let f = makeGroupsFixture(bRunning: true)
        answer = true

        f.controller.closeGroups(relativeTo: f.a.id, mode: .others)

        XCTAssertEqual(prompts, [.closeOtherGroups])
        XCTAssertEqual(groupIDs(f.controller), [f.a.id])
    }

    func test_closeOtherGroups_onlyTargetRunning_closesWithoutPrompt() {
        let f = makeGroupsFixture(aRunning: true, bRunning: false)

        f.controller.closeGroups(relativeTo: f.a.id, mode: .others)

        XCTAssertEqual(prompts, [])
        XCTAssertEqual(groupIDs(f.controller), [f.a.id])
    }

    func test_closeGroupsBelow_cancel_closesNothing() {
        let f = makeGroupsFixture(bRunning: true)
        answer = false

        f.controller.closeGroups(relativeTo: f.a.id, mode: .below)

        XCTAssertEqual(prompts, [.closeGroupsBelow])
        XCTAssertEqual(groupIDs(f.controller), [f.a.id, f.b.id, f.c.id])
    }

    func test_closeGroupsBelow_close_closesGroupsBelow() {
        let f = makeGroupsFixture(bRunning: false, cRunning: true)
        answer = true

        f.controller.closeGroups(relativeTo: f.a.id, mode: .below)

        XCTAssertEqual(prompts, [.closeGroupsBelow])
        XCTAssertEqual(groupIDs(f.controller), [f.a.id])
    }

    func test_closeGroupsBelow_runningGroupAbove_closesWithoutPrompt() {
        let f = makeGroupsFixture(aRunning: true, bRunning: false)

        f.controller.closeGroups(relativeTo: f.b.id, mode: .below)

        XCTAssertEqual(prompts, [])
        XCTAssertEqual(groupIDs(f.controller), [f.a.id, f.b.id])
    }


    private func makeWindowController(running: Bool) -> CalyxWindowController {
        let (idle, _) = makeTab("Idle", running: [false])
        let (maybeRunning, _) = makeTab("Maybe", running: [false, running])
        return makeController(groups: [makeGroup("A", [idle]), makeGroup("B", [maybeRunning])])
    }

    func test_windowShouldClose_running_cancel_returnsFalse() throws {
        let controller = makeWindowController(running: true)
        answer = false

        XCTAssertFalse(controller.windowShouldClose(try XCTUnwrap(controller.window)))
        XCTAssertEqual(prompts, [.closeWindow])
    }

    func test_windowShouldClose_running_close_returnsTrue() throws {
        let controller = makeWindowController(running: true)
        answer = true

        XCTAssertTrue(controller.windowShouldClose(try XCTUnwrap(controller.window)))
        XCTAssertEqual(prompts, [.closeWindow])
    }

    func test_windowShouldClose_nothingRunning_returnsTrueWithoutPrompt() throws {
        let controller = makeWindowController(running: false)
        answer = false

        XCTAssertTrue(controller.windowShouldClose(try XCTUnwrap(controller.window)))
        XCTAssertEqual(prompts, [])
    }

    func test_windowShouldClose_alreadyClosingForShutdown_returnsTrueWithoutPrompt() throws {
        let controller = makeWindowController(running: true)
        controller.isClosingForShutdown = true
        answer = false

        XCTAssertTrue(controller.windowShouldClose(try XCTUnwrap(controller.window)))
        XCTAssertEqual(prompts, [])
    }

    func test_windowShouldClose_windowClosedItselfDuringPrompt_returnsFalse() throws {
        let controller = makeWindowController(running: true)
        answer = true
        onPrompt = { controller.isClosingForShutdown = true }

        XCTAssertFalse(controller.windowShouldClose(try XCTUnwrap(controller.window)))
        XCTAssertEqual(prompts, [.closeWindow])
    }


    func test_closeSurfaceIfOwned_runningSurface_closesWithoutPrompt() {
        let f = makePaneFixture()
        answer = false

        f.controller.closeSurfaceIfOwned(f.target.id)

        XCTAssertEqual(prompts, [])
        XCTAssertEqual(f.tab.splitTree.allLeafIDs(), [f.sibling.id])
    }

    func test_closeHerdrTrackedSurface_runningSurface_closesWithoutPrompt() {
        let f = makePaneFixture()
        answer = false

        f.controller.closeHerdrTrackedSurface(f.target.id)

        XCTAssertEqual(prompts, [])
        XCTAssertEqual(f.tab.splitTree.allLeafIDs(), [f.sibling.id])
    }


    func test_pane_targetClosedDuringPrompt_closeAnswer_closesNothingElse() {
        let f = makePaneFixture()
        answer = true
        onPrompt = { f.controller.closeSurfaceIfOwned(f.target.id) }

        f.controller.processCloseSurface(surfaceView: f.target.view, processAlive: true)

        XCTAssertEqual(prompts, [.closeTerminal])
        XCTAssertEqual(f.tab.splitTree.allLeafIDs(), [f.sibling.id])
        XCTAssertEqual(tabIDs(f.controller), [f.tab.id])
    }

    func test_tab_targetClosedDuringPrompt_closeAnswer_closesNothingElse() {
        let (running, runningPanes) = makeTab("Running", running: [true])
        let (other, _) = makeTab("Other", running: [false])
        let (third, _) = makeTab("Third", running: [false])
        let controller = makeController(groups: [makeGroup("G", [running, other, third])])
        answer = true
        onPrompt = { controller.closeSurfaceIfOwned(runningPanes[0].id) }

        controller.closeTabs(relativeTo: running.id, mode: GHOSTTY_ACTION_CLOSE_TAB_MODE_THIS)

        XCTAssertEqual(prompts, [.closeTab])
        XCTAssertEqual(tabIDs(controller), [other.id, third.id])
    }

    func test_otherTabs_victimClosedDuringPrompt_closeAnswer_closesRemainingVictimsOnly() {
        let (controller, tabs) = makeThreeTabController(running: [false, true, false])
        answer = true
        let vanishingSurfaceID = tabs[1].splitTree.allLeafIDs()[0]
        onPrompt = { controller.closeSurfaceIfOwned(vanishingSurfaceID) }

        controller.closeTabs(relativeTo: tabs[0].id, mode: GHOSTTY_ACTION_CLOSE_TAB_MODE_OTHER)

        XCTAssertEqual(prompts, [.closeOtherTabs])
        XCTAssertEqual(tabIDs(controller), [tabs[0].id])
    }


    func test_secondCloseRequestDuringPrompt_isIgnored() {
        let (first, _) = makeTab("First", running: [true])
        let (second, _) = makeTab("Second", running: [true])
        let (third, _) = makeTab("Third", running: [false])
        let controller = makeController(groups: [makeGroup("G", [first, second, third])])
        answer = false
        onPrompt = { controller.closeTabs(relativeTo: second.id, mode: GHOSTTY_ACTION_CLOSE_TAB_MODE_THIS) }

        controller.closeTabs(relativeTo: first.id, mode: GHOSTTY_ACTION_CLOSE_TAB_MODE_THIS)

        XCTAssertEqual(prompts, [.closeTab])
        XCTAssertEqual(tabIDs(controller), [first.id, second.id, third.id])
    }
}
