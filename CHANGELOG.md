# Changelog

All notable changes to Agents Monitor (formerly Claude Monitor) are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.27.0] - 2026-12-31

### Added
- Choose when a pop-up tells you about a new version: when it is out, once a week or never. The menu and Settings always show it, with the changes of every version you missed.
- Drag alert pop-ups to move them, or snooze an alert for 15 minutes, an hour, or four hours.
- See a summary in What’s New after catching up on two or more releases.

## [1.26.0] - 2026-12-30

### Added
- The Welcome window includes the switch to share anonymous usage data.
- The command `agents-monitor`, for the terminal, scripts and coding agents: which account has room (`agents-monitor room`), status, history, alerts, keys, totals and spend rules, and changes to accounts and settings, with `--json`. It is in the app; Settings › General › Command line shows how to put it on your path. Alerts, sending and removals are protected until you allow commands to change them. Sign-ins and keys stay in the app, and no command shows them.
- Settings › Accounts can export and import the account list with a preview and Undo Import. Sign-ins stay on each computer. Agents Monitor and AgentsSessionHopper each use their own file.
- Settings › API Keys › New keys start with: choose whether keys that appear later in OpenRouter or Anthropic show, count in the Total, stay visible when collapsed and show in the menu bar. A new key that starts hidden is mentioned until you show it or keep it hidden. Keys you already have stay as they are.

### Fixed
- A bug report or feature request you have typed but not sent is back when you open the window again after a quit, an update or a crash. It is kept only on this Mac.
- Two accounts whose names differ only at the end can be told apart in the popover: the name column uses the room the bars can spare, and a name that is still too long is cut in the middle.
- An OpenRouter key that was missing from the list for a while, or that comes back after you disconnect and connect again, keeps its name and switches.

## [1.25.2] - 2026-12-29

### Fixed
- Long titles in alert pop-ups can be read: a closed row in a group shows two lines, an opened row and a single pop-up show all of it. The arrow is there only when opening a row shows more.
- Quitting Agents Monitor while it renews a login it keeps itself, or while the Keychain is locked for a moment, no longer costs you that login: the app waits for the new one (80 seconds at most) and tries again to save it. An update waits until it is saved.
- A new account is no longer missing when you quit just as its sign-in is being saved.
- Quitting during a browser sign-in stops it and cleans up its temporary files. Older leftovers of a sign-in that was cut short are cleaned up when the app starts.
- A Gemini check that ends after you removed the account no longer counts as a usage check.

## [1.25.1] - 2026-12-28

### Fixed
- No more "96% used" alert for a limit that has just started again at 0%.
- A limit that moves around its alert line, such as 79% and 80%, alerts once instead of each time it comes back.
- While Anthropic asks the app to wait, the card says so and shows the numbers as last known, with their real time.
- Extra usage spent while "Notify when extra usage starts" was off is no longer reported as "just used" when you turn it on again.
- An OpenRouter "last hour" or "last 24 hours" rule no longer counts money spent long before, when the Mac slept or the app was closed.
- An OpenRouter rule for all keys no longer alerts a second time after one key couldn't be read for a moment.
- **Disconnect…** on Settings › Anthropic API asks first, as the OpenRouter keys do.
- Removing an account asks first, and says so when its saved login can't be deleted.
- A login that Agents Monitor keeps itself no longer gets lost when the Keychain can't save it or Anthropic answers slowly, and is renewed when Anthropic refuses it early.
- "Credentials expired" shows only when Anthropic really refuses the login. When its servers are down, the card keeps your last numbers.
- An own login that is gone or locked shows **Sign in again…** on its card.
- A pasted login is checked first: one that another account or Claude Code on this Mac already uses, or an incomplete one in place of a good one, is refused with the reason.
- After you sign in as someone else, the old numbers no longer show under the new login. Two profile folders with the same name no longer mix their numbers.
- A Mac clock that was wrong for a while no longer stops checks, graphs and alerts after it is set right.
- A new account or sign-in gets its numbers at once instead of after up to 10 minutes.
- The ntfy token stays when Settings › Alerts can't read it for a moment.
- **Add Account…** in the empty popover opens Settings on Accounts.
- A spend alert takes only a normal amount. One like "inf" kept later changes from being saved.

## [1.25.0] - 2026-12-27

### Added
- **Gemini accounts.** Settings › Accounts › **+** › **Gemini Account…** shows Google's plan limits for its Antigravity tools, for Gemini models and for Claude and GPT models, with reset times, graphs, alerts and the menu-bar number. It needs Google's `agy` tool, installed and signed in once. Chats in the Gemini app have their own limit, which only that app shows.
- **More from OpenAI accounts.** Each says what its numbers cover (Chat, Codex, Skydive) and, when OpenAI sends them, shows limits for one model or feature, a workspace limit, credits left and saved limit resets. The new limits are in graphs and alerts too.

### Changed
- **A new look** for the popover, alerts and windows, light and dark. The popover opens with one sentence ("3 of 5 have room") and a ring of how your accounts stand. A Capsule alert has a pin that keeps it open. The narrowest popover is now 420 pt.
- Settings has its pages in a sidebar and can be made taller. Every setting keeps its name, place and value.
- Codex accounts are now called OpenAI accounts, since their limits cover ChatGPT chat too. Names, history and settings stay.
- An OpenAI card shows only the limits its plan has.

### Fixed
- The Guide and What's New windows use the app's colours again.
- A Codex plan with only a weekly limit showed it as "Session, 5h". It now shows as a week, and a monthly limit shows "Month".

## [1.24.1] - 2026-12-25

### Fixed
- Maintenance release: small internal fixes, nothing changes in how you use the app.

## [1.24.0] - 2026-12-22

### Added
- Every OpenRouter and Anthropic API key now has three switches: **Show** (hide a key you don't want to see), **In Total** (leave a key out of the totals) and **Show when collapsed** (keep it visible while its section is collapsed). Right-click a key in the popover to change them on the spot.
- **Custom totals**: name a group of keys, from OpenRouter, Anthropic or both, and see its spend for today, this week and this month. Click a total to see which keys it adds up.
- A **Totals** section at the top of the key sections shows the Total of all counted keys of both providers, then your custom totals.
- Settings › **API Keys**: one table of all your keys with their switches (select several keys to change them together, or tick **Show**, **In Total** or **Collapsed** above the table to switch all the keys the provider tab and filter leave listed), and the list of custom totals with an editor for each.
- Settings › API Keys › **Anthropic key spend** picks what Anthropic API key rows show: the last 30 days (as before) or today, this week and this month on the UTC calendar, like OpenRouter keys.
- Settings › Accounts › **+** › **Claude Account…** lists every Claude Code profile folder on this Mac (`~/.claude`, `~/.claude-*`) with what it needs: **Add** when Claude Code keeps that folder's login fresh, **Sign In…** when it doesn't (a profile that runs on a `setup-token` or API key), or both when the saved login has expired and it can't tell which. Sign In opens your browser, and Agents Monitor keeps that login fresh itself (it refuses a sign-in whose account it can't check, and signing in as an own login that is already in the list updates it (from **Sign In to Another Account…** it asks first, "A new account" being the default), and a sign-in or **Add** for a folder asks whether it belongs to an own login whose email Agents Monitor doesn't know yet (picking one updates it instead of adding a twin); if a sign-in can't finish after its window closed or the browser is in front, Agents Monitor tells you in an alert). No more throwaway logins, Terminal commands or pasted JSON. **Other Folder…** covers profiles kept elsewhere.
- An account whose login ran out (an own login, or a Claude Code login that Claude Code no longer refreshes, e.g. a `setup-token` profile) gets **Sign in again…** in the popover and in Settings; the account keeps its history and becomes an own login (for an own login, pasting a login from another machine still works there). Right-click **Sign In Again…** is on every Claude account.
- Right-click an own-login account › **Use Claude Code's Login Instead…** switches it to a profile folder whose login Claude Code keeps fresh, but only after that folder's login has read usage once; otherwise the account keeps its own login. History and settings stay, and the own login stays in the Keychain until you remove the account.

### Changed
- The Settings window is wider, so every pane's icon shows in its toolbar instead of the last ones hiding behind ».
- OpenRouter keys now collapse and expand in place, like the Anthropic API section. Keys you had placed on the More page appear in the expanded OpenRouter section; the More page now holds accounts only. Where a key shows is set in Settings › API Keys instead of Settings › OpenRouter.
- Settings › Accounts says what each account reads: **Claude Code login** (read from the profile folder) or **Own login** (Agents Monitor's own sign-in), instead of Local / Remote. Pasting a login from another machine is now **+** › **Claude Account from Another Mac…**.
- Usage data (when on) also says how the app was installed (Homebrew or download), Sparkle's update settings, launches and whether the last run quit normally, how often the Guide and What's New are opened, and every Look and placement choice (sizes only as default or changed; never account names, keys or usage). README › Privacy lists every field.

### Fixed
- Extra usage that is switched on but has run out of credit now shows **Off · out of credits** instead of a plain **Off**, so it no longer looks switched off.
- After a limit resets, the next check comes about 15 seconds later (and at least 3 minutes after the last check) instead of up to a whole check interval later, so a reset 5-hour limit shows its new number within minutes rather than sitting at its old 100% with "not started" or "resets in 0m" for up to 10 minutes.
- An account entry Agents Monitor can't read no longer costs the whole account list, and an unreadable list is backed up before it is replaced at launch.
- Removing a Claude account also deletes the login Agents Monitor kept for it in the Keychain.
- A Claude Code login whose Keychain item holds only MCP logins now shows **Not logged in** with **Sign in again…**, instead of old numbers with no warning.

## [1.23.2] - 2026-12-15

### Changed
- The Ko-fi card closes by itself when a call starts (it asks again in 2 weeks), so it never sits over a call.
- What's New now ends with a "Fixes in this update" page that lists the bug fixes of each release, starting with the fixes from 1.23.1.

## [1.23.1] - 2026-12-14

### Fixed
- The collapsed Anthropic API section in the popover no longer draws the 30-day graph flush under its header: collapsed shows the header, the keys you pinned, "N more" and the total; the graph opens with the key list, with space above and below it.

## [1.23.0] - 2026-12-14

### Added
- Settings › Appearance: choose how the menu bar and the popover look — card sizes and spacing, bar style and colour, where and how reset times show, the warning level for colours (alerts keep their own), what an open card shows, the mark style, and which account the menu-bar number follows. Restore Defaults brings back the tuned look.
- The Anthropic API section in the popover shows spend per day for the last 30 days as a graph, with today and the daily average; the per-key list opens when you expand the section.
- When several alerts are stacked in one pop-up, the header's button is now Dismiss All (it was Close All) and clears every alert, including those behind "+N more"; each row also has its own X, visible without opening the row. Dismissing the last one closes the pop-up.
- An open Claude account card lists its claude.ai limit resets (claude.ai › Settings › Usage, such as a free Fable reset): how many are left and when each expires. While one can be used now, it says "Run /limit-reset in Claude Code on this profile".
- Click an API key (Anthropic API section, OpenRouter keys on the popover and the More page) to open it in place into a card, like an account card: its spend per day for the last 30 days as a graph, the model split, and what each API says about the key. Anthropic: key hint and status, cost per day, tokens and list-price cost per model (the usage report has no request counts). OpenRouter (managed keys): all-time spend, requests, prompt, completion and reasoning tokens, and spend per model. A key added on its own, or an API that did not answer, says what is missing instead of drawing an empty graph. One key card is open at a time (Settings › Appearance › One open card at a time) and all close when the popover hides.

### Changed
- The popover is back to one card per account (the 1.19 look, refined): a provider stripe, the name, and small 5h, 7d and per-model bars with the reset time under each. Bars stay grey until 75%, then orange; red at the limit. Click a card to open its details in place — every limit with its reset date and pace, History, and extra usage with its spend graph; every open card closes when the popover closes. The account menu and the account pages are gone.
- The popover is 500 pt wide and darker in dark mode.
- The menu bar shows one mark per account (a small bar that fills up, green, orange, red) and one number: by default the account with the most room. The per-account letters ("c 52% · c2 12%") and the per-model and "Show percent" switches are gone; the Number for picker and the other choices are in Settings › Appearance. Existing "Show percent" and "Usage dot" choices carry over.

### Fixed
- Everything you opened in the popover now closes when it hides: the Anthropic API section stayed open from one visit to the next (and across relaunches); it and the API key cards now collapse together with the account cards.
- The popover's scroll bar is a thin overlay scroller that shows only while you scroll, not the wide grey bar macOS draws when a mouse is connected.
- The popover could open empty, with only its header and footer (1.22.1): the account list took whatever height the menu-bar window first offered it, which can be none. It now always takes its own height, up to a maximum height, and scrolls past that.
- Update windows opened from the popover (Check for Updates…) now close it right away, like every other window opened from it.
- The popover now closes itself on any click outside it, when Settings or another window opens, and when you switch apps. It reopens on the main page with every card closed and no filter or graph range left changed.

## [1.22.1] - 2026-12-14

### Fixed

- The All accounts popover rows are no longer squeezed: when the window was shorter than its content, every row shrank to 26 pt and each reset time touched the next row's pill. Rows keep their full height with a clear gap, and a window that is too short scrolls instead.

## [1.22.0] - 2026-12-14

### Added

- The All accounts popover shows when each limit resets, under every 5h, 7d and Fable pill: a countdown for 5h ("2h 14m"), day and time for the week limits ("Thu 14:00"). A blocked account shows its return time in red.

## [1.21.1] - 2026-12-13

### Added

- Every pop-up now shows the app's icon and name at its top left, so you can tell which app it comes from.

### Fixed

- The bug report's title hint no longer shows another app's example.

### Changed
- The daily usage report also says which of my other apps are installed on the same Mac (app names from a fixed list, nothing else), so I can see which apps are used together.

## [1.21.0] - 2026-12-12

### Added
- **Report a Bug…** and **Request a Feature…** in the right-click menu and the popover's ⋯ menu: write it in the app and it becomes a GitHub issue, no GitHub account needed. You choose whether to include the app and Mac details (versions, number of accounts, alerts on or off).
- Now and then, after a calm look at the popover, a small card asks whether anything is broken or missing. "Don't Ask Again" stops it for good.
- Anonymous usage data, sent once a day (app and macOS version, which features are on, counts such as alerts sent). Turn it off in Settings › General › Usage Data. Details in the README.

### Changed
- After you send a bug report, the Ko-fi card waits until the next version or 30 days.
- Tipped on Ko-fi? Add your Ko-fi name to a feature request and it goes to the front of the queue.

## [1.20.1] - 2026-12-11

### Fixed
- Settings › Alerts: **Notify when extra usage starts** can be switched off (or on) while **Alerts** is off. It was greyed out and could not be changed.

## [1.20.0] - 2026-12-11

### Changed
- A new popover, 400 pt wide. **All accounts** is a row per account with three fill pills (5h, 7d and the per-model week): monochrome below your warning level, orange with a triangle from it, red with a no-entry sign at 100%. An account that needs you shows its status in place of its pills.
- **A page per account**: click its row, pick it in the menu at the top, or step with ‹ ›. Each page shows every limit with its reset time, pace and "full in" warning, History over a day, week or month, and the account's extra usage as a bar per day or per month (from the spend in the usage history), with the Spend bar. Nothing expands in place any more.
- The footer is the update time, Refresh and a ⋯ menu with Settings…, About, Support ☕ and Quit; ⌘R, ⌘, and ⌘Q still work.
- The OpenRouter and Anthropic API sections lose their boxes, OpenRouter key rows show the key's tail ("…c3f"), and the Anthropic API list starts collapsed.
- The support card stays away on any day one of your accounts spent extra usage.
- Opening Ko-fi yourself (Settings, About, the Welcome window, the popover's ⋯ menu or the status menu) counts as support: the card stays away for 180 days, as after its own Tip button.

### Fixed
- An OpenRouter cap that resets more than a day away counts down in days and hours ("20d 9h") instead of being cut off.

### Removed
- Turning an account card over to its graphs: History is on each account's page.

## [1.19.0] - 2026-12-10

### Added
- Settings › Alert Style › Alerts in a group: **Click to expand** (the default) or **Always expanded**.

### Changed
- Several alerts at once now arrive as one group: a single card with "N alerts" and a row per alert, newest first (up to 5, then "+N more"), with the Meter bar inline. Click a row to open it in place; critical rows start open. The group grows downward from a fixed top and nothing else on screen moves. Point at it to keep it; **Close All** closes it. A single alert still shows on its own, in its style.

### Fixed
- The support card stays away for an hour after an alert even when the app restarts in that hour (for example, to install an update).

### Removed
- The stack of toasts: an opened toast no longer pushes the ones below it down.

## [1.18.1] - 2026-12-10

### Changed
- What's New after updates is always on; the Settings switch is gone.

## [1.18.0] - 2026-12-10

### Added
- Collapse or expand the Anthropic API key list in the popover: click its header. Choose which keys stay visible while it is collapsed in Settings › Anthropic API › Show when collapsed, or right-click a key in the popover. The total still counts every key.

## [1.17.0] - 2026-12-10

### Added
- Alert toasts are now a **Meter**: the % used on a bar with your alert threshold marked, the limit, and when the window resets ("Resets 14:30 · in 1h 12m"). The level shows as a symbol and a word, never by colour alone. Extra usage on an account with a monthly cap shows **Paid usage** and the amount against the cap ("$212.40 of $800.00").
- Settings › Alert Style: pick Meter, Hairline (a flat card), Capsule (a one-line pill) or Island (a dark tab under the menu bar) for warnings and for critical alerts, with **Preview** and **Restore Defaults**. Capsule and Island open when you point at them, and an opened toast pushes the ones below it down. Alerts with no numbers to draw (OpenRouter, extra usage with no cap) show as a Capsule or a Hairline.
- Point at a toast to keep it on screen; click it to close it. VoiceOver reads each toast, its reset time included.
- Guide and What's New pages for the new styles.

### Changed
- The support card leads with the number of alerts sent, when there are any, and says that supporters' feature requests go to the front of the queue.

### Fixed
- After the Guide or What's New opens by itself, the support card stays away for a day, also across a relaunch.

## [1.16.0] - 2026-12-07

### Added
- The Agents Monitor Guide: a short paged tour of the menu bar, the popover, graphs, alerts, accounts and API spend. It opens once on a fresh install, after the Welcome window; open it any time from the menu-bar icon's right-click menu, About or Settings › General. Skip closes it on any page.
- What's New after updates: when an update brings new features, a short What's New window shows them, once. A launch at login opens nothing; the right-click menu marks "What's New in Agents Monitor" as New until you open it. Turn it off in Settings › General › Show What's New after updates.

## [1.15.0] - 2026-12-02

### Added
- Anthropic API spend: connect an Admin API key in Settings › Anthropic API and the popover shows the last 30 days of spend for every active API key in your Claude Console organization, plus any other key that spent (largest first, with a total). Actual cost comes from the Admin API cost report for days that ended more than a day ago (it fills in late); yesterday and today are an estimate from token counts at list prices, about 30 minutes behind. **Refresh** fetches it at once. Refreshed every 15 minutes.

## [1.14.1] - 2026-11-22

### Fixed
- An alert for an account with both Mac and ntfy alerts off no longer closes or delays the support card: you saw nothing, so nothing changes.

## [1.14.0] - 2026-11-22

### Added
- Settings → Alerts: an **Alerts** master switch (off silences every channel for every account) and separate **Warning alerts** / **Critical alerts** switches.

### Changed
- Settings → Accounts: "Desktop alerts" is now **Mac alerts** and also governs the toast, so each account can have Mac alerts, ntfy alerts, both or none. Before, the toast showed for every account even with desktop alerts off. The same goes for the OpenRouter **Desktop** delivery switch.

## [1.13.0] - 2026-11-19

### Fixed
- Settings → Accounts: renaming an account works. The inline name field opened without keyboard focus, so typing went to the list; rename now opens a small sheet with the name field focused (double-click an account, right-click → Rename…, or **Rename…** next to the account's Name). A blank name is ignored.

### Changed
- Settings → Accounts redesigned in the System Settings style: a list (name, login email, Local/Remote, provider badge) with + / − under it, and the selected account's options (Show in, Desktop and ntfy alerts, ntfy topic, Repaste…) below. Drag to reorder as before; right-click adds Rename…, Repaste Credentials…, Move Up / Move Down and Remove.

## [1.12.0] - 2026-11-19

### Added
- Drag accounts to reorder them in Settings → Accounts; the menu bar and panel follow that order.

### Changed
- The support card now says since when its usage checks were counted ("N usage checks since <date>").

## [1.11.0] - 2026-11-19

### Added
- Local Claude accounts show their login email next to the account name in the panel rows, the account card and Settings → Accounts (unless the name already is that email).

## [1.10.2] - 2026-11-15

### Fixed
- No longer takes focus back from another app you clicked into right after opening a window.

## [1.10.1] - 2026-11-15

### Fixed
- On macOS 14 and later, Settings, About and the Welcome window opened from the menu bar or the panel come to the front and stay there, instead of opening behind the app you were using.
- Check for Updates… brings the update window to the front.

## [1.10.0] - 2026-11-14

### Added
- Ko-fi support card: about 10 seconds after you close the popover on a calm look at your usage (every account with fresh numbers, all under your warning threshold), a small receipt card may ask for a tip. It waits until 7 days after you install or update to this version, and until Agents Monitor has made more than 2,000 usage checks (about 3 weeks of polling every 5 minutes). It asks at most 3 times a year, only when you used the Mac in the last 10 seconds, and never while you are typing, a menu or an Agents Monitor window is open, a mouse button is held down, a usage check is running, an alert fired in the last hour, the screen is locked or the microphone is in use. "Ask me in 2 weeks" snoozes it, a tip keeps it quiet for 180 days, and "Nope, don't ask again" keeps it quiet until the next major version, and for at least 90 days. A card still open when an alert fires, an Agents Monitor window or update prompt opens, or the Mac sleeps or locks, closes and counts as a snooze; one left unanswered for 5 minutes, or 2 minutes without input, fades and counts as a snooze too. The card never takes keyboard focus, and the same three choices head the right-click menu while it shows, for keyboard and VoiceOver users. Hold ⌥ in the right-click menu for "Show Support Prompt Now" to preview it. Its counts (usage checks and alerts sent, since this version) stay on your Mac, in the app's preferences; nothing is sent.

## [1.9.2] - 2026-11-04

### Added
- Right-click (or Control-click) the menu-bar icon for a menu: **Check for Updates…** (or **Install Update X.Y.Z…** once one is found), Settings, About, Support and Quit.

## [1.9.1] - 2026-11-04

### Changed
- **Check for Updates…** is also in the About window, under the version.

## [1.9.0] - 2026-11-04

### Added
- Updates from inside the app. Agents Monitor checks for a new version once a day and asks before installing it; tick "Automatically download and install updates" in that prompt to skip the question next time. Check by hand from Settings → About or the app menu (**Check for Updates…**). Updates are signed, and installing one this way needs no `xattr` step.

## [1.8.0] - 2026-11-04

### Added
- A compact popover: each account is one line with up to three meter chips, and a second line only when something needs attention. Click a row (or its chevron) to expand it into the full card with bars, pacing tick, countdowns and graphs.
- OpenRouter keys. Paste one management key in Settings > OpenRouter and every key in your workspace appears, with your credit balance; or paste single API keys. Each key shows today, this week and this month (UTC), and its cap when it has one.
- A More page inside the popover, opened from the OpenRouter row: every key that is not hidden, the balance, and any accounts you placed there. Pin a few keys to the top of the popover; the rest stay on More.
- Placement for every account, key and the balance: Menu Bar and Popover, Popover, More Page or Hidden. Hidden items still poll and alert.
- Spend alerts for OpenRouter: spend over an amount (all keys combined, each key, or one key; today, this week or this month in UTC, or the last hour or 24 hours), cap left below an amount or percent, and balance below an amount. They go out through desktop notifications, ntfy, toasts and sound, like the other alerts.

### Changed
- The popover is 460 pt wide (was 440).
- The **Menu bar** checkbox in Settings > Accounts is now a **Show in** pop-up with the four placements.

### Fixed
- A problem state (expired login, credentials to paste) takes one line in the popover, with the full hint in its tooltip and in the expanded card.

## [1.7.2] - 2026-10-30

### Fixed
- A failed refresh now says what went wrong in plain words, such as "Can't reach Anthropic: timed out", instead of an internal error code.
- After a relaunch, an account whose first refresh fails keeps showing its last known numbers, with how old they are, instead of a blank card.
- Numbers more than an hour old leave the menu bar while refreshes keep failing, because it has no room to say how old they are. The popover still shows them, with their age.

## [1.7.1] - 2026-10-30

### Fixed
- A Codex account no longer alerts at 75% when your warning threshold is higher: Codex alerts now follow only your own thresholds.

## [1.7.0] - 2026-10-30

### Added
- A welcome window on first launch (shown once after updating too, and **Welcome Guide…** in Settings > About): why Agents Monitor exists, where it lives, and the Open at Login switch.
- Opening Agents Monitor again from Applications or Raycast opens Settings, so there is a way in when the menu bar icon is hidden.
- The empty popover has an **Add Account…** button.
- Keyboard shortcuts in the popover: ⌘R Refresh, ⌘, Settings, ⌘Q Quit.

### Changed
- Settings is its own window with a toolbar of tabs, each sized to its content (Alerts and General are no longer cut off), and it shows in the Dock and ⌘-Tab while open.
- **Add Account** is one menu (Claude Code, Codex, Remote Claude) instead of three truncated buttons.
- With 5 or more accounts the popover scrolls instead of growing off the screen, so Settings and Quit stay reachable.
- Status and warning text in the popover is easier to read on the light background; only the symbols keep the orange/red colour.
- The repaste hint (the Terminal commands) can be selected and copied.

### Fixed
- Open at Login is no longer switched on by itself at first launch, and turning it off now sticks. It is a switch in the welcome window and Settings > General.
- The ntfy access token and fallback URL are saved when the Settings window is closed, not only on Return or tab change.
- The remove-account button has a name for VoiceOver and a tooltip.

## [1.6.1] - 2026-10-27

### Fixed
- No more repeated "security wants to use your confidential information" login-password prompts after updates. The keychain items Agents Monitor saves (ntfy access token and fallback URL, remote accounts) are now created through macOS's `security` tool, which every version reads silently. If you already saw the prompt for an item, click **Always Allow** once.

## [1.6.0] - 2026-10-25

### Added
- ntfy: optional access token (stored in the Keychain, sent only to your configured server) so the app can publish to a self-hosted server that requires a login.
- ntfy: optional fallback topic URL (Keychain) used when the server errors or times out.
- ntfy messages carry an `agents-monitor` tag and a short trace footer (sender, flow, event id, log hint); each send logs one `ntfy event=...` line.

## [1.5.5] - 2026-10-25

### Changed
- Releases are now signed with a stable identity, so permissions survive future updates. After this one update you may need to re-allow keychain access once (only if you added remote accounts; Claude Code and Codex accounts are unaffected).

## [1.5.4] - 2026-10-23

### Added
- About: request a feature / contribute. Two new buttons in the About window open the feature-request form and CONTRIBUTING.md; Ko-fi supporters' requests go to the front of the queue.

## [1.5.3] - 2026-10-23

### Removed
- The "ccpool switches" section and the switch markers on the graphs, together with the code that read an account-pooling script's log. Agents Monitor no longer depends on any other tool.

### Changed
- The per-account usage cache now lives in `~/Library/Caches/<bundle id>/` instead of `~/.cache/claude-pool/`. The old directory is simply no longer used.
- README and wiki: new Privacy section (what is read, what leaves the Mac, how remote accounts are stored, no affiliation with Anthropic or OpenAI).
- Test fixtures and docs use generic paths and addresses.

## [1.5.2] - 2026-10-23

### Changed
- Universal build: now runs on Intel Macs as well as Apple Silicon.
- README rewritten as a landing page with fresh screenshots (fake accounts), install one-liner and macOS 15+ first-launch steps (Open Anyway).
- Added CI, contributing guide, security policy, code of conduct and issue/PR templates; internal design docs are no longer tracked.

## [1.5.1] - 2026-10-15

### Fixed
- The footer no longer cuts the last-refresh time to "Update…": the popover is a little wider, and on a tight fit the word "Updated" is dropped before the time is.

## [1.5.0] - 2026-10-15

### Added
- **Usage graphs:** the chart button on a card turns it over to show each limit, and spend, as a graph over the last 24 hours, 7 days or 30 days. Same card, same size; the chip in its header switches the span.
- **Burn-rate warning:** a limit on track to run out before it resets shows "full in ~Xh at this pace" under its bar.
- **Usage history:** every poll is saved to `~/Library/Application Support/AgentsMonitor/history.jsonl` and kept for 90 days.
- **Account-switch markers:** when an account-pooling script (such as ccpool) writes `~/.local/state/claude-pool/events.jsonl`, its switches show as markers on the graphs (red when no account was free), and the last five appear under the cards with every account's numbers at that moment.

### Changed
- The popover is wider (420 pt), so the footer buttons no longer get cut off.

## [1.4.7] - 2026-10-03

### Changed
- Custom About window (no more clipped credits); compact Settings About tab.

## [1.4.6] - 2026-10-03

### Added
- About tab in Settings, About and Support menu items, Ko-fi support links.

## [1.4.5] - 2026-09-26

### Fixed
- Claude accounts no longer get stuck on "Usage API throttled" when other local tools poll the same account. Local accounts share one usage read through a cache file: a result under 3 minutes old is reused, and a 429 keeps every reader off the endpoint until its `Retry-After` has passed.

## [1.4.4] - 2026-09-26

### Fixed
- Claude accounts stuck on "Usage API throttled": the default account now reads whichever keychain item Claude Code keeps fresh, and an expired login token shows as "login expired" instead of being sent to the usage API.

## [1.4.3] - 2026-09-22

### Added
- App icon: amber speedometer gauge with the needle in the red (the app previously shipped with no icon).

## [1.4.2] - 2026-09-10

### Removed
- Expired-login-token notifications. They fired repeatedly while the CLI kept working; auth states no longer notify. The popover still shows the "Login token expired" status line.

## [1.4.1] - 2026-09-04

### Fixed
- The Settings button in the popover did nothing: the app is an accessory (menu-bar-only) app, so the Settings window stayed behind everything else. The button now activates the app first and then orders the window front.
- The three footer buttons now have accessibility labels (VoiceOver announced anonymous buttons).

## [1.4.0] - 2026-09-04

### Added
- Provider badge (mark plus name) on every account in the popover and in Settings → Accounts, and a stripe in the provider's color down the leading edge of popover cards.
- Settings → General → Accounts picks how much shows (icon and name, icon only, name only, or hidden) and whether it is colored, with a live preview.
- Rename any account from Settings → Accounts → Rename.

## [1.3.0] - 2026-09-04

### Added
- Codex support: any `CODEX_HOME` signed in with a ChatGPT account is discovered automatically and polled for usage (the same numbers the Codex status line shows, without a model call). The 5-hour window shows as Session, the weekly one as Week, plus the code-review cap if the plan reports one; menu-bar metrics, usage dot, pacing ticks and alerts work as for Claude accounts.
- Credentials come from `<CODEX_HOME>/auth.json`; the token is never refreshed by this app. A persistent 401 shows "run codex in this profile".

### Changed
- Renamed from Claude Monitor to Agents Monitor: app, bundle identifier, repository and Homebrew cask (`agents-monitor`). Accounts, settings and alert memory migrate automatically.

### Notes
- After upgrading from 1.2.x, remove the old `ClaudeMonitor.app` and its stale Login Items entry.

## [1.2.1] - 2026-08-21

### Fixed
- A single HTTP 429 from the usage endpoint no longer blanks an account: the last good snapshot stays on screen with a one-line note.
- The status line now says "Usage API throttled - retrying <time>" instead of "Rate limited until <time>", which read like an exhausted plan quota.

### Changed
- Fewer requests to the usage endpoint: default poll interval 180 s → 300 s, a 20 s floor between requests, and the 401 retry only spends a second request when the keychain token actually rotated.

## [1.2.0] - 2026-08-11

### Added
- Extra-usage alert: a notification the moment paid usage starts being consumed, with the amount just spent and the running monthly total.
- Configurable menu bar: which accounts appear, which value each shows (session/weekly max, session, weekly, or per-model weekly), optionally with the per-model window or the extra usage spent.
- Gradient usage dot per account (green → yellow → red); turn off percentages for a dots-only menu bar.

### Changed
- "Worst limit" is now "Session or weekly (max)": a maxed-out per-model window no longer becomes the account's headline number or drives the dot.

### Fixed
- Settings changes needed a relaunch to reach the alert engine.
- Settings and accounts could be silently reset on upgrade (strict decoding); both now decode leniently.

## [1.1.0] - 2026-08-11

### Added
- Extra-usage alert (Settings → Alerts), one alert per burst, re-armed after 30 minutes of flat spend; adding an account never alerts on past spend.

### Fixed
- Alert storm: window-roll detection now uses a 120 s tolerance, and alert de-dupe memory persists across relaunches.
- False "re-authentication needed" alerts: a single 401 now triggers a keychain re-read and one retry, and auth alerts need two consecutive failed polls.
- Settings changes needed a relaunch.
- Settings could be silently reset on upgrade; all fields now decode leniently.

## [1.0.0] - 2026-08-11

First public release (as Claude Monitor).

### Added
- macOS menu-bar monitor for Claude Code usage limits across multiple accounts: session / weekly / per-model windows, extra-usage spend, pacing ticks, desktop + ntfy + toast alerts.

### Notes
- Ad-hoc signed, not notarized: right-click → Open on first launch.

[Unreleased]: https://github.com/roypadina/AgentsMonitor/compare/v1.4.7...HEAD
[1.4.7]: https://github.com/roypadina/AgentsMonitor/compare/v1.4.6...v1.4.7
[1.4.6]: https://github.com/roypadina/AgentsMonitor/compare/v1.4.5...v1.4.6
[1.4.5]: https://github.com/roypadina/AgentsMonitor/compare/v1.4.4...v1.4.5
[1.4.4]: https://github.com/roypadina/AgentsMonitor/compare/v1.4.3...v1.4.4
[1.4.3]: https://github.com/roypadina/AgentsMonitor/compare/v1.4.2...v1.4.3
[1.4.2]: https://github.com/roypadina/AgentsMonitor/compare/v1.4.1...v1.4.2
[1.4.1]: https://github.com/roypadina/AgentsMonitor/compare/v1.4.0...v1.4.1
[1.4.0]: https://github.com/roypadina/AgentsMonitor/compare/v1.3.0...v1.4.0
[1.3.0]: https://github.com/roypadina/AgentsMonitor/compare/v1.2.1...v1.3.0
[1.2.1]: https://github.com/roypadina/AgentsMonitor/compare/v1.2.0...v1.2.1
[1.2.0]: https://github.com/roypadina/AgentsMonitor/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/roypadina/AgentsMonitor/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/roypadina/AgentsMonitor/releases/tag/v1.0.0
