import CoreGraphics
import Testing
@testable import Calyx

@Suite("AdaptiveHorizontalPadding Tests")
struct AdaptiveHorizontalPaddingTests {

    @Test("Default and small paddings are non-adaptive and kept in Ghostty")
    func smallPaddingsAreNotAdaptive() {
        for value in [0, 2, 8] {
            let padding = HorizontalPadding(left: CGFloat(value), right: CGFloat(value))
            #expect(!AdaptiveHorizontalPadding.needsAdaptivePadding(padding))
            #expect(AdaptiveHorizontalPadding.ghosttyBakedPadding(for: padding) == padding)
            #expect(AdaptiveHorizontalPadding.effectivePadding(configured: padding, paneWidth: 500, tabWidth: 1400) == padding)
        }
    }

    @Test("Padding exceeding floor on either side triggers adaptive behavior and zeros Ghostty baked padding")
    func asymmetricOverFloorIsAdaptive() {
        let padding = HorizontalPadding(left: 12, right: 0)
        #expect(AdaptiveHorizontalPadding.needsAdaptivePadding(padding))
        #expect(AdaptiveHorizontalPadding.ghosttyBakedPadding(for: padding) == .zero)
    }

    @Test("Full-width pane preserves exact configured padding")
    func fullWidthPreservesConfiguredPadding() {
        let symmetric = HorizontalPadding(left: 310, right: 310)
        #expect(AdaptiveHorizontalPadding.effectivePadding(configured: symmetric, paneWidth: 1400, tabWidth: 1400) == symmetric)

        let asymmetric = HorizontalPadding(left: 200, right: 100)
        #expect(AdaptiveHorizontalPadding.effectivePadding(configured: asymmetric, paneWidth: 1400, tabWidth: 1400) == asymmetric)

        let singleSided = HorizontalPadding(left: 300, right: 0)
        #expect(AdaptiveHorizontalPadding.effectivePadding(configured: singleSided, paneWidth: 1400, tabWidth: 1400) == singleSided)
    }

    @Test("Dock open absorbs lost width from padding to preserve text width")
    func dockOpenPreservesTextWidth() {
        let configured = HorizontalPadding(left: 310, right: 310)
        let tabWidth: CGFloat = 1400
        let paneWidth: CGFloat = 839 // 60% of 1400 minus 1pt divider

        let effective = AdaptiveHorizontalPadding.effectivePadding(
            configured: configured,
            paneWidth: paneWidth,
            tabWidth: tabWidth
        )

        #expect(effective.left == 30)
        #expect(effective.right == 30)
        let textWidth = paneWidth - effective.total
        #expect(abs(textWidth - 780) <= 2)
    }

    @Test("Dock drag narrower and wider adjusts padding monotonically down to floor")
    func dockDragMonotonicAndFloored() {
        let configured = HorizontalPadding(left: 310, right: 310)
        let tabWidth: CGFloat = 1400

        let dock30 = AdaptiveHorizontalPadding.effectivePadding(configured: configured, paneWidth: 979, tabWidth: tabWidth)
        let dock40 = AdaptiveHorizontalPadding.effectivePadding(configured: configured, paneWidth: 839, tabWidth: tabWidth)
        let dock50 = AdaptiveHorizontalPadding.effectivePadding(configured: configured, paneWidth: 699, tabWidth: tabWidth)

        #expect(dock30.left > dock40.left)
        #expect(dock40.left > dock50.left)
        #expect(dock50 == HorizontalPadding(left: 8, right: 8))

        // Restoring full width restores configured padding
        let restored = AdaptiveHorizontalPadding.effectivePadding(configured: configured, paneWidth: 1400, tabWidth: tabWidth)
        #expect(restored == configured)
    }

    @Test("Horizontal split floors padding at 8pt while vertical split preserves full padding")
    func splitsHorizontalAndVertical() {
        let configured = HorizontalPadding(left: 310, right: 310)
        let tabWidth: CGFloat = 1400

        let halfSplit = AdaptiveHorizontalPadding.effectivePadding(configured: configured, paneWidth: 699.5, tabWidth: tabWidth)
        #expect(halfSplit == HorizontalPadding(left: 8, right: 8))

        let threeWay = AdaptiveHorizontalPadding.effectivePadding(configured: configured, paneWidth: 466, tabWidth: tabWidth)
        #expect(threeWay == HorizontalPadding(left: 8, right: 8))

        let verticalSplit = AdaptiveHorizontalPadding.effectivePadding(configured: configured, paneWidth: 1400, tabWidth: tabWidth)
        #expect(verticalSplit == configured)
    }

    @Test("Asymmetric padding preserves reducible ratio and keeps zero side at zero")
    func asymmetricPaddingPreservesRatio() {
        let asymmetric = HorizontalPadding(left: 200, right: 100)
        let docked = AdaptiveHorizontalPadding.effectivePadding(configured: asymmetric, paneWidth: 1200, tabWidth: 1400)
        // Reducible: left = 192, right = 92 (total 284). Lost 200 -> remaining 84.
        // leftShare = 192/284 (~0.676), effLeft = 8 + 57 = 65, effRight = 8 + 27 = 35
        #expect(docked.left > docked.right)
        #expect(abs((docked.left - 8) / (docked.right - 8) - (192.0 / 92.0)) < 0.15)

        let singleSided = HorizontalPadding(left: 300, right: 0)
        let singleSidedDocked = AdaptiveHorizontalPadding.effectivePadding(configured: singleSided, paneWidth: 1200, tabWidth: 1400)
        #expect(singleSidedDocked.right == 0)
        #expect(singleSidedDocked.left == 100)
    }

    @Test("Extreme narrow panes clamp padding so usable width remains positive")
    func extremeNarrowPaneSafetyClamp() {
        let configured = HorizontalPadding(left: 310, right: 310)

        let pane50 = AdaptiveHorizontalPadding.effectivePadding(configured: configured, paneWidth: 50, tabWidth: 1400)
        #expect(50 - pane50.total >= 40)

        let pane20 = AdaptiveHorizontalPadding.effectivePadding(configured: configured, paneWidth: 20, tabWidth: 1400)
        #expect(pane20 == .zero)

        let pane0 = AdaptiveHorizontalPadding.effectivePadding(configured: configured, paneWidth: 0, tabWidth: 1400)
        #expect(pane0 == .zero)
    }

    @Test("appKitInsets handles live-reload transitions between baked and configured padding")
    func appKitInsetsLiveReloadTransitions() {
        // Old surface had 2,2 baked in Ghostty, user reloads config to 310,310
        let configuredBig = HorizontalPadding(left: 310, right: 310)
        let bakedSmall = HorizontalPadding(left: 2, right: 2)

        let fullInsets = AdaptiveHorizontalPadding.appKitInsets(
            configured: configuredBig,
            ghosttyBaked: bakedSmall,
            paneWidth: 1400,
            tabWidth: 1400
        )
        #expect(fullInsets == HorizontalPadding(left: 308, right: 308))

        let dockedInsets = AdaptiveHorizontalPadding.appKitInsets(
            configured: configuredBig,
            ghosttyBaked: bakedSmall,
            paneWidth: 839,
            tabWidth: 1400
        )
        #expect(dockedInsets == HorizontalPadding(left: 28, right: 28))

        // Zero-baked surface receives non-adaptive 12 ->Wait: 12 > 8 is adaptive; test 6 (<=8) and 0
        let zeroBaked = HorizontalPadding.zero
        let reloadedSix = HorizontalPadding(left: 6, right: 6)
        #expect(
            AdaptiveHorizontalPadding.appKitInsets(
                configured: reloadedSix,
                ghosttyBaked: zeroBaked,
                paneWidth: 800,
                tabWidth: 1400
            ) == HorizontalPadding(left: 6, right: 6)
        )

        #expect(
            AdaptiveHorizontalPadding.appKitInsets(
                configured: .zero,
                ghosttyBaked: zeroBaked,
                paneWidth: 800,
                tabWidth: 1400
            ) == .zero
        )
    }

    @Test("initialSizeExtraWidth computes unbaked padding width")
    func initialSizeExtraWidthMatchesUnbakedPadding() {
        #expect(
            AdaptiveHorizontalPadding.initialSizeExtraWidth(
                configured: HorizontalPadding(left: 310, right: 310),
                ghosttyBaked: .zero
            ) == 620
        )
        #expect(
            AdaptiveHorizontalPadding.initialSizeExtraWidth(
                configured: HorizontalPadding(left: 2, right: 2),
                ghosttyBaked: HorizontalPadding(left: 2, right: 2)
            ) == 0
        )
    }
}
