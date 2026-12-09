import AppKit
import SwiftUI

// App-neutral: no app types here, so this file can be copied unchanged into a shared kit.

/// How urgent a pop-up is; each theme has one signal hue per level.
enum PopupLevel: String, CaseIterable, Sendable {
    case warning, critical
}

/// Everything a pop-up's look is made of. Shapes (PopupStyles.swift) read only these tokens, never a colour or
/// font of their own, so a new theme is one more `static let` listed in `all`.
struct PopupTheme: Identifiable {
    let id: String
    let name: String

    // Surface
    let material: SwiftUI.Material  // qualified: a host may define its own Material
    let tint: Color              // over the material
    let opaqueSurface: Color     // Increase Contrast or Reduce Transparency
    let darkSurface: Color       // shapes that are always dark (Island)
    let backdrop: Color          // what the glass sits on at its lightest/darkest: text contrast is measured here
    let shadow: Color
    let darkShadow: Color

    // Ink and edges
    let ink: Color
    let secondaryInk: Color
    let darkInk: Color           // on darkSurface
    let darkSecondaryInk: Color
    let stroke: Color            // neutral edge, never a signal hue
    let trackFill: Color         // empty part of a bar
    let strokeWidth: CGFloat
    let contrastStroke: Color    // edge under Increase Contrast
    let darkContrastStroke: Color
    let contrastStrokeWidth: CGFloat

    // Signal
    let warning: Color
    let critical: Color
    let onSignal: Color          // text on a signal fill (prominent buttons)

    // Type (nothing under 11 pt)
    let titleFont: Font          // compact rows
    let cardTitleFont: Font      // full cards
    let bodyFont: Font
    let captionFont: Font        // scale labels
    let numeralFont: Font        // the big value on a Meter
    let wordFont: Font
    let capsWordFont: Font
    let smallWordFont: Font
    let symbolFont: Font
    let smallSymbolFont: Font
    let buttonFont: Font
    let capsTracking: CGFloat

    // Controls
    let controlFill: Double      // ink opacity of a plain button
    let controlHoverFill: Double

    // Radii
    let cardRadius: CGFloat
    let pillRadius: CGFloat
    let tabRadius: CGFloat
    let openTabRadius: CGFloat
    let buttonRadius: CGFloat

    func signal(_ level: PopupLevel) -> Color { level == .critical ? critical : warning }

    /// One colour from a light/dark pair (plus optional Increase Contrast variants) that flips with the appearance.
    static func dynamic(light: NSColor, dark: NSColor, hcLight: NSColor? = nil, hcDark: NSColor? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) {
            switch $0.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua: dark
            case .accessibilityHighContrastAqua: hcLight ?? light
            case .accessibilityHighContrastDarkAqua: hcDark ?? dark
            default: light
            }
        })
    }

    /// Navy-ink glass with deep hues in light mode and bright ones in dark (MeetAlert's values).
    static let nativeGlass = PopupTheme(
        id: "native-glass", name: "Native Glass",
        material: .regularMaterial,
        tint: dynamic(light: NSColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 0.45),
                      dark: NSColor(red: 0.05, green: 0.07, blue: 0.13, alpha: 0.55)),
        opaqueSurface: Color(nsColor: .windowBackgroundColor),
        darkSurface: .black,
        backdrop: dynamic(light: NSColor(red: 0.925, green: 0.925, blue: 0.925, alpha: 1),  // #ECECEC
                          dark: NSColor(red: 0.149, green: 0.165, blue: 0.200, alpha: 1)),  // #262A33
        shadow: .black.opacity(0.3),
        darkShadow: .black.opacity(0.45),
        ink: .primary,
        secondaryInk: .primary.opacity(0.72),   // .secondary misses 4.5:1 on the light glass
        darkInk: .white,
        darkSecondaryInk: .white.opacity(0.72),
        stroke: .primary.opacity(0.12),
        trackFill: .primary.opacity(0.12),
        strokeWidth: 1,
        contrastStroke: .primary,
        darkContrastStroke: .white,
        contrastStrokeWidth: 2,
        warning: dynamic(light: NSColor(red: 0.60, green: 0.36, blue: 0.00, alpha: 1),     // #9A5B00
                         dark: NSColor(red: 1.00, green: 0.70, blue: 0.14, alpha: 1),      // #FFB224
                         hcLight: NSColor(red: 0.48, green: 0.28, blue: 0.00, alpha: 1),   // #7A4800
                         hcDark: NSColor(red: 1.00, green: 0.78, blue: 0.39, alpha: 1)),   // #FFC864
        critical: dynamic(light: NSColor(red: 0.77, green: 0.12, blue: 0.09, alpha: 1),    // #C41E17
                          dark: NSColor(red: 1.00, green: 0.35, blue: 0.31, alpha: 1),     // #FF5A4E
                          hcLight: NSColor(red: 0.62, green: 0.08, blue: 0.06, alpha: 1),  // #9E1410
                          hcDark: NSColor(red: 1.00, green: 0.54, blue: 0.50, alpha: 1)),  // #FF8A80
        onSignal: dynamic(light: .white, dark: NSColor(red: 0.05, green: 0.07, blue: 0.13, alpha: 1)),
        titleFont: .system(size: 13, weight: .semibold),
        cardTitleFont: .system(size: 14, weight: .medium),
        bodyFont: .system(size: 12),
        captionFont: .system(size: 11),
        numeralFont: .system(size: 26, weight: .semibold),
        wordFont: .system(size: 13, weight: .semibold),
        capsWordFont: .system(size: 11, weight: .semibold, design: .rounded),
        smallWordFont: .system(size: 12, weight: .medium),
        symbolFont: .system(size: 13, weight: .semibold),
        smallSymbolFont: .system(size: 11, weight: .semibold),
        buttonFont: .system(size: 12, weight: .semibold),
        capsTracking: 0.9,
        controlFill: 0.08, controlHoverFill: 0.14,
        cardRadius: 10, pillRadius: 20, tabRadius: 16, openTabRadius: 18, buttonRadius: 7
    )

    /// Every theme: renders and the contrast test loop over this list.
    static let all: [PopupTheme] = [nativeGlass]
}

private struct PopupThemeKey: EnvironmentKey {
    static let defaultValue = PopupTheme.nativeGlass
}

extension EnvironmentValues {
    var popupTheme: PopupTheme {
        get { self[PopupThemeKey.self] }
        set { self[PopupThemeKey.self] = newValue }
    }
}
