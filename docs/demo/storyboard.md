# Agents Monitor demo — storyboard (12.4 s, loops)

What it shows: how Agents Monitor works (a mark per account + one number in the menu bar; click for a card per account plus the
collapsed OpenRouter section with two keys and the Total; click a card to open it in place with its limits, History and extra usage; Day / Week / Month in
History; a second click closes the card) and why it is worth installing (it warns you before a Claude Code / Codex
limit runs out: desktop toast, notification, ntfy push).

Real code: `PopoverView` (cards, footer), `AccountCards` (cards, bars, open card), `AccountRows` (limit blocks, extra
usage), `HistoryViews` (History graphs), `OpenRouterViews`, `KeySection`, `ToastContent`, `UsageMarks` and `ProviderBadge` from `AgentsMonitor/*.swift`
compiled unchanged, together with the real `AgentsMonitorKit` (built as a static module) — the same file set `Scripts/render-screenshots`
compiles, including its `ProgressStandIn.swift`, `UpdatesStandIn.swift` and `StatusMenuStandIn.swift` stand-ins. The popover is filled through
the app's own `AppStore.shared` (accounts, states, 30 days of usage history, OpenRouter keys and snapshot); the open card and its History
span are set with `RenderHooks.expanded` / `RenderHooks.span` (dev-only switches in `HistoryViews.swift`). The status item comes from
`AppStore.menuBarModel` (the number: the account with the most room, Work at 64 %), its marks from `UsageMarks.image`. The toast alert is produced by the real `AlertEngine` (OpenAI session 74 % raises nothing, 80 %
raises the warning: the real app grades Codex "warning" from 75 %), so its title and gauge ("OpenAI — Session", 80 %) are the app's own; the
card is `ToastContent`. Click targets are measured, not guessed: the Work card is where two closed-card captures with different Work numbers differ,
the Week segment is the first band where the Day and Week open-card captures differ.
Fake data: accounts "Work" (Claude; Session 64 %, Week 41 %, no per-model week; extra usage $212.40 of $800), "Personal" (Claude; Week 93 %,
Week · Fable 84 %, both orange) and "OpenAI" (Session 74 %, Week 38 %), 30 days of generated history (session saw-tooth, weekly ramp, spend
creep; the render-screenshots generator), four OpenRouter keys ("prod-agent" with a cap and "research" shown while the section is collapsed), a $42.17
balance. Nothing reads a credential or the Keychain; the app is never launched, its views are only drawn into bitmaps.

| # | Scene | Start | Dur | What happens | Caption |
|---|-------|-------|-----|--------------|---------|
| 1 | menu bar | 0.0 | 1.6 | Menu bar only. Status item: three marks (bars that fill) + "64%" (the account with the most room). | Every account's usage sits in the menu bar |
| 2 | popover | 1.6 | 2.2 | Cursor glides to the item, click: item highlights, the real popover opens: Work, Personal (two orange bars) and OpenAI as cards with 5h / 7d / F bars, each with its reset time under it, the collapsed OpenRouter section (balance, 4 keys) with two keys, "2 more" and the Total. | A card per account, with when each limit resets |
| 3 | page | 3.8 | 2.2 | Cursor glides to the Work card, click: the card opens in place (email, Session and Week with reset dates and pace, a "full in … at this pace" line, History on Day, extra usage per day with the Spend bar). | Click a card for its details |
| 4 | span | 6.0 | 2.0 | Cursor glides to Week in History's Day / Week / Month picker, click: the graphs redraw over seven days. | History over a day, week or month |
| 5 | back | 8.0 | 2.0 | Cursor glides back to the Work card's header, click: the card closes. | Click again to close it |
| 6 | toast | 10.0 | 2.4 | Cursor clicks the desktop: popover closes at once. The next poll (5 min later) sees OpenAI at 80 %: its mark turns orange, the real toast (Meter: Warning, OpenAI — Session, 80 %, reset time) slides in from the right (0.25 s, as `ToastPanel.show`) and stays. | Warns near the limit: toast, notification, phone push |

Transitions: 0.2 s crossfade between scenes; captions fade old 0–0.12 s / new 0.12–0.35 s (never two pills at once); the last 0.2 s
dissolves into scene 1's first frame (clean loop).
Cursor: system arrow (`NSCursor.arrow`), eased glides, click = dip + white ripple; visible only while it points at something.
Render: `./render.sh` (swiftc: real AgentsMonitorKit static lib, kit + scene + the app's real view files; 30 fps frames; encode). The GIF
uses an ordered (bayer) dither: the kit's error-diffusion dither left speckle clusters on the wallpaper. The views'
`Date()` calls are pinned to the fixture anchor by a `Date.init()` shadow in `scene.swift`, but the anchor is the wall clock at launch (the
Kit's own countdowns, pace and extra usage per day read the real time), so the menu bar clock and the reset times show the render's own time
(not the house 9:41) and two renders are not byte-identical.

Approximated (not the app's own pixels): the popover sits in the kit's generic glass panel (16 pt corners, 6 pt under the bar) rather than a real
MenuBarExtra window; the toast's `.regularMaterial` renders as
flat dark gray offscreen; the status-item marks are drawn over a blank slot the kit reserves in its menu bar.
