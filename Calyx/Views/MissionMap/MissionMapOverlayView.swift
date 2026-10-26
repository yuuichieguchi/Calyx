import SwiftUI

struct MissionMapOverlayView: View {
    let gitPoller: MissionMapGitPoller
    let selection: MissionMapSelection
    let panes: () -> [CockpitPaneInfo]
    let cardOffsets: () -> [UUID: CGSize]
    let fixtureOverride: MissionMapFixture?
    var onFocusSurface: ((UUID) -> Void)?
    var onSelectCard: ((UUID) -> Void)?
    var onBackgroundClick: (() -> Void)?
    var onEscape: (() -> Void)?
    var onSelectableIDsChange: ((MissionMapSelectableIDs) -> Void)?
    var onAllow: ((UUID) -> Void)?
    var onOpenApproval: ((UUID) -> Void)?
    var onMergeWorktreeTask: ((String) -> Void)?
    var onDiscardWorktreeTask: ((String) -> Void)?
    var onKeyCatcherReady: ((NSView) -> Void)?
    var onPopoverPlacementChange: ((MissionMapPopoverPlacementInfo?) -> Void)?
    var onCardOffsetChange: ((UUID, CGSize) -> Void)?

    var body: some View {
        ZStack {
            Color.black.opacity(0.01)
                .onTapGesture { onBackgroundClick?() }

            MissionMapView(
                panes: panes,
                gitPoller: gitPoller,
                selection: selection,
                cardOffsets: cardOffsets(),
                onCardOffsetChange: { surfaceID, offset in onCardOffsetChange?(surfaceID, offset) },
                onFocusSurface: onFocusSurface,
                onSelectCard: onSelectCard,
                onEscape: onEscape,
                onSelectableIDsChange: onSelectableIDsChange,
                onAllow: onAllow,
                onOpenApproval: onOpenApproval,
                onMergeWorktreeTask: onMergeWorktreeTask,
                onDiscardWorktreeTask: onDiscardWorktreeTask,
                onKeyCatcherReady: onKeyCatcherReady,
                onPopoverPlacementChange: onPopoverPlacementChange,
                fixtureOverride: fixtureOverride
            )
        }
    }
}
