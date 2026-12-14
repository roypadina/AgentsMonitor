# Agents Monitor demo — storyboard (13.0 s, loops)

What it shows: how Agents Monitor works (dots + numbers in the menu bar; click for All accounts, a row of fill pills per account plus the
OpenRouter row and its pinned keys; click a row for that account's page with its limits, History and extra usage; Day / Week / Month in
History; the account menu at the top goes back to All accounts) and why it is worth installing (it warns you before a Claude Code / Codex
limit runs out: desktop toast, notification, ntfy push).

Real code: `PopoverView` (title row, All page, account page via `AccountDetailView`, footer), `AccountRows` (pill rows, limit blocks, extra
usage), `HistoryViews` (History graphs), `OpenRouterViews`, `ToastContent`, `UsageDot` and `ProviderBadge` from `AgentsMonitor/*.swift`
compiled unchanged, together with the real `AgentsMonitorKit` (built as a static module) — the same file set `Scripts/render-screenshots`
compiles, including its `ProgressStandIn.swift` (the repo's own offscreen stand-in for the AppKit progress bar). The popover is filled through
the app's own `AppStore.shared` (accounts, states, 30 days of usage history, OpenRouter keys and snapshot); the account page and its History
span are opened with `RenderHooks.tab` / `RenderHooks.span` (dev-only switches in `HistoryViews.swift`). Status-item text comes from
`AppStore.menuBarSegments` (joined like `MenuBarLabel.swift:19-22`; two Claude accounts share the tag "c", so the app numbers the accounts
1, 2, 3), its dots from `UsageDot.composite`. The toast alert is produced by the real `AlertEngine` (Codex session 74 % raises nothing, 80 %
raises the warning: the real app grades Codex "warning" from 75 %), so its title and gauge ("Codex — Session", 80 %) are the app's own; the
card is `ToastContent`. Click targets are measured, not guessed: the Work row is where two All captures with different Work numbers differ,
the Week segment is the first band where the Day and Week page captures differ.
Fake data: accounts "Work" (Claude; Session 64 %, Week 41 %, no per-model week so its page ends above the caption pill; extra usage $212.40 of $800), "Personal" (Claude; Week 93 %,
Week · Fable 84 %, both orange) and "Codex" (Session 74 %, Week 38 %), 30 days of generated history (session saw-tooth, weekly ramp, spend
creep; the render-screenshots generator), four OpenRouter keys ("prod-agent" with a cap and "research" pinned to the popover), a $42.17
balance. Nothing reads a credential or the Keychain; the app is never launched, its views are only drawn into bitmaps.

| # | Scene | Start | Dur | What happens | Caption |
|---|-------|-------|-----|--------------|---------|
| 1 | menu bar | 0.0 | 1.6 | Menu bar only. Status item: three usage dots + "1 64% · 2 93% · 3 74%". | Every account's usage sits in the menu bar |
| 2 | popover | 1.6 | 2.2 | Cursor glides to the item, click: item highlights, the real popover opens on All accounts: Work, Personal (two orange pills with a triangle) and Codex as pill rows under 5h / 7d / F, each with its reset time under the pill, the OpenRouter row (balance, today, 4 keys) and the two pinned keys. | A row of pills per account |
| 3 | page | 3.8 | 2.2 | Cursor glides to the Work row, click: the popover shows Work's page (title "Work" + Local capsule, Session and Week with reset times and pace, a "full in … at this pace" line, History on Day, extra usage per day with the Spend bar). | Click an account for its own page |
| 4 | span | 6.0 | 2.0 | Cursor glides to Week in History's Day / Week / Month picker, click: the graphs redraw over seven days. | History over a day, week or month |
| 5 | back | 8.0 | 2.6 | Cursor glides to the "Work" title, click: the account menu opens (All accounts, a divider, Work — 64 % checked, Personal — 93 %, Codex — 74 %); cursor moves to All accounts (highlighted), click: the popover is back on All accounts. | Pick any account, or all, at the top |
| 6 | toast | 10.6 | 2.4 | Cursor clicks the desktop: popover closes at once. The next poll (5 min later) sees Codex at 80 %: dot and number change ("3 80%"), the real toast (Meter: Warning, Codex — Session, 80 %, reset time) slides in from the right (0.25 s, as `ToastPanel.show`) and stays. | Warns near the limit: toast, notification, phone push |

Transitions: 0.2 s crossfade between scenes; captions fade old 0–0.12 s / new 0.12–0.35 s (never two pills at once); the last 0.2 s
dissolves into scene 1's first frame (clean loop).
Cursor: system arrow (`NSCursor.arrow`), eased glides, click = dip + white ripple; visible only while it points at something.
Render: `./render.sh` (swiftc: real AgentsMonitorKit static lib, kit + scene + the app's real view files; 30 fps frames; encode). The GIF
uses an ordered (bayer) dither: the kit's error-diffusion dither left speckle clusters on the wallpaper. The views'
`Date()` calls are pinned to the fixture anchor by a `Date.init()` shadow in `scene.swift`, but the anchor is the wall clock at launch (the
Kit's own countdowns, pace and extra usage per day read the real time), so the menu bar clock and the reset times show the render's own time
(not the house 9:41) and two renders are not byte-identical.

Approximated (not the app's own pixels): the popover sits in the kit's generic glass panel (16 pt corners, 6 pt under the bar) rather than a real
MenuBarExtra window; the account menu is the kit's `MenuMock` typed out from `PopoverView.titleRow` (no provider icons in its rows), drawn on a
glass panel just under the title row (the kit's `Canvas.menu` only drops menus from the menu bar); the toast's `.regularMaterial` renders as
flat dark gray offscreen; the status-item dots are drawn over a blank slot the kit reserves in its menu bar.
