import AppKit
import SwiftUI

/// The Ko-fi and feedback cards' own colours (shared files in every app); everything else is the design system's (AppLook.swift).
enum Theme {
    /// One colour from a light/dark pair (plus Increase Contrast variants) that flips with the appearance.
    private static func dynamic(light: NSColor, dark: NSColor, hcLight: NSColor? = nil, hcDark: NSColor? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) {
            switch $0.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua: dark
            case .accessibilityHighContrastAqua: hcLight ?? light
            case .accessibilityHighContrastDarkAqua: hcDark ?? dark
            default: light
            }
        })
    }

    /// Card base tint over .regularMaterial. Navy-ink, not neutral black.
    static let ink = dynamic(light: NSColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 0.45),
                             dark: NSColor(red: 0.05, green: 0.07, blue: 0.13, alpha: 0.55))
    static let kofi = dynamic(light: NSColor(red: 0.78, green: 0.19, blue: 0.18, alpha: 1),   // #C8302D
                              dark: NSColor(red: 1.00, green: 0.37, blue: 0.36, alpha: 1),    // #FF5E5B
                              hcLight: NSColor(red: 0.64, green: 0.14, blue: 0.13, alpha: 1), // #A32320
                              hcDark: NSColor(red: 1.00, green: 0.53, blue: 0.51, alpha: 1))  // #FF8783
    /// The feedback card's prominent buttons (≥ 4.5:1 with `onSignal` in light, dark and Increase Contrast).
    static let feedback = dynamic(light: NSColor(red: 0.04, green: 0.37, blue: 0.65, alpha: 1),   // #0B5FA5
                                  dark: NSColor(red: 0.37, green: 0.69, blue: 1.00, alpha: 1),    // #5EB1FF
                                  hcLight: NSColor(red: 0.03, green: 0.29, blue: 0.51, alpha: 1), // #084A82
                                  hcDark: NSColor(red: 0.56, green: 0.78, blue: 1.00, alpha: 1))  // #8EC8FF
    /// Ink text on the bright dark-mode fill, white on the deep light-mode fill.
    static let onSignal = dynamic(light: .white, dark: NSColor(red: 0.05, green: 0.07, blue: 0.13, alpha: 1))
}
