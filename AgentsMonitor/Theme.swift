import AppKit
import SwiftUI

/// One dynamic colour from a light/dark pair (plus optional Increase Contrast variants), so every Color
/// below flips with the appearance automatically.
func dyn(light: NSColor, dark: NSColor, hcLight: NSColor? = nil, hcDark: NSColor? = nil) -> Color {
    Color(nsColor: NSColor(name: nil) {
        switch $0.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
        case .darkAqua: dark
        case .accessibilityHighContrastAqua: hcLight ?? light
        case .accessibilityHighContrastDarkAqua: hcDark ?? dark
        default: light
        }
    })
}

/// The Ko-fi card's and the toasts' colours (MeetAlert's "Native Glass" Theme values).
enum Theme {
    /// Card base tint over .regularMaterial. Navy-ink, not neutral black.
    static let ink = dyn(light: NSColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 0.45),
                         dark: NSColor(red: 0.05, green: 0.07, blue: 0.13, alpha: 0.55))
    static let kofi = dyn(light: NSColor(red: 0.78, green: 0.19, blue: 0.18, alpha: 1),   // #C8302D
                          dark: NSColor(red: 1.00, green: 0.37, blue: 0.36, alpha: 1),    // #FF5E5B
                          hcLight: NSColor(red: 0.64, green: 0.14, blue: 0.13, alpha: 1), // #A32320
                          hcDark: NSColor(red: 1.00, green: 0.53, blue: 0.51, alpha: 1))  // #FF8783
    /// Ink text on the bright dark-mode fill, white on the deep light-mode fill.
    static let onSignal = dyn(light: .white, dark: NSColor(red: 0.05, green: 0.07, blue: 0.13, alpha: 1))

    /// Alert hues (MeetAlert's imminent / started). Deep in light mode, bright in dark; light contrast is
    /// measured on #ECECEC (the Increase Contrast fill), dark on ink.
    static let warning = dyn(light: NSColor(red: 0.60, green: 0.36, blue: 0.00, alpha: 1), // #9A5B00  4.6:1 on #ECECEC
                             dark: NSColor(red: 1.00, green: 0.70, blue: 0.14, alpha: 1),  // #FFB224 10.1:1 on ink
                             hcLight: NSColor(red: 0.48, green: 0.28, blue: 0.00, alpha: 1), // #7A4800
                             hcDark: NSColor(red: 1.00, green: 0.78, blue: 0.39, alpha: 1))  // #FFC864
    static let critical = dyn(light: NSColor(red: 0.77, green: 0.12, blue: 0.09, alpha: 1),  // #C41E17  5.0:1 on #ECECEC
                              dark: NSColor(red: 1.00, green: 0.35, blue: 0.31, alpha: 1),   // #FF5A4E  5.5:1 on ink
                              hcLight: NSColor(red: 0.62, green: 0.08, blue: 0.06, alpha: 1), // #9E1410
                              hcDark: NSColor(red: 1.00, green: 0.54, blue: 0.50, alpha: 1))  // #FF8A80

    static let strokeWidth: CGFloat = 1   // hairline edge (2 under Increase Contrast)
}
