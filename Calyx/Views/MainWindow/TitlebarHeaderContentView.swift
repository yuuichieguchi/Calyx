import SwiftUI

struct TitlebarHeaderContentView: View {
    let windowSession: WindowSession
    let windowChromeState: WindowChromeState
    let paneLayoutStyle: PaneLayoutStyle
    @Binding var sidebarMode: SidebarMode

    var onTabSelected: ((UUID) -> Void)?
    var onNewTab: (() -> Void)?
    var onCloseTab: ((UUID) -> Void)?
    var onKeepTabOpen: ((UUID) -> Void)?
    var onCloseOtherTabs: ((UUID) -> Void)?
    var onCloseTabsToTheRight: ((UUID) -> Void)?
    var onShowAllTabs: (() -> Void)?
    var onMoveTab: ((UUID, Int, Int) -> Void)?
    var onTabRenamed: (() -> Void)?

    var body: some View {
        let activeGroup = windowSession.activeGroup
        let activeTabs = activeGroup?.tabs ?? []
        let layout = windowChromeState.headerLayout
        WindowHeaderView(
            showsChips: windowSession.showSidebar,
            sidebarWidth: windowSession.sidebarWidth,
            sidebarMode: $sidebarMode,
            layout: layout,
            paneLayoutStyle: paneLayoutStyle,
            isInteractive: !windowSession.showMissionMap
        ) {
            if let activeGroup, !activeTabs.isEmpty {
                TabBarContentView(
                    tabs: activeTabs,
                    activeTabID: activeGroup.activeTabID,
                    onTabSelected: onTabSelected,
                    onNewTab: onNewTab,
                    onCloseTab: onCloseTab,
                    onKeepTabOpen: onKeepTabOpen,
                    onCloseOtherTabs: onCloseOtherTabs,
                    onCloseTabsToTheRight: onCloseTabsToTheRight,
                    onShowAllTabs: onShowAllTabs,
                    onMoveTab: { from, to in onMoveTab?(activeGroup.id, from, to) },
                    onTabRenamed: onTabRenamed,
                    activeGroupID: activeGroup.id,
                    paneLayoutStyle: paneLayoutStyle,
                    leadingInset: layout.tabStripLeadingInset(sidebarVisible: windowSession.showSidebar, style: paneLayoutStyle)
                )
            } else {
                Spacer()
            }
        }
    }
}

final class TitlebarHeaderHostingView: NSHostingView<TitlebarHeaderContentView> {
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !rootView.windowSession.showMissionMap else { return nil }
        return super.hitTest(point)
    }
}
