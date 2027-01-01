<div align="center">

<img src="AgentsMonitor/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" alt="Agents Monitor icon" width="128">

# Agents Monitor

### Watch your coding agents' usage limits from the menu bar — before you hit them.

A tiny native macOS menu-bar app that polls the usage endpoints **Claude Code** and **Codex**
use themselves, for **any number of accounts of either** on this Mac (or pasted in from another
machine), plus your **Gemini** (Antigravity) limits and the spend of your **OpenRouter** and **Anthropic API** keys, and alerts you — desktop notification,
in-app toast with sound, and [ntfy](https://ntfy.sh) push to your phone — before a session, weekly,
or spend limit runs out from under you.

[![macOS](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Universal](https://img.shields.io/badge/universal-Apple%20Silicon%20%7C%20Intel-lightgrey)](#requirements)
[![Release](https://img.shields.io/github/v/release/roypadina/AgentsMonitor)](https://github.com/roypadina/AgentsMonitor/releases/latest)
[![Swift](https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white)](https://swift.org)
[![Homebrew](https://img.shields.io/badge/brew-roypadina%2Ftap-FBB040?logo=homebrew&logoColor=white)](https://github.com/roypadina/homebrew-tap)
[![Website](https://img.shields.io/badge/website-apps.roypadina-2F62E6)](https://apps.roypadina.synology.me/apps/agents-monitor/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg?logo=opensourceinitiative&logoColor=white)](LICENSE)
[![Ko-fi](https://img.shields.io/badge/Ko--fi-support-F16061?logo=ko-fi&logoColor=white)](https://ko-fi.com/roypadina)

<br>

<img src="docs/demo.gif" alt="Agents Monitor in action: a usage mark per account and one number in the menu bar, a click opens the popover with a card per account, a card opens in place with its limits, History and extra usage, Week redraws the History graphs, and a toast warns when Codex crosses its limit." width="720">

```bash
brew install --cask roypadina/tap/agents-monitor
```

<br>

<img src="docs/screenshots/popover.png" alt="Agents Monitor popover: four Claude accounts, an OpenAI account marked Chat, Codex and a Gemini account as cards with small 5h, 7d and per-model bars and the reset time under each, bars orange from the warning level and red at 100%, one expired login, then the collapsed OpenRouter section with the balance, two keys showing today, week and month spend, a count of the other keys and the Total." width="500">

</div>

---

## What it shows

Per account, straight from the provider's own usage endpoint — the same data behind `/usage` in
Claude Code and the status line in Codex:

- **Session** (5-hour window), **Week**, **Week · Fable** (and any future limit bucket —
  rendering is generic, so new buckets show up automatically, no update needed). OpenAI accounts
  show the windows their plan has (5 hours, week or month) and limits for one model, a workspace limit,
  credits left and saved limit resets when OpenAI sends them. **ChatGPT chat, Codex and Skydive** share one
  allowance on some plans: it shows once, with what it covers under the account's name. A **Gemini**
  account shows Google's Antigravity limits, for Gemini models and for Claude and GPT models. The Gemini
  app's own chat limit is shown only in that app.
- **Extra-usage spend this month** (`$728.60 / $800.00 · 91%`) — Claude accounts only; OpenAI
  reports a remaining credit balance rather than an amount spent, so there is nothing
  honest to show as spend
- Severity at a glance — grey below your warning level (75% by default), orange from it, red at
  the limit; VoiceOver always says the level, and warning signs can be turned on — a **pacing
  tick** on each open limit (where an even burn rate would put you right now), and a "resets in
  2h 14m" countdown
- **Details in the card** — click an account's card to open it in place: its limits with pace and
  reset dates, **History** graphs over a day, week or month, its **extra usage** per day or per
  month, and any claude.ai limit resets left. Every open card closes when the popover closes.
  Every poll is kept in `~/Library/Application Support/AgentsMonitor/history.jsonl` for 90 days
  <br><img src="docs/screenshots/graphs.png" alt="An open card: Session, Week and Week · Fable with bars, pace ticks and reset dates, History graphs with Day, Week and Month, and extra usage as a bar per day with the Spend bar." width="500">
- **Notification History** (⌘Y) in the popover’s More menu and the menu-bar icon’s right-click menu. Open an entry to see when it appeared, whether you snoozed or closed it, and whether the phone send succeeded.
- A **"full in ~7h at this pace"** warning under any limit that will run out before it resets at
  the current burn rate
- A **provider badge** on every account — the agent's mark plus its name, in its own color (in
  the popover, the mark before the account name). Settings → General → Accounts picks
  how much shows (icon and name, icon only, name only, hidden) and whether it's colored. The
  color stays on the badge and the account's mark: bars and menu-bar marks mean *severity*, so tinting those by
  provider would read as a health signal
- **A card per account**: three small bars (`5h`, `7d`, `F`) with the percent and, under each,
  when that limit resets (a countdown for 5h, day and time for the week limits; red when you are
  blocked), its status in place of the bars when it needs you, and a click to open it
- **OpenRouter keys**: paste one management key and every key in your workspace appears with the
  credit balance, or paste single keys. Today / week / month spend (OpenRouter's UTC calendar),
  caps, a section that collapses and expands in place, and **spend alerts** ("all keys over $20 this week",
  "each key over $5 in the last hour", "cap below 10% left", "balance below $10")
- **Anthropic API spend**: connect an Admin API key (Settings → Anthropic API) and the popover lists
  every active API key in your Claude Console organization with its last 30 days of spend: actual
  cost from the Admin API cost report for days that ended more than a day ago (it fills in late),
  plus an estimate for yesterday and today from token counts at list prices (about 30 minutes
  behind), and a total. The section starts collapsed (header, pinned keys, total); click the header to expand it: a graph of spend per day, then every key. The keys you mark
  Show when collapsed in Settings → API Keys (or right-click a key) stay visible while it is collapsed. Click a key to open it in place into a card with its 30-day spend graph and model split (OpenRouter keys the same; a pasted key with no per-day data says what is missing); one key card is open at a time and it closes when the popover hides
- **Placement** for every account: menu bar and popover, popover only, More page, or hidden
- **Key switches and custom totals** (Settings → API Keys): per OpenRouter or Anthropic key Show, In Total and Show when collapsed; custom totals add up keys from both providers, for today, this week and this month
- A **menu-bar item** with one **mark** per account (a small bar that fills with session or week
  usage, whichever is higher: green, orange from your warning level, red at the limit) and **one
  number**: by default the account with the most room. Per-model windows never feed the marks or
  the number unless you ask: with one model maxed you can still work on another. The per-account
  **Show in** pop-up picks which accounts appear; the extra usage spent (`$739`) can be added
- **Settings → Appearance**: make it yours — which account the number follows (most room, worst,
  the local Claude account or a chosen one), when it shows, the mark style, size and colour, card
  width and spacing, bar style and colour, where and how reset times show, the warning level for
  colours (alerts keep their own), and what an open card shows. Restore Defaults brings the
  tuned look back

## Command line

`agents-monitor` comes with the app, for you, your scripts and your coding agents:

```sh
agents-monitor room                 # which account has room, and how much
agents-monitor status --json        # every account, its limits and reset times
agents-monitor history work --since 7d --every day
agents-monitor settings set app.pollSeconds 180
agents-monitor --help
```

Settings → General → **Command line** says whether your shell finds it, and copies the line that links it if not. The app does the
work: commands talk to the running app, and with the app closed they show its last numbers and change nothing. Turning alerts on or off,
changing alert limits, spend rules or where alerts are sent, and removing things need **Let commands change protected settings** in the same
place. Signing in, keys and ntfy topics stay in the app, and commands show at most whether they are set. The
[User Guide](docs/USER-GUIDE.md#command-line) has every command.

## Accounts

Drag rows in Settings → Accounts (or right-click → **Move Up** / **Move Down**) to set the order the
menu bar and popover use.

- **Claude, local** — any `CLAUDE_CONFIG_DIR` already logged in on this Mac (`~/.claude`,
  `~/.claude-work`, …). Auto-discovered straight from the keychain, and labeled using the
  email/org in `~/.claude*/.claude.json`; that login email (for `~/.claude`, also `~/.claude.json`) shows next to the account name (unless the
  name is the email) in its open card in the popover and in Settings → Accounts. Tokens are read fresh from the keychain on every poll
  and **never refreshed by this app** — refreshing would burn Claude Code's single-use refresh
  token and force that profile into `/login`.
- **OpenAI, local** — any `CODEX_HOME` signed in with a ChatGPT account (`~/.codex`,
  `~/.codex-work`, …), discovered the same way and labeled with the address in the stored token
  claims. Credentials come from `<CODEX_HOME>/auth.json`, not the keychain, so there is no
  consent prompt to work around. Same no-refresh rule and same reason: OpenAI rotates the
  refresh token on use, so spending it would force `codex login`. An api-key-only login has no
  plan usage behind it and is skipped.
- **Gemini** — added by hand (Settings → Accounts → **+** → **Gemini Account…**), never discovered.
  Google's own command-line tool answers: install it with `brew install --cask antigravity-cli`, sign in
  once with `agy login`, and Agents Monitor runs `agy usage --json` at most every 10 minutes (every 2 after a failed try), for up to 30
  seconds, with the tool's self-update off for that run. It runs no other command of the tool, never the
  copy inside Gemini.app, and never sees the Google sign-in. Without the tool, only this card says "Not available".
- **Claude, own login** — for a profile Claude Code doesn't keep a `/login` for (it runs on a
  `claude setup-token`, an API key or a gateway) or an account you don't use on this Mac. Settings →
  Accounts → **+** → **Claude Account…** lists every `~/.claude*` profile folder: **Add** reads a
  folder whose login Claude Code keeps fresh; **Sign In…** opens your browser instead (Agents Monitor
  runs `claude auth login` in a throwaway folder, copies that login into its own keychain item and
  deletes the throwaway). Agents Monitor is then the only user of that login and refreshes it itself.
  When it runs out, the popover shows **Sign in again…**.
- **From another Mac** — **+** → **Claude Account from Another Mac…**, then paste the credentials
  JSON from the source machine:
  - macOS: `security find-generic-password -s "Claude Code-credentials" -w`
  - Linux: `cat ~/.claude/.credentials.json`

  Own logins are Claude-only, stored in a login-keychain item, device-only (no iCloud sync).
  One caveat for a pasted login: if the source machine's own Claude Code also refreshes that
  lineage, one side loses the race and the popover shows **Sign in again…** — see
  [the User Guide](docs/USER-GUIDE.md#own-login-accounts) for the details.

### Take your accounts to another computer

1. In Settings → Accounts, choose **Export…**. Review the names and what will be left out, then save **Agents Monitor accounts.json**.
2. Copy the file to the other computer. In Agents Monitor there, choose **Import from File…** and review the preview.
3. Choose **Import** to add the accounts. Turn on **Take over the settings too** if you want to apply the file's settings to matching accounts and the app.
4. Sign in where needed. For an own login, choose **Sign In Again…** on the account. **Undo Import…** is available in Settings → Accounts.

Account names and folders appear in the file as shown in the export preview. Sign-ins, email addresses, ntfy settings, API keys, spend settings, and history stay on the original computer. Agents Monitor opens Agents Monitor account files. AgentsSessionHopper uses its own profile file.

### Profiles that don't use `/login`

A Claude Code login account works only while Claude Code keeps that profile's `/login` fresh. If a
profile runs on a `claude setup-token` (`CLAUDE_CODE_OAUTH_TOKEN`, set by you, a wrapper, a launcher or
an account switcher), an API key or a gateway, nothing refreshes that login: the account shows **Login
token expired** although Claude Code works fine there. Agents Monitor can't use the token instead,
because the usage endpoint needs the `user:profile` scope and a `setup-token` doesn't have it.

- **API key or gateway profile:** remove the account. There are no plan limits to show.
- **`setup-token` profile:** **+** → **Claude Account…** shows **Sign In…** for it. Already added as
  a Claude Code login? Click **Sign in again…** on its card (or right-click it in Settings › **Sign In Again…**):
  the same account becomes an own login and keeps its history.


## Alerts

Fires when the **worse of** your warning/critical thresholds (default 80% / 95%) and the API's
own severity is exceeded — de-duped per limit per reset window, and a drop of 5 points below the
threshold re-arms it. The memory of what's already fired survives an app relaunch. Login problems (an
expired token, an own login that needs a new sign-in) never alert: the popover shows them
in the account's row.

There's also a dedicated **extra-usage alert**: the moment paid usage starts being consumed
(spend moves at all), you get one notification with the amount and the running monthly total —
then it stays quiet until spending pauses for 30 minutes. That's the signal that a session has
stopped being covered by your plan and started costing money. Toggle in Settings → Alerts.

**OpenRouter spend alerts** are rules you add in Settings → OpenRouter: spend over an amount (all
keys combined, each key or one key; today, this week or this month on OpenRouter's UTC calendar, or
the last hour or 24 hours as measured from the app's own polls), cap left below an amount or
percent, or the credit balance below an amount. Each rule is a warning or a critical alert, and
goes out through the same sinks as one "OpenRouter" sender.

Three sinks. Per account, **Mac alerts** switches Desktop + Toast and **ntfy alerts** switches ntfy,
so each account can have both, one, or none. Settings → Alerts adds an **Alerts** master switch and
**Warning alerts** / **Critical alerts** switches for all accounts.
- **Desktop** — a standard notification (grant permission once when macOS asks on first launch)
- **ntfy** — a JSON POST to your server/topic, priority 3 (warning) / 4 (critical); each account
  can override the default topic. Optional access token (for a self-hosted server that needs a
  login) and fallback topic URL, both kept in the macOS Keychain
- **Toast** — a floating panel that opens at the top right with a sound. Drag it to move it, or choose Snooze for 15 minutes, 1 hour, or 4 hours. By default
  a limit alert is a **Meter**: the % used on a bar with the alert threshold marked, the limit and
  when it resets; extra usage with a monthly cap shows the amount against the cap. Settings → Alert
  Style picks Meter, Hairline (a plain card), Island (the same card in colour) or Capsule
  (a short card that opens when you point at it) for warnings and for critical alerts, with Preview and Restore Defaults. Alerts with
  no numbers to draw (OpenRouter, extra usage with no cap) show as a Capsule or a Hairline. Point at
  a toast to keep it on screen; click it to close it. Two or more alerts at once arrive as one
  group: "N alerts" and a row per alert, newest first (up to 5, then "+N more"), with the bar
  inline. Click a row to open it; critical rows start open, and **Alerts in a group** in
  Settings → Alert Style can keep every row open. Point at the group to keep it; **Dismiss All**
  closes it, and each row has its own ✕. Nothing else on screen moves
- **Copy for Agent** beside Snooze copies the alert and read-only commands for an agent session you already have open.

<div align="center">
<img src="docs/screenshots/settings-accounts.png" alt="Settings, the pages in a sidebar, on Accounts: a list of accounts (Work, Personal, Side project, OpenAI) with + and − below, and the selected account's options: Name with Rename…, Show in set to Menu Bar and Popover, Mac alerts and ntfy alerts switches and the ntfy topic." width="600">
<br><br>
<img src="docs/screenshots/toasts.png" alt="Three alerts as one group, newest first: an OpenAI session warning at 80% and extra usage at $212.40 as closed rows with small bars, and a critical weekly limit at 96% open with its bar and reset time." width="420">
<br><br>
<img src="docs/screenshots/settings-openrouter.png" alt="Settings, on OpenRouter, with its groups in the sidebar: a connected management key with the balance, four keys marked Managed or Pasted, the Balance pop-up, and four spend alerts with Desktop and ntfy delivery." width="600">
<br><br>
<img src="docs/screenshots/spend-rule.png" alt="The Add Spend Alert sheet: alert when spend, cap left or balance; keys, window, amount and level." width="420">
</div>

## Requirements

macOS 14 Sonoma or later · Apple Silicon and Intel (universal binary)

Windows version: [AgentsMonitor-Windows](https://github.com/roypadina/AgentsMonitor-Windows) (no download yet)

## Install

### Homebrew (recommended)

```bash
brew install --cask roypadina/tap/agents-monitor
```

If your Homebrew asks you to trust third-party casks first: `brew trust --cask roypadina/tap/agents-monitor`.

> [!IMPORTANT]
> **Clear quarantine before the first launch, not after.** The app is signed with my own
> certificate, not notarized, and Homebrew 6 removed `--no-quarantine`, so a cask install always lands
> quarantined. Launching it in that state raises the Gatekeeper dialog whose *default button is
> **Move to Trash*** — answer it by reflex and the app is gone from `/Applications`.
>
> ```bash
> xattr -dr com.apple.quarantine "/Applications/AgentsMonitor.app"   # then launch
> ```
>
> On macOS 15 and later, right-click → Open no longer bypasses Gatekeeper. If the app was blocked,
> open **System Settings → Privacy & Security** and click **Open Anyway**.

### Manual install

Download the latest `AgentsMonitor.zip` from
[Releases](https://github.com/roypadina/AgentsMonitor/releases), unzip, and drag
`AgentsMonitor.app` into `/Applications`.

### Updating

In Settings → About → Updates, choose when a pop-up tells you about a new version: **When it is out**, **Once a week** or **Never**. A new version always shows in Settings and the menu. Turn off **Check for new versions every day** to stop the checks. Check for Updates… is also available in the About window. When an update is ready, choose Install Update from the menu to read what changed and install it. An in-app update needs no `xattr` step. Homebrew users can also run
`brew upgrade --cask agents-monitor`.

### Build from source

```bash
git clone https://github.com/roypadina/AgentsMonitor.git
cd AgentsMonitor
xcodebuild -workspace AgentsMonitor.xcworkspace -scheme AgentsMonitor \
  -configuration Release -derivedDataPath build build
cp -R build/Build/Products/Release/AgentsMonitor.app /Applications/
open /Applications/AgentsMonitor.app
```

> The download is **signed with my own certificate, not notarized** (no paid Apple Developer ID). On first
> launch macOS will refuse to open it — open **System Settings → Privacy & Security** and click
> **Open Anyway** (macOS 15+), or clear quarantine yourself:
> ```bash
> xattr -dr com.apple.quarantine "/Applications/AgentsMonitor.app"
> ```
> Every line of this app is in this repo — build it yourself if you'd rather not trust a
> prebuilt binary. See [docs/INSTALL.md](docs/INSTALL.md) for the full walkthrough, including
> first-run behavior and uninstalling.

## First launch

A welcome window explains where Agents Monitor lives and has an **Open at Login** switch. It is off
until you turn it on, turning it off sticks, and it needs the app in `/Applications`. Accounts are
found for you. No icon in the menu bar? Open Agents Monitor again from Applications or Raycast: that
opens Settings. In the popover, **⌘R** refreshes, **⌘,** opens Settings and **⌘Q** quits.
New to Agents Monitor? **Agents Monitor Guide** in the menu-bar icon's right-click menu (also in About and Settings → General)
opens a short tour. After an update with new features, a short What's New window shows them once.

## No keychain prompts

Reading another app's keychain item from an app without an Apple Developer ID normally blocks on a
consent dialog. Agents Monitor suppresses that keychain UI and falls back to Apple-signed
`/usr/bin/security`, which created Claude Code's items and passes their keychain partition check
silently — so it works headless, survives rebuilds, and never interrupts you with a password
prompt. Codex keeps its credentials in a file instead, so that path needs none of this.

The items Agents Monitor saves itself (own-login accounts, OpenRouter keys, the Anthropic Admin API key, ntfy access token and fallback URL) are
created through the same tool, so every new version reads them without a prompt too. Like Claude
Code's own credentials, they are then readable through `/usr/bin/security` by any process running
as you.

## Learn more

- [docs/INSTALL.md](docs/INSTALL.md) — install, first run, updating, uninstall
- [docs/USER-GUIDE.md](docs/USER-GUIDE.md) — every screen, every setting, ntfy setup from
  scratch, alert semantics, troubleshooting
- [Wiki](https://github.com/roypadina/AgentsMonitor/wiki) — accounts, alerts, how it works, troubleshooting, FAQ

## Build & test

```bash
swift test --package-path AgentsMonitorKit          # 273 unit tests (parsing for both providers, OpenRouter and the Anthropic Admin API, derivation, alert engine, spend rules, placement, credentials, settings, menu bar, defaults migration, usage history)
xcodebuild -workspace AgentsMonitor.xcworkspace -scheme AgentsMonitor \
  -configuration Release -derivedDataPath build build
cp -R build/Build/Products/Release/AgentsMonitor.app /Applications/
```

The only third-party code is [Sparkle](https://sparkle-project.org) for updates; the look comes from
[PadinaDesignSystem](https://github.com/roypadina/PadinaDesignSystem). All logic lives in the `AgentsMonitorKit` local SPM package,
independently testable with no keychain or network access required; the app target is thin
SwiftUI (`MenuBarExtra`).

Keychain/OAuth internals adapted from MIT-licensed [CCSeva](https://github.com/Iamshankhadeep/ccseva)
and [Claude-Usage-Tracker](https://github.com/hamed-elfayome/Claude-Usage-Tracker) (see
`docs/reference-ccsync.swift`; attribution headers in `KeychainService.swift` /
`CredentialStore.swift`).

## Debugging / logs

Everything logs to unified logging under subsystem `com.roy.agentsmonitor` (categories: `poll`,
`alerts`, `http`, `credentials`, `notify`). No tokens or credential payloads are ever logged; account display names do appear
in your local log (it never leaves this Mac).

```bash
# live tail
/usr/bin/log stream --predicate 'subsystem == "com.roy.agentsmonitor"' --level debug
# recent history (persisted store)
/usr/bin/log show --last 2h --info --debug --predicate 'subsystem == "com.roy.agentsmonitor"'
```

Alert decisions log as `eval <account>/<limit>: <pct>% level=<new> stored=<old> sameWindow=<bool>
fire=<bool>` — enough to reconstruct why any alert did or didn't fire. Alert de-dupe memory
persists across relaunches (`AgentsMonitor.alertMemory` in `defaults`); delete that key to force
a full re-alert.

Window-roll detection uses a 120s tolerance on `resets_at` because the server recomputes it on
every request (±1–2s observed) — exact comparison caused an alert on every single poll once
(351 phone pushes in 12 hours, before this was caught).

## Privacy

- **What it reads.** Your local Claude Code login (the Keychain items Claude Code created) and your
  local Codex login (`<CODEX_HOME>/auth.json`), **read-only**, only to ask each provider's own
  usage endpoint how much of your limits you have used. It never refreshes, rewrites or deletes
  those logins. It also reads the login email (`oauthAccount.emailAddress`) from each local Claude
  profile's `.claude.json` (`~/.claude.json` for `~/.claude`) to show it next to the account name;
  it is shown in the app only and never sent anywhere.
- **What leaves your Mac.** Only those usage requests: `api.anthropic.com` (Claude) and
  `chatgpt.com` (Codex), each carrying that account's own access token, and `openrouter.ai` for the OpenRouter keys you add. With a Gemini account added, Google's `agy` tool asks Google itself, with its own sign-in. With an Anthropic Admin API key connected, also `api.anthropic.com`'s Admin API (cost report, token counts and API key names). If you turn on **ntfy**,
  alert text (account name, limit, percentage) goes to the ntfy server and topic you configure.
  If update checks are enabled, the app downloads `appcast.xml` from github.com (the latest release), which sends nothing about you or your accounts.
  To stop the checks, turn off Check for new versions every day in Settings → About → Updates.
  In release builds also one anonymous usage report a day and any bug report or feature request you send from the app, through a small relay (see **Usage data** and **Bug reports and feature requests** below). Nothing else, and no third parties besides Cloudflare (the relay), [TelemetryDeck](https://telemetrydeck.com) (usage reports) and GitHub (reports you send).
- **Usage data (on by default).** Once a day Agents Monitor sends one anonymous report, so I can see which versions and features are used and what to fix next. The report never holds your account names or emails, tokens, ntfy server or topic, OpenRouter key names, config folders, or how much of your limits or spend you use. It holds:
  - a random ID made on your Mac (not tied to you, your Mac or your Apple ID), the day, the app version and build, the macOS major version (for example 27), Apple Silicon or Intel, and your language;
  - how long ago Agents Monitor was installed, in ranges (0, 1, 2–7, 8–30, 31–90, 91+ days);
  - which of my other apps are installed on this Mac: only their names, checked against a fixed list of my apps (for example MeetAlert or PullPing);
  - which features are on: booleans, choices and count ranges (0, 1–2, 3–5, 6–10, 11+), such as how many Claude, OpenAI, Gemini and own-login accounts you have, the poll interval, which alert switches are on, whether Mac alerts and phone alerts are on (and whether phone alerts use your own ntfy server, not which one), the alert style per level, whether toasts and sound are on, whether the alert thresholds are the defaults, whether grouped alerts always show expanded, the provider badge style and whether it is coloured, the menu-bar options, how many OpenRouter keys, whether an Anthropic Admin key is connected, and Open at Login; also every Look choice (card order, bar, reset, caption, chevron and mark styles, the on/off detail switches) and whether each Look size is the default or changed, how many accounts sit in each place (menu bar, popover, More, hidden) or have Mac alerts off or phone alerts on, the OpenRouter balance place and alert switches, how many keys are shown where, hidden or left out of the Total, how many spend rules (and how many are on), how many Anthropic keys are pinned, how many custom totals (shown when collapsed, mixing both providers), the Anthropic period setting, which key sections start collapsed, where new keys show and whether they count in the Total, and whether commands may change protected settings ([the full list](AgentsMonitor/UsageSettings.swift), `usageSettings()`);
  - how Agents Monitor was installed (Homebrew, downloaded into Applications, or elsewhere; found from Homebrew's folder names and links, no file is read) and its update settings (when to tell you about versions, automatic checks on or off, automatic install on or off, and whether you skipped a version);
  - counts since the last report: launches, launches after a run that did not quit normally (a crash, force quit or power loss), alerts sent, Mac and phone alerts, popover opens, manual refreshes, Settings opens, the Guide and What's New opened by you, and how each feedback and Ko-fi card was answered (a button) or dismissed.

  The complete list of fields is one function: `UsageData.report` in [UsageData.swift](AgentsMonitor/UsageData.swift). The report goes through a small relay I run on Cloudflare, which keeps a copy of each report (random ID included, no IP address) and forwards it to [TelemetryDeck](https://telemetrydeck.com) (EU-hosted, built for privacy). Neither stores your IP address. The first report waits at least 24 hours after you install or update to a version that has the switch. **Turn it off:** The Welcome window, Settings › General › Usage Data, or `defaults write com.roy.agentsmonitor usageDataEnabled -bool false`. Off deletes the random ID and any counts not yet sent, and nothing more is sent.
- **Bug reports and feature requests** you send from the app (right-click the menu-bar icon, or ⋯ in the popover, then **Report a Bug…** or **Request a Feature…**) go through the same relay and become public GitHub issues. A report holds what you type and the app and Mac details shown under the checkbox (app version and build, macOS version, Apple Silicon or Intel, how many Claude and Codex accounts, alerts on or off; ticked by default, untick to leave them out). Source builds (without the release relay) open GitHub in your browser instead and send nothing.
- **Own-login accounts.** If you sign an account in from the app (**Sign In…**, which runs Claude
  Code's own `claude auth login` in a throwaway folder that is deleted afterwards) or paste credentials
  from another machine, the app stores that login in its own device-only Keychain item (not iCloud,
  not UserDefaults, never logged). Because it owns that login, it refreshes those tokens itself by
  calling Anthropic's token endpoint (`platform.claude.com`) when they expire. Claude Code login
  accounts are never refreshed.
- **Anthropic API spend.** An Admin API key you connect (Settings › Anthropic API) is stored in the
  app's own Keychain item and sent only to `api.anthropic.com`, every 15 minutes, to read the last
  30 days of cost per API key (`/v1/organizations/analytics/cost`), recent token counts per key
  (`/v1/organizations/usage_report/messages`, priced at list prices as an estimate) and the key
  names (`/v1/organizations/api_keys`). An Admin key has full admin rights over the organization;
  the app makes only those read requests with it. The figures are shown in the app only.
- **OpenRouter.** Keys you add (a management key, pasted API keys) are stored in the app's own
  Keychain items and sent only to `openrouter.ai`, in the `Authorization` header, to read usage,
  caps and your credit balance. The app keeps the key list without secrets (names, masked labels,
  placement) in its preferences, and a 3-day spend history in
  `~/Library/Application Support/AgentsMonitor/openrouter-history.jsonl` for the last-hour and
  last-24-hours alerts. Keys are never shown in full or logged.
- **Notification history stays on this Mac.** The alert title, usage or spend line, and what happened to it live in
  `~/Library/Application Support/AgentsMonitor/notices.jsonl`. It excludes keys, tokens, ntfy topics, error text,
  and email addresses that don't appear in the alert. Choose 1–365 days in Settings › About, or clear the list in
  Notification History. Neither the history nor its retention setting is included in usage reports.
- **What it keeps on disk.** Your account list and settings in the app's preferences, a usage
  history in `~/Library/Application Support/AgentsMonitor/history.jsonl` (percentages, reset times and spend
  per account, 90 days), and a short-lived response cache in `~/Library/Caches/`.
- **Not affiliated.** Agents Monitor is an independent project, not affiliated with, endorsed by
  or sponsored by Anthropic, OpenAI, Google or OpenRouter. "Claude", "Codex", "Gemini" and the other product names are theirs. The usage
  endpoints it calls are undocumented and may change or stop working.

## Caveats

- Both usage endpoints are undocumented and unsupported by their vendors. Anthropic's needs the
  `claude-cli/…` User-Agent, and its 180s minimum poll interval comes from community-measured
  rate-limit behavior; the Codex one is `chatgpt.com/backend-api/codex/usage`, sent with the
  headers the CLI itself uses. If polling 429s, the app backs off 3 → 6 → 12 → 15 minutes per
  account.
- Weekly `resets_at` is the server's own naive rolling-window estimate — treat the countdown as
  approximate, not authoritative.
- Not sandboxed, not notarized. It reads another app's keychain item and calls undocumented
  vendor endpoints — both are why. See [Is it safe?](docs/USER-GUIDE.md#is-it-safe) in the
  user guide.

## Feature requests and contributions

Have an idea for Agents Monitor? [Request a feature](https://github.com/roypadina/AgentsMonitor/issues/new?template=feature_request.yml) and say what you're trying to do; that matters more than the exact feature. Found a bug? [Report it](https://github.com/roypadina/AgentsMonitor/issues/new?template=bug_report.yml).

Code is welcome too: small, focused pull requests, and an issue first for anything bigger. See [CONTRIBUTING.md](CONTRIBUTING.md).

Tipped on [Ko-fi](https://ko-fi.com/roypadina)? Add your Ko-fi name to the request and it goes to the front of my queue. It's a thank-you, not a purchase: no promise on what ships or when.

## More Mac apps by Roy

Free, open-source Mac menu-bar apps and terminal tools, all on one site: **[apps.roypadina.synology.me](https://apps.roypadina.synology.me/)**.

- [AgentsSessionHopper](https://apps.roypadina.synology.me/apps/agents-session-hopper/) — Profiles for Claude Code. One conversation, any of your accounts.
- [agentctl](https://apps.roypadina.synology.me/apps/agentctl/) — Find and resume any Claude Code or Codex session from one terminal menu.
- [claude-jam](https://apps.roypadina.synology.me/apps/claude-jam/) — Share one real Claude Code session with other humans.
- [PullPing](https://apps.roypadina.synology.me/apps/pullping/) — Know when your pull requests need you, across every GitHub account.
- [Agent Reminders](https://apps.roypadina.synology.me/apps/agent-reminders/) — Reminders that bring your agent sessions back (beta).

## Support

If Agents Monitor saves you from hitting a usage limit by surprise, you can support its development — it's optional and always appreciated.

Once in a while, Agents Monitor asks too. A small receipt card shows up about 10 seconds after you close the popover on a calm look at your usage, with every account under your warning threshold. It only appears after more than 2,000 usage checks (about 3 weeks), and at most 3 times a year. "Ask me in 2 weeks" snoozes it, and "Nope, don't ask again" keeps it away until the next major version. If an alert fires or an Agents Monitor window opens while the card is still open, it closes and counts as a snooze; one left unanswered for 5 minutes, or when you step away or a call starts, fades and counts as a snooze too. It never shows next to a limit, an alert or an error, or on a day one of your accounts spent extra usage, never takes keyboard focus, and its counts stay on your Mac. Tipping from the card, or opening Ko-fi from the app yourself (Settings, About, Welcome, the popover's ⋯ menu), keeps it away for 180 days.

[![Support me on Ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/roypadina)

A ⭐ on the repo helps just as much.

## License

[MIT](LICENSE) © 2026 Roy Padina — see [LICENSE](LICENSE) for the vendored-code attribution to
CCSeva and Claude-Usage-Tracker · [Support on Ko-fi ☕](https://ko-fi.com/roypadina)
