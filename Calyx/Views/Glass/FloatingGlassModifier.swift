// FloatingGlassModifier.swift
// Calyx
//
// Shared modifier for floating Liquid Glass styling on tab/group items.

import SwiftUI
import AppKit

enum GlassTheme {
    static func chromeTintOpacity(for glassOpacity: Double) -> Double {
        let clamped = max(0.0, min(1.0, glassOpacity))
        return 0.20 + (clamped * 0.80)
    }

    /// Derive chrome tint from theme color.
    static func chromeTint(for themeColor: NSColor, glassOpacity: Double) -> NSColor {
        let hsb = toHSB(themeColor)
        let opacity = chromeTintOpacity(for: glassOpacity)
        if hsb.saturation < 0.05 {
            // Neutral: use brightness only
            return NSColor(hue: 0, saturation: 0, brightness: hsb.brightness, alpha: opacity)
        }
        return NSColor(hue: hsb.hue, saturation: hsb.saturation, brightness: hsb.brightness, alpha: opacity)
    }

    /// Opaque root-sheet fill used in place of the glass while Reduce Transparency is on.
    static func reducedTransparencyFill(for themeColor: NSColor) -> NSColor {
        chromeTint(for: themeColor, glassOpacity: 1.0)
    }

    /// Derive atmosphere top gradient color from theme color.
    static func atmosphereTop(for themeColor: NSColor, glassOpacity: Double) -> NSColor {
        let hsb = toHSB(themeColor)
        if hsb.saturation < 0.05 {
            let alpha = 0.28 + (max(0, min(1, glassOpacity)) * 0.64)
            return NSColor(hue: 0, saturation: 0, brightness: hsb.brightness, alpha: alpha)
        }
        return NSColor(hue: hsb.hue, saturation: hsb.saturation * 0.6, brightness: 0.84, alpha: 0.28)
    }

    /// Derive atmosphere bottom gradient color from theme color.
    static func atmosphereBottom(for themeColor: NSColor, glassOpacity: Double) -> NSColor {
        let hsb = toHSB(themeColor)
        if hsb.saturation < 0.05 {
            let alpha = 0.34 + (max(0, min(1, glassOpacity)) * 0.58)
            return NSColor(hue: 0, saturation: 0, brightness: hsb.brightness, alpha: alpha)
        }
        return NSColor(hue: hsb.hue, saturation: hsb.saturation * 0.8, brightness: 0.05, alpha: 0.34)
    }

    /// Derive accent gradient color from theme color.
    static func accentGradient(for themeColor: NSColor) -> NSColor {
        let hsb = toHSB(themeColor)
        if hsb.saturation < 0.05 {
            return NSColor(hue: 0, saturation: 0, brightness: 0, alpha: 0.0)
        }
        return NSColor(hue: hsb.hue, saturation: max(0.6, hsb.saturation), brightness: 0.8, alpha: 0.18)
    }

    static var specularStroke: Color {
        Color.white.opacity(0.24)
    }

    static let selectedPillEdge = Color.white.opacity(0.18)

    /// Whether window chrome takes its inactive-window treatment (the
    /// `GlassInactiveTintModifier` tint and the 0.5 opacity dims) in
    /// `state`. Only `.inactive` does: a window that is main but not key
    /// reports `.active` -- e.g. one whose own sheet (New Worktree Task,
    /// clipboard confirmation) is key -- and is still the active window,
    /// so it keeps its active chrome. The tint exists to offset macOS 26
    /// washing out an inactive window's glass (#44); applied to an
    /// `.active` window it darkens glass that was never washed out.
    static func isInactiveWindowChrome(_ state: ControlActiveState) -> Bool {
        state == .inactive
    }

    static let sheetGlass: Glass = .clear

    static func sheetTintColor(for themeColor: NSColor) -> NSColor {
        let hsb = toHSB(themeColor)
        let saturation = hsb.saturation < 0.05 ? 0 : hsb.saturation
        return NSColor(hue: hsb.hue, saturation: saturation, brightness: hsb.brightness, alpha: 1.0)
    }

    static func sheetTintOpacity(for glassOpacity: Double) -> Double {
        chromeTintOpacity(for: glassOpacity)
    }

    static func inactiveOverlayColor(for themeColor: NSColor) -> NSColor {
        sheetTintColor(for: themeColor)
    }

    static func inactiveOverlayOpacity(for glassOpacity: Double) -> Double {
        chromeTintOpacity(for: glassOpacity)
    }

    static func cardBorder(for themeColor: NSColor) -> NSColor {
        translucentContrast(for: themeColor, minimumContrast: cardBorderMinimumContrast)
    }

    static func cardFill(for themeColor: NSColor) -> NSColor {
        translucentContrast(for: themeColor, minimumContrast: cardFillMinimumContrast)
    }

    static func translucentContrast(for themeColor: NSColor, minimumContrast: CGFloat) -> NSColor {
        let theme = srgbComponents(themeColor)
        let contrast = srgbComponents(contrastColor(for: themeColor, minimumContrast: minimumContrast))
        let alpha = zip(contrast, theme).map(requiredAlpha).max() ?? 0
        guard alpha > 1e-6 else {
            return NSColor(srgbRed: contrast[0], green: contrast[1], blue: contrast[2], alpha: 1)
        }
        let paint = zip(contrast, theme).map { min(max($1 + ($0 - $1) / alpha, 0), 1) }
        return NSColor(srgbRed: paint[0], green: paint[1], blue: paint[2], alpha: alpha)
    }

    private static func srgbComponents(_ color: NSColor) -> [CGFloat] {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        return [srgb.redComponent, srgb.greenComponent, srgb.blueComponent]
    }

    private static func requiredAlpha(composite: CGFloat, backdrop: CGFloat) -> CGFloat {
        if composite > backdrop + 1e-6 { return (composite - backdrop) / (1 - backdrop) }
        if composite < backdrop - 1e-6 { return (backdrop - composite) / backdrop }
        return 0
    }

    static func contrastColor(for themeColor: NSColor, minimumContrast: CGFloat) -> NSColor {
        let hsb = toHSB(themeColor)
        let isNeutral = hsb.saturation < 0.05
        let origin = CardBorderPoint(
            saturation: isNeutral ? 0 : hsb.saturation,
            brightness: hsb.brightness
        )
        let isFeasible = { (point: CardBorderPoint) in
            meetsContrast(point, hue: hsb.hue, against: themeColor, minimumContrast: minimumContrast)
        }
        let best = isNeutral
            ? nearestFeasiblePoint(saturations: [0], origin: origin, isFeasible: isFeasible)
            : nearestFeasiblePointRefined(origin: origin, isFeasible: isFeasible)
        return cardBorderColor(best, hue: hsb.hue)
    }

    static let cardBorderMinimumContrast: CGFloat = 2.0
    static let cardFillMinimumContrast: CGFloat = 1.25
    private static let cardBorderSaturationSteps = 64
    private static let cardBorderRefinementSubsteps = 16
    private static let cardBorderBisectionIterations = 32

    private struct CardBorderPoint {
        let saturation: CGFloat
        let brightness: CGFloat

        func distance(to other: CardBorderPoint) -> CGFloat {
            hypot(saturation - other.saturation, brightness - other.brightness)
        }
    }

    private static func cardBorderColor(_ point: CardBorderPoint, hue: CGFloat) -> NSColor {
        NSColor(hue: hue, saturation: point.saturation, brightness: point.brightness, alpha: 1)
    }

    private static func meetsContrast(
        _ point: CardBorderPoint,
        hue: CGFloat,
        against themeColor: NSColor,
        minimumContrast: CGFloat
    ) -> Bool {
        ColorLuminance.contrastRatio(cardBorderColor(point, hue: hue), themeColor) >= minimumContrast
    }

    private static func nearestFeasiblePointRefined(
        origin: CardBorderPoint,
        isFeasible: (CardBorderPoint) -> Bool
    ) -> CardBorderPoint {
        let step = 1 / CGFloat(cardBorderSaturationSteps)
        let coarseSaturations = (0...cardBorderSaturationSteps).map { CGFloat($0) * step }
        let coarse = nearestFeasiblePoint(saturations: coarseSaturations, origin: origin, isFeasible: isFeasible)
        let fineStep = step / CGFloat(cardBorderRefinementSubsteps)
        let fineSaturations = (-cardBorderRefinementSubsteps...cardBorderRefinementSubsteps)
            .map { coarse.saturation + CGFloat($0) * fineStep }
            .filter { (0...1).contains($0) }
        let fine = nearestFeasiblePoint(saturations: fineSaturations, origin: origin, isFeasible: isFeasible)
        return fine.distance(to: origin) < coarse.distance(to: origin) ? fine : coarse
    }

    private static func nearestFeasiblePoint(
        saturations: [CGFloat],
        origin: CardBorderPoint,
        isFeasible: (CardBorderPoint) -> Bool
    ) -> CardBorderPoint {
        let achromaticExtreme = CardBorderPoint(saturation: 0, brightness: isFeasible(CardBorderPoint(saturation: 0, brightness: 1)) ? 1 : 0)
        return saturations
            .flatMap { feasibleBrightnessBoundaries(saturation: $0, origin: origin, isFeasible: isFeasible) }
            .reduce(achromaticExtreme) { $1.distance(to: origin) < $0.distance(to: origin) ? $1 : $0 }
    }

    private static func feasibleBrightnessBoundaries(
        saturation: CGFloat,
        origin: CardBorderPoint,
        isFeasible: (CardBorderPoint) -> Bool
    ) -> [CardBorderPoint] {
        func isFeasibleAt(_ brightness: CGFloat) -> Bool {
            isFeasible(CardBorderPoint(saturation: saturation, brightness: brightness))
        }
        let brightnesses: [CGFloat]
        if isFeasibleAt(origin.brightness) {
            brightnesses = [origin.brightness]
        } else {
            brightnesses = [1, 0]
                .filter { isFeasibleAt($0) }
                .map { bisectFeasibleBoundary(feasible: $0, infeasible: origin.brightness, isFeasibleAt) }
        }
        return brightnesses.map { CardBorderPoint(saturation: saturation, brightness: $0) }
    }

    private static func bisectFeasibleBoundary(
        feasible: CGFloat,
        infeasible: CGFloat,
        _ isFeasibleAt: (CGFloat) -> Bool
    ) -> CGFloat {
        var feasible = feasible
        var infeasible = infeasible
        for _ in 0..<cardBorderBisectionIterations {
            let middle = (feasible + infeasible) / 2
            if isFeasibleAt(middle) {
                feasible = middle
            } else {
                infeasible = middle
            }
        }
        return feasible
    }

    private static func toHSB(_ color: NSColor) -> (hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        let converted = color.usingColorSpace(.sRGB) ?? color
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        converted.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return (h, s, b)
    }
}

struct TabChromeModifier: ViewModifier {
    let isActive: Bool
    let cornerRadius: CGFloat
    let reduceTransparency: Bool
    let drawsEdge: Bool
    @Environment(\.controlActiveState) private var controlActiveState

    static func showsEdge(isActive: Bool, reduceTransparency: Bool, drawsEdge: Bool) -> Bool {
        isActive && !reduceTransparency && drawsEdge
    }

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.gray.opacity(isActive ? 0.15 : 0.05))
            )
        } else {
            if isActive {
                content
                    .background(
                        ZStack {
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(Color.white.opacity(0.10))
                            if Self.showsEdge(isActive: isActive, reduceTransparency: reduceTransparency, drawsEdge: drawsEdge) {
                                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                    .strokeBorder(GlassTheme.selectedPillEdge, lineWidth: 1)
                            }
                        }
                    )
                    .opacity(GlassTheme.isInactiveWindowChrome(controlActiveState) ? 0.5 : 1.0)
            } else {
                content
                    .opacity(GlassTheme.isInactiveWindowChrome(controlActiveState) ? 0.5 : 1.0)
            }
        }
    }
}

/// The atmosphere-gradient background shared by `MainContentView` and
/// `QuickTerminalContentView`: a theme-derived linear gradient with a
/// bottom-trailing radial accent, applied as a `.background` layer that
/// ignores the safe area. Renders nothing while `reduceTransparency` is
/// true. `specularStroke` adds the hairline `GlassTheme.specularStroke`
/// outline -- `MainContentView` passes `true`, `QuickTerminalContentView`
/// passes `false` for a stroke-less atmosphere.
struct GlassAtmosphereBackground: ViewModifier {
    let themeColor: NSColor
    let glassOpacity: Double
    let reduceTransparency: Bool
    let specularStroke: Bool

    func body(content: Content) -> some View {
        content.background {
            if !reduceTransparency {
                atmosphereLayer
                    .ignoresSafeArea()
            }
        }
    }

    @ViewBuilder
    private var atmosphereLayer: some View {
        let gradient = Rectangle()
            .fill(
                LinearGradient(
                    colors: [Color(nsColor: GlassTheme.atmosphereTop(for: themeColor, glassOpacity: glassOpacity)), Color(nsColor: GlassTheme.atmosphereBottom(for: themeColor, glassOpacity: glassOpacity))],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(
                RadialGradient(
                    colors: [Color(nsColor: GlassTheme.accentGradient(for: themeColor)), Color.clear],
                    center: .bottomTrailing,
                    startRadius: 20,
                    endRadius: 420
                )
            )
        if specularStroke {
            gradient.overlay(
                Rectangle()
                    .stroke(GlassTheme.specularStroke.opacity(0.30), lineWidth: 1)
            )
        } else {
            gradient
        }
    }
}

/// Overlays a theme-derived tint (hue, saturation, and brightness carried
/// through unchanged) when the window is inactive (neither key nor main;
/// see `GlassTheme.isInactiveWindowChrome`), matching Ghostty's
/// inactive-window dimming (ported from TerminalViewContainer.swift).
/// The tint renders into the modified view's own `.background`: it covers exactly
/// the host view's frame (coverage is set by what you attach it to, not by options
/// here), and the glass or flat fill it dims must be chained after it so the tint
/// sits in front of that fill, not behind it.
struct GlassThemeTintModifier: ViewModifier {
    let themeColor: NSColor
    let glassOpacity: Double

    func body(content: Content) -> some View {
        content.overlay(
            Color(nsColor: GlassTheme.sheetTintColor(for: themeColor))
                .opacity(GlassTheme.sheetTintOpacity(for: glassOpacity))
                .allowsHitTesting(false)
        )
    }
}

struct GlassInactiveTintModifier: ViewModifier {
    let themeColor: NSColor
    let glassOpacity: Double
    @Environment(\.controlActiveState) private var controlActiveState

    func body(content: Content) -> some View {
        content.background(
            Color(nsColor: GlassTheme.inactiveOverlayColor(for: themeColor))
                .opacity(GlassTheme.isInactiveWindowChrome(controlActiveState) ? GlassTheme.inactiveOverlayOpacity(for: glassOpacity) : 0)
                .allowsHitTesting(false)
        )
    }
}
