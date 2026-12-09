import AppKit
import SwiftUI

/// The Ko-fi card's colours (MeetAlert's "Native Glass" values). The toasts read PopupTheme.nativeGlass.
enum Theme {
    /// Card base tint over .regularMaterial. Navy-ink, not neutral black.
    static let ink = PopupTheme.nativeGlass.tint
    static let kofi = PopupTheme.dynamic(light: NSColor(red: 0.78, green: 0.19, blue: 0.18, alpha: 1),   // #C8302D
                                         dark: NSColor(red: 1.00, green: 0.37, blue: 0.36, alpha: 1),    // #FF5E5B
                                         hcLight: NSColor(red: 0.64, green: 0.14, blue: 0.13, alpha: 1), // #A32320
                                         hcDark: NSColor(red: 1.00, green: 0.53, blue: 0.51, alpha: 1))  // #FF8783
    /// Ink text on the bright dark-mode fill, white on the deep light-mode fill.
    static let onSignal = PopupTheme.nativeGlass.onSignal
}
