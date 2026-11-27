
import AppKit
import SwiftUI
import Testing
@testable import Calyx

@Suite("GlassTheme chromeTintOpacity Tests")
struct GlassThemeTests {


    @Test("chromeTintOpacity returns 0.20 for zero input")
    func chromeTintOpacity_atZero() {
        let result = GlassTheme.chromeTintOpacity(for: 0.0)
        #expect(result == 0.20)
    }

    @Test("chromeTintOpacity returns 0.76 for default (0.7)")
    func chromeTintOpacity_atDefault() {
        let result = GlassTheme.chromeTintOpacity(for: 0.7)
        #expect(abs(result - 0.76) < 0.01)
    }

    @Test("chromeTintOpacity returns 1.00 for max (1.0)")
    func chromeTintOpacity_atMax() {
        let result = GlassTheme.chromeTintOpacity(for: 1.0)
        #expect(result == 1.00)
    }


    @Test("chromeTintOpacity clamps negative input to 0.20")
    func chromeTintOpacity_clampNegative() {
        let result = GlassTheme.chromeTintOpacity(for: -0.5)
        #expect(result == 0.20)
    }

    @Test("chromeTintOpacity clamps above-one input to 1.00")
    func chromeTintOpacity_clampAboveOne() {
        let result = GlassTheme.chromeTintOpacity(for: 1.5)
        #expect(result == 1.00)
    }
}


@Suite("GlassTheme Theme Color Derivation")
struct GlassThemeColorDerivationTests {


    private func components(of color: NSColor) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        let converted = color.usingColorSpace(.sRGB) ?? color
        return (converted.redComponent, converted.greenComponent, converted.blueComponent)
    }

    private func isNeutral(_ color: NSColor, threshold: CGFloat = 0.05) -> Bool {
        let converted = color.usingColorSpace(.sRGB) ?? color
        return converted.saturationComponent < threshold
    }


    @Test("chromeTint with Original preset produces a dark blue tint")
    func chromeTintOriginalPreset() {
        let baseColor = ThemeColorPreset.original.color
        let tint = GlassTheme.chromeTint(for: baseColor, glassOpacity: 0.7)
        let (r, g, b) = components(of: tint)
        #expect(b > r, "Blue component should exceed red for original blue tint")
        #expect(b > g, "Blue component should exceed green for original blue tint")
    }

    @Test("chromeTint with Red preset produces a dark red tint")
    func chromeTintRedPreset() {
        let redColor = NSColor(red: 0.3, green: 0.02, blue: 0.02, alpha: 1.0)
        let tint = GlassTheme.chromeTint(for: redColor, glassOpacity: 0.7)
        let (r, g, b) = components(of: tint)
        #expect(r > g, "Red component should exceed green for red tint")
        #expect(r > b, "Red component should exceed blue for red tint")
    }


    @Test("atmosphereTop with Original preset returns a blue-ish color")
    func atmosphereTopOriginalPreset() {
        let baseColor = ThemeColorPreset.original.color
        let top = GlassTheme.atmosphereTop(for: baseColor, glassOpacity: 0.7)
        let (r, _, b) = components(of: top)
        #expect(b > r, "Blue should exceed red for original atmosphere top")
    }

    @Test("atmosphereTop with Ghostty preset returns a neutral color")
    func atmosphereTopGhosttyPreset() {
        let baseColor = ThemeColorPreset.ghostty.color
        let top = GlassTheme.atmosphereTop(for: baseColor, glassOpacity: 0.7)
        #expect(
            isNeutral(top),
            "Ghostty atmosphere top should be neutral (saturation < 0.05)"
        )
    }


    @Test("atmosphereBottom with Black preset returns a neutral color")
    func atmosphereBottomBlackPreset() {
        let baseColor = ThemeColorPreset.black.color
        let bottom = GlassTheme.atmosphereBottom(for: baseColor, glassOpacity: 0.7)
        #expect(
            isNeutral(bottom),
            "Black atmosphere bottom should be neutral (saturation < 0.05)"
        )
    }


    @Test("accentGradient with Original preset returns a colored result")
    func accentGradientOriginalPreset() {
        let baseColor = ThemeColorPreset.original.color
        let accent = GlassTheme.accentGradient(for: baseColor)
        let converted = accent.usingColorSpace(.sRGB) ?? accent
        let saturation = converted.saturationComponent
        #expect(
            saturation > 0.01,
            "Original accent gradient should have visible color (saturation \(saturation))"
        )
    }

    @Test("accentGradient with Gray preset returns a neutral result")
    func accentGradientGrayPreset() {
        let baseColor = ThemeColorPreset.gray.color
        let accent = GlassTheme.accentGradient(for: baseColor)
        #expect(
            isNeutral(accent),
            "Gray accent gradient should be neutral (saturation < 0.05)"
        )
    }
}


@Suite("GlassTheme reducedTransparencyFill")
struct GlassThemeReducedTransparencyFillTests {

    private let tolerance: CGFloat = 0.005

    private func hsba(of color: NSColor) -> (h: CGFloat, s: CGFloat, b: CGFloat, a: CGFloat) {
        let c = color.usingColorSpace(.sRGB) ?? color
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return (h, s, b, a)
    }

    private func rgba(of color: NSColor) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        let c = color.usingColorSpace(.sRGB) ?? color
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b, a)
    }

    @Test("fill is fully opaque")
    func fillIsOpaque() {
        let input = NSColor(srgbRed: 0.1, green: 0.2, blue: 0.4, alpha: 0.3)
        let fill = GlassTheme.reducedTransparencyFill(for: input)
        #expect(abs(rgba(of: fill).a - 1.0) < tolerance)
    }

    @Test("saturated input preserves hue, saturation, brightness")
    func saturatedPreservesHSB() {
        let input = NSColor(srgbRed: 0.1, green: 0.2, blue: 0.4, alpha: 1.0)
        let out = hsba(of: GlassTheme.reducedTransparencyFill(for: input))
        #expect(abs(out.h - 0.6111) < tolerance)
        #expect(abs(out.s - 0.75) < tolerance)
        #expect(abs(out.b - 0.4) < tolerance)
        #expect(abs(out.a - 1.0) < tolerance)
    }

    @Test("neutral input yields zero saturation with brightness preserved")
    func neutralDesaturates() {
        let input = NSColor(srgbRed: 0.5, green: 0.5, blue: 0.51, alpha: 1.0)
        let fill = GlassTheme.reducedTransparencyFill(for: input)
        let out = hsba(of: fill)
        #expect(out.s < tolerance)
        #expect(abs(out.b - 0.51) < tolerance)
        let (r, g, b, a) = rgba(of: fill)
        #expect(abs(r - 0.51) < tolerance)
        #expect(abs(g - 0.51) < tolerance)
        #expect(abs(b - 0.51) < tolerance)
        #expect(abs(a - 1.0) < tolerance)
    }

    @Test("fill equals chromeTint at glassOpacity 1.0", arguments: [
        NSColor(srgbRed: 0.1, green: 0.2, blue: 0.4, alpha: 1.0),
        NSColor(srgbRed: 0.5, green: 0.5, blue: 0.51, alpha: 1.0),
        NSColor(srgbRed: 0.3, green: 0.02, blue: 0.02, alpha: 0.5),
        ThemeColorPreset.original.color,
    ])
    func matchesChromeTintAtFullOpacity(input: NSColor) {
        let fill = rgba(of: GlassTheme.reducedTransparencyFill(for: input))
        let tint = rgba(of: GlassTheme.chromeTint(for: input, glassOpacity: 1.0))
        #expect(abs(fill.r - tint.r) < tolerance)
        #expect(abs(fill.g - tint.g) < tolerance)
        #expect(abs(fill.b - tint.b) < tolerance)
        #expect(abs(fill.a - tint.a) < tolerance)
    }

    @Test("Original preset fill does not prefer dark text")
    func originalPresetPrefersLightText() {
        let fill = GlassTheme.reducedTransparencyFill(for: ThemeColorPreset.original.color)
        #expect(ColorLuminance.prefersDarkText(for: fill) == false)
        let (r, g, b, a) = rgba(of: fill)
        #expect(abs(r - 5.0 / 255.0) < tolerance)
        #expect(abs(g - 13.0 / 255.0) < tolerance)
        #expect(abs(b - 28.0 / 255.0) < tolerance)
        #expect(abs(a - 1.0) < tolerance)
    }
}

@Suite("GlassTheme isInactiveWindowChrome")
struct GlassThemeInactiveWindowChromeTests {

    @Test("window with an attached key sheet (.active) is not inactive")
    func windowWithAttachedSheetIsNotInactive() {
        #expect(GlassTheme.isInactiveWindowChrome(.active) == false)
    }

    @Test("key window is not inactive")
    func keyWindowIsNotInactive() {
        #expect(GlassTheme.isInactiveWindowChrome(.key) == false)
    }

    @Test("inactive window is inactive")
    func inactiveWindowIsInactive() {
        #expect(GlassTheme.isInactiveWindowChrome(.inactive) == true)
    }
}

extension GlassThemeTests {

    private func borderHSBA(of color: NSColor) -> (h: CGFloat, s: CGFloat, b: CGFloat, a: CGFloat) {
        let c = color.usingColorSpace(.sRGB) ?? color
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return (h, s, b, a)
    }

    private func contrastRatio(_ first: NSColor, _ second: NSColor) -> CGFloat {
        let l1 = ColorLuminance.relativeLuminance(first)
        let l2 = ColorLuminance.relativeLuminance(second)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    private func hueDistance(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        let d = abs(a - b).truncatingRemainder(dividingBy: 1)
        return min(d, 1 - d)
    }

    private func color(hue: CGFloat, saturation: CGFloat, brightness: CGFloat) -> NSColor {
        NSColor(hue: hue, saturation: min(max(saturation, 0), 1), brightness: min(max(brightness, 0), 1), alpha: 1)
    }

    private func distance(_ s1: CGFloat, _ b1: CGFloat, _ s2: CGFloat, _ b2: CGFloat) -> CGFloat {
        ((s1 - s2) * (s1 - s2) + (b1 - b2) * (b1 - b2)).squareRoot()
    }

    @Test("contrastColor at the card border threshold on every fixed preset is opaque, keeps hue, does not gain saturation or lose brightness, and reaches the minimum contrast", arguments: ThemeColorPreset.allCases.filter { $0 != .custom })
    func contrastColor_presets(preset: ThemeColorPreset) {
        let theme = preset.color
        let border = opaqueContrast(for: theme)
        let t = borderHSBA(of: theme)
        let o = borderHSBA(of: border)
        #expect(ColorLuminance.contrastRatio(border, theme) >= GlassTheme.cardBorderMinimumContrast)
        #expect(abs(o.a - 1) < 0.01)
        if t.s >= 0.05 {
            #expect(hueDistance(o.h, t.h) < 0.01)
        }
        #expect(o.s <= t.s + 0.02)
        #expect(o.b >= t.b - 0.02)
    }

    @Test("contrastColor at the card border threshold on every fixed preset is the nearest point in saturation-brightness space reaching the minimum contrast", arguments: ThemeColorPreset.allCases.filter { $0 != .custom })
    func contrastColor_isNearestFeasiblePoint(preset: ThemeColorPreset) {
        let theme = preset.color
        let t = borderHSBA(of: theme)
        let o = borderHSBA(of: opaqueContrast(for: theme))
        let isNeutral = t.s < 0.05
        let hue = isNeutral ? 0 : t.h
        let d = distance(o.s, o.b, t.s, t.b)
        let step: CGFloat = 0.04
        if d > step {
            let closerS = isNeutral ? 0 : o.s + step * (t.s - o.s) / d
            let closerB = o.b + step * (t.b - o.b) / d
            let closer = color(hue: hue, saturation: closerS, brightness: closerB)
            #expect(ColorLuminance.contrastRatio(closer, theme) < GlassTheme.cardBorderMinimumContrast)
        }
        let diagonal = step / CGFloat(2).squareRoot()
        let offsets: [(CGFloat, CGFloat)] = [
            (step, 0), (-step, 0), (0, step), (0, -step),
            (diagonal, diagonal), (diagonal, -diagonal), (-diagonal, diagonal), (-diagonal, -diagonal),
        ]
        for (ds, db) in offsets {
            let probeS = isNeutral ? 0 : min(max(o.s + ds, 0), 1)
            let probeB = min(max(o.b + db, 0), 1)
            let probe = color(hue: hue, saturation: probeS, brightness: probeB)
            if ColorLuminance.contrastRatio(probe, theme) >= GlassTheme.cardBorderMinimumContrast {
                #expect(distance(probeS, probeB, t.s, t.b) >= d - 0.005)
            }
        }
    }

    @Test("contrastColor at the card border threshold on black is a lighter neutral gray with the minimum contrast")
    func contrastColor_black() {
        let theme = NSColor(red: 0, green: 0, blue: 0, alpha: 1)
        let border = opaqueContrast(for: theme)
        let o = borderHSBA(of: border)
        #expect(o.s < 0.01)
        #expect(abs(o.a - 1) < 0.01)
        #expect(ColorLuminance.contrastRatio(border, theme) >= GlassTheme.cardBorderMinimumContrast)
        #expect(o.b > 0)
    }

    @Test("contrastColor at the card border threshold on white moves darker with the minimum contrast")
    func contrastColor_white() {
        let theme = NSColor(red: 1, green: 1, blue: 1, alpha: 1)
        let border = opaqueContrast(for: theme)
        let o = borderHSBA(of: border)
        #expect(ColorLuminance.contrastRatio(border, theme) >= GlassTheme.cardBorderMinimumContrast)
        #expect(abs(o.a - 1) < 0.01)
        #expect(o.b < 1)
    }

    @Test("contrastColor at the card border threshold on mid gray reaches the minimum contrast")
    func contrastColor_midGray() {
        let theme = NSColor(white: 0.5, alpha: 1)
        let border = opaqueContrast(for: theme)
        #expect(ColorLuminance.contrastRatio(border, theme) >= GlassTheme.cardBorderMinimumContrast)
        #expect(abs(borderHSBA(of: border).a - 1) < 0.01)
    }

    @Test("contrastColor at the card border threshold on a bright saturated color keeps hue and reaches the minimum contrast")
    func contrastColor_brightSaturated() {
        let theme = NSColor(hue: 0.15, saturation: 0.9, brightness: 0.95, alpha: 1)
        let border = opaqueContrast(for: theme)
        let o = borderHSBA(of: border)
        #expect(ColorLuminance.contrastRatio(border, theme) >= GlassTheme.cardBorderMinimumContrast)
        #expect(abs(o.a - 1) < 0.01)
        #expect(hueDistance(o.h, 0.15) < 0.01)
    }

    @Test("contrastColor at the card border threshold on the blue preset keeps the blue hue with nonzero saturation and the minimum contrast")
    func contrastColor_blueKeepsHue() {
        let theme = ThemeColorPreset.blue.color
        let border = opaqueContrast(for: theme)
        let o = borderHSBA(of: border)
        #expect(hueDistance(o.h, 0.667) < 0.01)
        #expect(ColorLuminance.contrastRatio(border, theme) >= GlassTheme.cardBorderMinimumContrast)
        #expect(o.s > 0)
    }

    @Test("cardBorder is deterministic")
    func cardBorder_deterministic() {
        let theme = ThemeColorPreset.purple.color
        let first = borderHSBA(of: GlassTheme.cardBorder(for: theme))
        let second = borderHSBA(of: GlassTheme.cardBorder(for: theme))
        #expect(first.h == second.h)
        #expect(first.s == second.s)
        #expect(first.b == second.b)
        #expect(first.a == second.a)
    }

    @Test("cardBorder minimum contrast is 2.0")
    func cardBorder_minimumContrastIsTwo() {
        #expect(GlassTheme.cardBorderMinimumContrast == 2.0)
    }

    @Test("contrastColor at the card border threshold on the original preset matches the previous hairline strength")
    func contrastColor_matchesPreviousHairlineStrength() {
        let theme = ThemeColorPreset.original.color
        let ratio = ColorLuminance.contrastRatio(opaqueContrast(for: theme), theme)
        #expect(abs(ratio - GlassTheme.cardBorderMinimumContrast) <= 0.05)
    }

    private func opaqueContrast(for theme: NSColor) -> NSColor {
        GlassTheme.contrastColor(for: theme, minimumContrast: GlassTheme.cardBorderMinimumContrast)
    }

    private func rgba(of color: NSColor) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        let c = color.usingColorSpace(.sRGB)!
        return (c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
    }

    private func composite(_ overlay: NSColor, over base: NSColor) -> NSColor {
        let o = rgba(of: overlay)
        let t = rgba(of: base)
        return NSColor(
            srgbRed: o.a * o.r + (1 - o.a) * t.r,
            green: o.a * o.g + (1 - o.a) * t.g,
            blue: o.a * o.b + (1 - o.a) * t.b,
            alpha: 1
        )
    }

    private static let translucentBorderThemes: [NSColor] =
        ThemeColorPreset.allCases.filter { $0 != .custom }.map(\.color)
        + [NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), NSColor(white: 0.5, alpha: 1)]

    @Test("cardBorder composited over the theme equals the opaque contrast color per channel", arguments: translucentBorderThemes)
    func cardBorder_compositeEqualsOpaqueContrastColor(theme: NSColor) {
        let blended = rgba(of: composite(GlassTheme.cardBorder(for: theme), over: theme))
        let opaque = rgba(of: opaqueContrast(for: theme))
        #expect(abs(blended.r - opaque.r) <= 0.004)
        #expect(abs(blended.g - opaque.g) <= 0.004)
        #expect(abs(blended.b - opaque.b) <= 0.004)
    }

    @Test("cardBorder is translucent with every channel inside the sRGB gamut", arguments: translucentBorderThemes)
    func cardBorder_isTranslucentAndInGamut(theme: NSColor) {
        let c = rgba(of: GlassTheme.cardBorder(for: theme))
        #expect(c.a > 0)
        #expect(c.a < 1)
        for channel in [c.r, c.g, c.b] {
            #expect(channel >= -0.0001)
            #expect(channel <= 1.0001)
        }
    }

    @Test("cardBorder alpha is minimal so at least one channel reaches the gamut boundary", arguments: translucentBorderThemes)
    func cardBorder_alphaIsMinimal(theme: NSColor) {
        let c = rgba(of: GlassTheme.cardBorder(for: theme))
        let reachesBoundary = [c.r, c.g, c.b].contains { abs($0) <= 0.004 || abs($0 - 1) <= 0.004 }
        #expect(reachesBoundary)
    }

    private static let cardFillThemes: [NSColor] =
        ThemeColorPreset.allCases.filter { $0 != .custom }.map(\.color)
        + [NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)]

    @Test("cardFill composited over the theme reaches the fill minimum contrast", arguments: cardFillThemes)
    func cardFill_compositeReachesMinimumContrast(theme: NSColor) {
        let blended = composite(GlassTheme.cardFill(for: theme), over: theme)
        #expect(ColorLuminance.contrastRatio(blended, theme) >= GlassTheme.cardFillMinimumContrast - 1e-3)
    }

    @Test("cardFill composited over the theme equals the opaque fill contrast color per channel", arguments: cardFillThemes)
    func cardFill_compositeEqualsOpaqueContrastColor(theme: NSColor) {
        let blended = rgba(of: composite(GlassTheme.cardFill(for: theme), over: theme))
        let opaque = rgba(of: GlassTheme.contrastColor(for: theme, minimumContrast: GlassTheme.cardFillMinimumContrast))
        #expect(abs(blended.r - opaque.r) <= 0.004)
        #expect(abs(blended.g - opaque.g) <= 0.004)
        #expect(abs(blended.b - opaque.b) <= 0.004)
    }

    @Test("cardFill alpha and channels lie inside [0, 1]", arguments: cardFillThemes)
    func cardFill_isInGamut(theme: NSColor) {
        let c = rgba(of: GlassTheme.cardFill(for: theme))
        for value in [c.r, c.g, c.b, c.a] {
            #expect(value >= -0.0001)
            #expect(value <= 1.0001)
        }
    }

    @Test("cardFill lightens dark themes", arguments: [
        NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), ThemeColorPreset.original.color,
    ])
    func cardFill_lightensDarkThemes(theme: NSColor) {
        let blended = composite(GlassTheme.cardFill(for: theme), over: theme)
        #expect(ColorLuminance.relativeLuminance(blended) > ColorLuminance.relativeLuminance(theme))
    }

    @Test("cardFill darkens white")
    func cardFill_darkensWhite() {
        let theme = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let blended = composite(GlassTheme.cardFill(for: theme), over: theme)
        #expect(ColorLuminance.relativeLuminance(blended) < ColorLuminance.relativeLuminance(theme))
    }

    @Test("cardBorder equals translucentContrast at the border threshold", arguments: ThemeColorPreset.allCases.filter { $0 != .custom })
    func cardBorder_equalsTranslucentContrast(preset: ThemeColorPreset) {
        let theme = preset.color
        #expect(GlassTheme.cardBorder(for: theme) == GlassTheme.translucentContrast(for: theme, minimumContrast: GlassTheme.cardBorderMinimumContrast))
    }

    @Test("cardFill equals translucentContrast at the fill threshold", arguments: ThemeColorPreset.allCases.filter { $0 != .custom })
    func cardFill_equalsTranslucentContrast(preset: ThemeColorPreset) {
        let theme = preset.color
        #expect(GlassTheme.cardFill(for: theme) == GlassTheme.translucentContrast(for: theme, minimumContrast: GlassTheme.cardFillMinimumContrast))
    }

    @Test("cardFill minimum contrast is above 1 and below the border minimum contrast")
    func cardFill_minimumContrastIsSubtlerThanBorder() {
        #expect(GlassTheme.cardFillMinimumContrast > 1)
        #expect(GlassTheme.cardFillMinimumContrast < GlassTheme.cardBorderMinimumContrast)
    }
}

@Suite("GlassTheme Sheet Tint")
struct GlassThemeSheetTintTests {

    private static let themeColors: [NSColor] = [
        ThemeColorPreset.black.color,
        ThemeColorPreset.gray.color,
        ThemeColorPreset.blue.color,
        ThemeColorPreset.purple.color,
        ThemeColorPreset.original.color,
        NSColor.white,
    ]

    @Test("sheetTintColor matches inactiveOverlayColor component-wise", arguments: themeColors)
    func sheetTintColorMatchesInactiveOverlayColor(themeColor: NSColor) {
        let sheet = GlassTheme.sheetTintColor(for: themeColor).usingColorSpace(.sRGB)!
        let overlay = GlassTheme.inactiveOverlayColor(for: themeColor).usingColorSpace(.sRGB)!
        #expect(abs(sheet.redComponent - overlay.redComponent) <= 0.001)
        #expect(abs(sheet.greenComponent - overlay.greenComponent) <= 0.001)
        #expect(abs(sheet.blueComponent - overlay.blueComponent) <= 0.001)
        #expect(abs(sheet.alphaComponent - 1.0) <= 0.001)
    }

    @Test("sheetTintColor is neutral for black, gray and white themes", arguments: [
        ThemeColorPreset.black.color, ThemeColorPreset.gray.color, NSColor.white,
    ])
    func sheetTintColorNeutral(themeColor: NSColor) {
        let sheet = GlassTheme.sheetTintColor(for: themeColor).usingColorSpace(.sRGB)!
        #expect(sheet.saturationComponent <= 0.001)
    }

    @Test("sheetTintOpacity equals chromeTintOpacity", arguments: [0.0, 0.5, 0.7, 1.0])
    func sheetTintOpacityMatchesChromeTintOpacity(glassOpacity: Double) {
        #expect(GlassTheme.sheetTintOpacity(for: glassOpacity) == GlassTheme.chromeTintOpacity(for: glassOpacity))
    }

    @Test("sheetGlass is the untinted clear glass")
    func sheetGlassIsClear() {
        #expect(GlassTheme.sheetGlass == Glass.clear)
    }
}
