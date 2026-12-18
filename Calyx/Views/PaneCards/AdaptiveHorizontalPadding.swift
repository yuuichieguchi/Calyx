import CoreGraphics
import Foundation

struct HorizontalPadding: Sendable, Equatable {
    let left: CGFloat
    let right: CGFloat

    static let zero = HorizontalPadding(left: 0, right: 0)
    static let ghosttyDefault = HorizontalPadding(left: 2, right: 2)

    var total: CGFloat { left + right }
}

enum AdaptiveHorizontalPadding {
    static let adaptiveFloor: CGFloat = 8
    static let minUsableTerminalWidth: CGFloat = 40

    static func needsAdaptivePadding(_ configured: HorizontalPadding) -> Bool {
        configured.left > adaptiveFloor || configured.right > adaptiveFloor
    }

    static func ghosttyBakedPadding(for configured: HorizontalPadding) -> HorizontalPadding {
        needsAdaptivePadding(configured)
            ? .zero
            : HorizontalPadding(left: max(0, configured.left), right: max(0, configured.right))
    }

    static func effectivePadding(
        configured: HorizontalPadding,
        paneWidth: CGFloat,
        tabWidth: CGFloat
    ) -> HorizontalPadding {
        let left = max(0, configured.left)
        let right = max(0, configured.right)
        let paneW = max(0, paneWidth)
        let tabW = max(paneW, tabWidth)
        let sanitized = HorizontalPadding(left: left, right: right)

        let raw: HorizontalPadding
        if !needsAdaptivePadding(sanitized) {
            raw = sanitized
        } else {
            let lostWidth = max(0, tabW - paneW)
            if lostWidth == 0 {
                raw = sanitized
            } else {
                let minLeft = min(left, adaptiveFloor)
                let minRight = min(right, adaptiveFloor)
                let reducibleLeft = max(0, left - minLeft)
                let reducibleRight = max(0, right - minRight)
                let reducibleTotal = reducibleLeft + reducibleRight
                let remainingReducible = max(0, reducibleTotal - lostWidth)

                if reducibleTotal > 0 {
                    let leftShare = reducibleLeft / reducibleTotal
                    let effLeft = (minLeft + remainingReducible * leftShare).rounded()
                    let effRight = (minRight + remainingReducible * (1 - leftShare)).rounded()
                    raw = HorizontalPadding(left: effLeft, right: effRight)
                } else {
                    raw = sanitized
                }
            }
        }

        let maxTotal = max(0, paneW - min(paneW, minUsableTerminalWidth))
        if raw.total > maxTotal, raw.total > 0 {
            let scale = maxTotal / raw.total
            let clampedLeft = (raw.left * scale).rounded(.down)
            let clampedRight = min((raw.right * scale).rounded(.down), max(0, maxTotal - clampedLeft))
            return HorizontalPadding(left: clampedLeft, right: clampedRight)
        }
        return raw
    }

    static func appKitInsets(
        configured: HorizontalPadding,
        ghosttyBaked: HorizontalPadding,
        paneWidth: CGFloat,
        tabWidth: CGFloat
    ) -> HorizontalPadding {
        let effective = effectivePadding(configured: configured, paneWidth: paneWidth, tabWidth: tabWidth)
        let extraLeft = max(0, effective.left - max(0, ghosttyBaked.left))
        let extraRight = max(0, effective.right - max(0, ghosttyBaked.right))
        let paneW = max(0, paneWidth)
        let maxTotal = max(0, paneW - min(paneW, 1))
        let total = extraLeft + extraRight

        if total > maxTotal, total > 0 {
            let scale = maxTotal / total
            let clampedLeft = (extraLeft * scale).rounded(.down)
            let clampedRight = min((extraRight * scale).rounded(.down), max(0, maxTotal - clampedLeft))
            return HorizontalPadding(left: clampedLeft, right: clampedRight)
        }
        return HorizontalPadding(left: extraLeft, right: extraRight)
    }

    static func initialSizeExtraWidth(
        configured: HorizontalPadding,
        ghosttyBaked: HorizontalPadding
    ) -> CGFloat {
        max(0, max(0, configured.left) - max(0, ghosttyBaked.left))
            + max(0, max(0, configured.right) - max(0, ghosttyBaked.right))
    }
}
