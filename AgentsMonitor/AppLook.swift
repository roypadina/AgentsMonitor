import AgentsMonitorKit
import PadinaDesignSystem
import SwiftUI

/// The look comes from PadinaDesignSystem: colours, type, cards, buttons, the header and the notifications. What this app draws
/// itself (bars, meters, graphs) is built from the same tokens. The accent is the package's own.
enum AppLook {
    static let theme = PDTheme()
}

extension View {
    /// The root of a window, a sheet or the popover: rounded type for the system's own controls, the accent and the system's tooltips
    /// (these windows are key while they are used). `ink`: the package's text colours too; off in Settings, whose forms keep the system's.
    @ViewBuilder func windowLook(ink: Bool = true) -> some View {
        let theme = AppLook.theme
        let base = fontDesign(.rounded).tint(theme.accent).environment(\.pdFloats, .system)
        if ink { base.foregroundStyle(theme.ink, theme.secondaryInk, theme.secondaryInk) } else { base }
    }
}

/// How the accounts stand: the header's sentence, the ring's arcs and the words beside them.
struct Standing: Equatable {
    var fix = 0, full = 0, near = 0, room = 0, waiting = 0
    var total: Int { fix + full + near + room + waiting }

    /// `level`: the popover's own thresholds (`Look.level`), so the ring and the bars agree.
    init(_ states: [AccountState], look: Look) {
        for state in states {
            switch state {
            case .ok(let s), .stale(let s, _):
                // No session, week or month limit: the fullest one there is. None at all: what else the answer says.
                guard let percent = s.blockingPercent ?? s.limits.map(\.percent).max() else {
                    if let left = s.roomOutsideLimits { if left { room += 1 } else { full += 1 } }
                    continue
                }
                switch look.level(percent) {
                case 2: full += 1
                case 1: near += 1
                default: room += 1
                }
            case .idle, .rateLimited: waiting += 1
            case .notLoggedIn, .keychainDenied, .needsReauth, .needsCredentialsRepaste, .failed: fix += 1
            }
        }
    }

    var sentence: String {
        if total == 0 { return "Agents Monitor" }
        if total == waiting { return "Getting your usage" }
        if total == 1 { return room == 1 ? "Room to work" : near == 1 ? "Nearly full" : full == 1 ? "Limit reached" : "Needs a fix from you" }
        if room == total { return "All \(total) have room" }
        if room > 0 { return "\(room) of \(total) \(room == 1 ? "has" : "have") room" }
        if near > 0 { return near == 1 ? "1 of \(total) is nearly full, none has room" : "\(near) of \(total) are nearly full" }
        return full > 0 ? "No account has room" : "Nothing to show yet"
    }

    var counts: [PDCount] { counts(narrow: false) }

    /// `narrow`: fewer words, for a popover under 460 pt.
    func counts(narrow: Bool) -> [PDCount] {
        [PDCount(.fix, full, words: "full"), PDCount(.turn, near, words: narrow ? "nearly" : "nearly full"),
         PDCount(.ready, room, words: narrow ? "free" : "with room"), PDCount(.fix, fix, words: "to fix"),
         PDCount(.quiet, waiting, words: "waiting")]
    }

    var tip: String { counts.filter { $0.count > 0 }.map { "\($0.count) \($0.words)" }.joined(separator: " · ") }
}
