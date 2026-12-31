# User Guide

## Contents

- [Menu bar](#menu-bar)
- [Popover](#popover)
- [Accounts](#accounts)
  - [Local accounts](#local-accounts)
  - [OpenAI accounts](#openai-accounts)
  - [Gemini accounts](#gemini-accounts)
  - [Own-login accounts](#own-login-accounts)
  - [Placement](#placement)
- [Anthropic API](#anthropic-api)
- [OpenRouter](#openrouter)
  - [Management key and pasted keys](#management-key-and-pasted-keys)
  - [The More page](#the-more-page)
  - [Key switches and custom totals](#key-switches-and-custom-totals)
  - [Spend alerts](#spend-alerts)
- [Alerts](#alerts)
  - [How a level is decided](#how-a-level-is-decided)
  - [De-dupe and re-arm](#de-dupe-and-re-arm)
  - [Login problems](#login-problems)
  - [Alert sinks](#alert-sinks)
- [Settings](#settings)
- [Command line](#command-line)
- [ntfy setup from zero](#ntfy-setup-from-zero)
- [Troubleshooting](#troubleshooting)
- [Logs](#logs)
- [Is it safe?](#is-it-safe)

## Menu bar

Agents Monitor lives only in the menu bar — there's no Dock icon and no main window. The item is
one **mark** per account, then **one number**, updated after every poll:

- A mark is a small bar that fills with the account's session or week usage, whichever is higher:
  green, orange from your warning level (75% by default), red at the limit. Per-model windows
  (Fable) don't count: with one model maxed you can still work on another.
- The number is one account's: by default the account with the **most room**. Settings ›
  Appearance › **Number for** can make it the worst account, the local Claude account or one you
  pick, and choose when it shows (always, only from the warning level, or never).
- macOS draws menu-bar text in one colour, so the number never changes colour; turn on **Warning
  sign before the number** for a triangle or a no-entry sign. VoiceOver reads every account's
  number and level.
- Choose which accounts appear with **Show in** (Settings › Accounts); OpenRouter keys you place
  in the menu bar follow the number as text (`o1 60%`), and **Also show extra usage spent** adds
  this month's total (`$739`).

## Popover

Click the menu bar item to open the popover: one **card** per account with a provider stripe, its
mark and name, a laptop for a login on this Mac, and three small **bars** labelled `5h` (Session),
`7d` (Week) and a model initial such as `F` (Week · Fable), each with its percent; `—` when a
Claude account has no such limit. An OpenAI account shows only the windows its plan has, and a line under its
name says what they cover ([OpenAI accounts](#openai-accounts)). Bars are grey below your warning level, orange from it and red
at the limit. Under each bar is when that limit resets: a countdown for `5h` ("2h 14m"), day and
time for `7d` and the model week ("Thu 14:00"), tinted when the limit is near or reached, and "not
started" for a window that starts with your next message. An account that needs you shows its
status in place of the bars (a login problem, an error, **Sign in again…** for expired own-login
credentials or a Claude Code login that ran out); one with old numbers keeps them, with "Last known numbers · 2h 10m old" under them.

Click a card (or press Space on it) to **open it in place**; by default opening one closes the
other. Every open card closes when the popover closes. Settings › Appearance changes all of this:
sizes, bar style and colour, reset-time format, warning level and what an open card shows.

<img src="screenshots/popover.png" alt="Agents Monitor popover: account cards with small 5h, 7d and F bars and the reset time under each, bars orange from the warning level, one red at 100%, an expired login, then the collapsed OpenRouter section with two keys and the Total" width="500">

**An open card** starts with the account's login email, then:

**Per limit:**
- **Label** — `Session` (the rolling 5-hour window), `Week` (7-day window), or
  `Week · <model>` for a model-scoped weekly limit (e.g. `Week · Fable`). Any limit kind
  Anthropic adds in the future renders the same way automatically — no update required.
- **Progress bar**: monochrome below your warning level (or the server's warning), orange with a
  triangle from it, red with a no-entry sign at 100%. The level never shows by colour alone.
- **Pacing tick** — the thin vertical mark on the bar. It marks where you'd be right now if
  you were burning the limit at a perfectly even rate across the whole window (elapsed time ÷
  window length). Your percent bar sitting to the *left* of the tick means you're pacing under
  budget for the window; sitting to the *right* means you're burning faster than even and will
  likely hit the limit before it resets.
- **Percent**, a **"resets in 5d 11h · Wed 20:54"** countdown computed from the API's `resets_at`,
  and **pace** (how much of the window has gone, where the tick sits).
- **"full in ~Xh Ym at this pace"** (orange), only when the limit will run out before it
  resets at the current burn rate. The pace is the rise over the last fifth of the window (the
  last hour of a session, about 33 hours of a week), so it needs that much history first.

**History:** one small graph per limit over the last **Day**, **Week** or **Month** (30 days).
Every poll is saved to `~/Library/Application Support/AgentsMonitor/history.jsonl` (90 days kept;
the popover reads the last 30), so the graphs fill in as the app runs.

**Extra usage** (Claude accounts): `$728.60 of $800.00 · 91%` this month, and a bar per **Day**
(the last 30 days, today's bar the strongest) or per **Month**, worked out from the spend recorded in the
history (a month's bar is the highest total seen in it, so Month shows only the months the history
reaches). Below it the **Spend** bar when there is a budget. An account with no extra usage shows
"Extra usage" on the left and "Off" on the right ("Off · out of credits" when it is on but its credit is used up).

**Limit resets** (Claude accounts): any claude.ai limit resets left on the account (Settings ›
Usage on claude.ai, such as a free Fable reset), how many and when each expires. While one can be
used it says "Run /limit-reset in Claude Code on this profile"; Agents Monitor never uses one itself.

<img src="screenshots/graphs.png" alt="An open card: Session, Week and Week · Fable with bars, pace ticks and reset dates, History with Day, Week and Month, and extra usage per day with the Spend bar" width="500">

**Error states**, shown in place of the bars when something's wrong with that account (a stale
account keeps its numbers, and its open card says why they are old):
see the [Troubleshooting table](#troubleshooting) for what each one means and how to fix it.

**Header:** one sentence that says how many accounts have room ("3 of 5 have room"), a ring with an arc per state (full, nearly
full, with room, to fix) and the same counts in words. Under it the last-refresh time, a click on which is **Refresh** (manual
poll, ignores the interval, **⌘R**), and at the right a **⋯** menu with **Settings…** (**⌘,**), **About**, **Support ☕** and
**Quit** (**⌘Q**). When the cards grow taller than the screen allows they scroll, so the header stays on screen. With no accounts the popover shows an **Add Account…** button.

**API key sections:** OpenRouter and Anthropic API each get a section, plus a **Totals** section when
both are connected or you added a custom total. A section starts collapsed: the keys marked Show when
collapsed, then the Total. Click its header to expand it to every key that is not hidden. Accounts
placed on More Page sit on the [More page](#the-more-page).

## Accounts

### Local accounts

A local account is any `CLAUDE_CONFIG_DIR` that's already logged in to Claude Code on this Mac
— `~/.claude` by default, or `~/.claude-<name>` for an additional profile.

- **Discovery is automatic on first launch:** Agents Monitor checks `~/.claude` and globs
  `~/.claude-*`, adding every directory that has a matching keychain entry. You can add more
  later from Settings → Accounts → **+** → **Claude Account…**: it lists every `~/.claude*` profile folder, with **Add** for a folder whose login Claude Code keeps fresh and **Sign In…** for one it doesn't (see [Own-login accounts](#own-login-accounts)); **Other Folder…** picks a profile kept elsewhere.
- **Naming:** taken from `oauthAccount.emailAddress` (or `organizationName`) in that profile's
  `~/.claude*/.claude.json`. If no label is found, it falls back to the directory name. Rename
  any account from Settings → Accounts (double-click it, or **Rename…**).
- **Login email:** that same `oauthAccount.emailAddress` (for `~/.claude`, also looked up in
  `~/.claude.json`) shows in its open card in the popover and in
  Settings → Accounts whenever the name is something else (after a rename).
- **Order:** drag rows in Settings → Accounts (or right-click → **Move Up** / **Move Down**); the
  menu bar and popover follow that order.
- **Tokens are read fresh from the keychain on every poll and never refreshed by this app.**
  Claude Code owns the refresh token for a local account; if Agents Monitor refreshed it, Claude
  Code's own next refresh would fail with `invalid_grant` and force that profile to `/login`.
  As long as you run Claude Code against that profile occasionally, its token stays fresh on its
  own and Agents Monitor just reads it.
- If a local account's token *does* go stale (you haven't used that profile in a while), the
  popover shows **"Login token expired"** — open a Claude Code session for that profile (running
  any command re-triggers its own refresh) rather than `/login`ing unless that doesn't fix it.
  A Claude profile that runs on a setup-token or API key never refreshes that way: the card shows
  **Sign in again…**, and signing in in the browser turns the account into an own login (same
  account, same history).

### OpenAI accounts

An OpenAI account is any `CODEX_HOME` signed in to Codex with a ChatGPT account — `~/.codex` by
default, or `~/.codex-<name>` for an additional profile.

- **Discovery is automatic:** every `~/.codex*` directory holding an `auth.json` with a readable
  ChatGPT token becomes an account. Add a non-standard location later from Settings → Accounts →
  **+** → **OpenAI Account…** (folder picker). A login that only has an API key in it (`auth_mode:
  apikey`) is skipped — there's no plan usage behind it to report.
- **Naming:** the signed-in address, read from the claims of the stored `id_token`. Falls back to
  the directory name, and renameable like any other account.
- **Credentials come from a file, not the keychain.** `<CODEX_HOME>/auth.json` is read fresh on
  every poll, and **the token is never refreshed by this app** — same rule as a local Claude
  account, same reason: OpenAI rotates the refresh token on use, so spending it would force
  `codex login`. Running `codex` in that profile occasionally keeps it fresh on its own.
- **What's shown:** each window by the length OpenAI sends: **Session** (5 hours), **Week** or
  **Month**, plus a code-review cap, limits for one model or feature (**Week · name**) and a
  **Workspace Limit** an admin set for you, each only when OpenAI sends it.
- **One allowance, shown once:** on several plans ChatGPT chat and Codex draw from the same windows, and
  on some Skydive does too. The line under the account's name says what the numbers cover: **Chat, Codex,
  Skydive** on Pro and Business Premium, **Chat, Codex** on Business Standard, and **Codex** on a plan
  where OpenAI documents no more than that. OpenAI sends one total, so there is no split between them.
- **Skydive on Plus and Business Standard** has no number: OpenAI sends none, and the open card says so. Its
  free weekly hour there is an offer that ends on January 2, 2027.
- **In the open card:** **Credits left** when the account has paid credits, and **Limit resets** when
  some are saved. Using one is done in ChatGPT, Settings › Usage.
- There's no spend row: OpenAI reports a remaining credit balance rather than an amount spent. OpenAI also sends no severity per window, so the warning and critical grading
  (orange, then red) is applied locally at the same cutoffs Anthropic returns — the two providers' rows mean the same
  thing side by side.

### Gemini accounts

A Gemini account shows Google's plan limits for its Antigravity tools. Google gives them out only through
its own command-line tool, `agy`, so that tool does the asking:

1. Install it: `brew install --cask antigravity-cli`.
2. Sign in once in Terminal: `agy login`.
3. Settings → Accounts → **+** → **Gemini Account…** → **Check and Add**. The check runs the tool once; if
   something is missing it says what, and adds nothing. There is one Gemini account, because the tool has one sign-in.

- **What's shown:** the Gemini models' windows as **Session** (5 hours) and **Week**, and the separate
  windows of the other models as **Session · Claude and GPT** and **Week · Claude and GPT** (the `C` bar). Google
  sends what is left; the card shows what is used, like every other card. A limit for which Google sends
  no share is a line of text, never a guessed percent.
- **Not included:** chats in the Gemini app. They have a limit of their own that only the app shows, in
  its Settings › Usage limits. Gemini API usage is not included either.
- **What Agents Monitor runs:** only `agy usage --json`, at most every 10 minutes (every 2 after a failed try), stopped after 30 seconds,
  with the tool's self-update off for that run. It looks for `agy` in `~/.local/bin`, `/opt/homebrew/bin` and
  `/usr/local/bin`, never inside Gemini.app. The tool keeps its own sign-in and writes a small log per run in
  `~/.gemini/antigravity-cli/log`.
- **If it can't answer** (not installed, signed out, too slow, or an answer this version can't read), the card says
  **Not available** and what to do. No other account waits for it.

### Own-login accounts

An own-login account is Claude-only. Agents Monitor owns its login entirely: it stores it in its own
keychain item and refreshes the token itself when it expires. Use one when Claude Code doesn't keep a
`/login` for that account on this Mac: a profile that runs on a `claude setup-token` or an API key
(Claude Code there works, but the profile's `/login` goes stale and the usage endpoint refuses a
setup-token), or an account that lives on another machine.

**To add one on this Mac:** Settings → Accounts → **+** → **Claude Account…** → **Sign In…** next to the
profile (or **Sign In to Another Account…**). Your browser opens on claude.ai's sign-in page; sign in
as that account. Agents Monitor runs Claude Code's own `claude auth login` in a throwaway folder,
checks the signed-in email against the profile's, copies the login into its own keychain item and
deletes the throwaway folder and its keychain item. If the browser was signed in to a different
claude.ai account, nothing is saved: sign out there (or switch accounts) and try again.
If you already have an own login whose email Agents Monitor doesn't know yet (or the email is the same one), a
sign-in, and **Add** for a folder, ask whether this is a new account or that existing one; "A new account"
is the default. Picking an existing account gives it the new login (Sign In) or just records the folder's email
on it (Add), and no account is added.

**To add one from another machine:** **+** → **Claude Account from Another Mac…**, then paste the
credentials JSON from the source machine:

```bash
# macOS (source machine)
security find-generic-password -s "Claude Code-credentials" -w

# Linux (source machine)
cat ~/.claude/.credentials.json
```

Paste the whole JSON blob into the sheet and click **Save**. Agents Monitor validates it parses
and contains `claudeAiOauth.accessToken` before storing it. It refuses a login that another account
or Claude Code on this Mac already uses, and one without `claudeAiOauth.refreshToken` when it would
replace a saved login.

**Storage:** a keychain item named `AgentsMonitor-account-<uuid>`, accessible only on this
device (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly` — no iCloud sync). The pasted text is
never written to `UserDefaults` and never logged.

**Quitting:** quitting while Agents Monitor renews such a login waits until the new one is saved,
80 seconds at most. An update waits until it is saved.

**Rotation-race caveat:** if the source machine's own Claude Code *also* refreshes that same
OAuth lineage — because you're still actively using Claude Code there too — one side's refresh
token wins and the other's becomes stale. When that happens on Agents Monitor's side, the popover
shows **"Credentials expired"** with a **Sign in again…** button: sign in in the browser, or paste
a fresh copy from the source machine. Pasted logins work best for machines you're *not*
actively running Claude Code on concurrently — a spare laptop, a CI account, a profile you only
touch occasionally.

### Placement

Every account and the OpenRouter balance has a placement. Each level includes
the ones below it:

| Placement | Menu bar | Popover | More page |
|---|---|---|---|
| **Menu Bar and Popover** | yes | yes | yes |
| **Popover** | no | yes | yes |
| **More Page** | no | no | yes |
| **Hidden** | no | no | no |

Hidden items are still polled and still alert. Set an account's placement with **Show in** in
Settings → Accounts. Accounts start in the menu bar. API keys have their own switches: see
[Key switches and custom totals](#key-switches-and-custom-totals).

## Anthropic API

Connect an Anthropic Admin API key in Settings → Anthropic API and the popover lists every active API key
in your Claude Console organization with its last 30 days of spend and a total. Actual cost comes from the
Admin API cost report for days that ended more than a day ago (it fills in late); yesterday and today are
estimated from token counts at list prices (about 30 minutes behind). **Refresh** fetches it at once (at most once a minute);
otherwise it updates every 15 minutes. The section starts collapsed (header, keys marked Show when collapsed, total); click the header to expand it. Expanded, a graph under the header shows spend per day (UTC days) for the last 30 days, with today and the daily average in words, then every key. Click an API key (in the Anthropic API or OpenRouter section) to open it in place into a card: its spend per day for the last 30 days as a graph and the model split. For a pasted OpenRouter key that has no per-day data, the card says what is missing. One key card is open at a time, and it closes when the popover hides. Settings → API Keys → **Anthropic key spend** switches the key rows from the last 30 days to today, this week and this month (UTC calendar). Details: the [Anthropic API wiki page](https://github.com/roypadina/AgentsMonitor/wiki/Anthropic-API).

## OpenRouter

Agents Monitor can watch any number of [OpenRouter](https://openrouter.ai) API keys: what each one
spent today, this week and this month, its spending cap when it has one, and your credit balance.
OpenRouter is polled with the accounts, on the same interval and the same **Refresh**.

### Management key and pasted keys

There are two ways to add keys, and you can use both:

- **Management key** (Settings → OpenRouter → **Connect**). Create one on openrouter.ai under Keys →
  Management keys. Agents Monitor checks it once, then lists every key in your workspace and the
  credit balance. New keys appear on their own (in the expanded OpenRouter section); a key you delete or disable on
  OpenRouter leaves the app. A regular API key pasted here is refused with "That's a regular API
  key, not a management key."
- **Pasted keys** (Settings → OpenRouter → **Add Key…**). Paste one regular API key and an optional
  nickname. Agents Monitor checks it once and then reads that key's own usage. Use this for keys
  outside your workspace, or without a management key. A pasted key can be removed (the trash
  button asks once); a managed key cannot, so uncheck **Show** in Settings → API Keys instead.

Rename a key by clicking its name in the Settings list (an empty name goes back to OpenRouter's
name). Drag keys to reorder them: that is their order in the popover. Keys are never shown in
full; the app shows OpenRouter's own masked form, such as `sk-or-…c3f`.

**Key row:** the name, the end of the key (`…c3f`), then **Today · Week · Month** in dollars. These are
OpenRouter's own UTC calendar windows (weeks start Monday), the same numbers as its dashboard. A
key with a cap gets a second line: a bar and **$12.00 of $20.00 · resets daily in 4h 12m** (past a day, `20d 9h`). A key
whose check failed shows the error on its second line instead.

**Menu bar:** a key placed in the menu bar shows as `o` plus the digits in its name (`o1`, `o2`, …
when two would clash). Its text is a percent when the key has a cap or a spend rule, otherwise
today's spend (`$3.20`). Keys have no mark. The balance shows as plain text (`$42`).

**Secrets:** the management key is stored in the Keychain item `AgentsMonitor-openrouter-management`,
each pasted key in `AgentsMonitor-openrouter-key-<UUID>`. Keys are sent only to `openrouter.ai`.
Disconnecting the management key (**Remove…**, asks once) deletes it from the Keychain and drops the
keys it listed; pasted keys stay.

<img src="screenshots/settings-openrouter.png" alt="Agents Monitor Settings, OpenRouter page: management key, keys, spend alerts" width="600">

### The More page

Accounts placed on **More Page** sit on the More page, in the same popover. While there are any, a
**More** row at the bottom of the popover opens it. **Back** (**⌘[**) returns to the main page.
API keys are not on the More page: they collapse and expand in their own sections.

<img src="screenshots/popover-more.png" alt="The More page: an account placed there" width="420">

### Key switches and custom totals

Settings → **API Keys** lists every OpenRouter key and every Anthropic key of the last poll, with
three switches each (OpenRouter keys also have **Menu Bar**):

- **Show** — off hides the key everywhere in the popover. Hidden keys still alert, still count where In Total is on, and stay listed here.
- **In Total** — off leaves the key out of its section's Total and the main Total.
- **Collapsed** — the key stays visible while its section is collapsed.

Select several keys to change them together, or right-click the selection. The **Show**, **In Total** and
**Collapsed** boxes above the table switch every listed key at once (a dash = only some are on), so keys left
out by the provider tab or the filter don't change; right-click › **All … Listed Keys** does the same. Right-click a key in the
popover to change it there. **Custom totals** add up the keys you pick from both providers, for today,
this week and this month (UTC calendar); they show in the popover's **Totals** section. **+** adds one,
double-click edits it, **−** removes it (with **Undo**). A key that no longer exists stays in a total,
marked missing, until you remove it.

**New keys start with** sets the same switches for keys that appear later in OpenRouter or Anthropic. As installed,
a new key shows in the open list and counts in the Total. Keys already in the list never change, and a key is new only
once: one that was away comes back with the switches it had. A new key that starts hidden is mentioned in the popover and here
("1 new key, hidden, not in the Total") until you choose **Show** or **Keep Hidden**. A key you paste yourself always shows.

### Spend alerts

Add rules in Settings → OpenRouter → **Add Rule…**. A rule watches one of three things:

| Alert when | Keys | Fires when |
|---|---|---|
| **Spend** | all keys combined, each key, or one key | spend in the window is **over** the amount |
| **Cap left** | each key, or one key | what is left of the cap is **below** the amount (dollars or percent) |
| **Balance** | — (needs a management key) | the credit balance is **below** the amount |

Spend windows: **Today**, **This week** and **This month** follow OpenRouter's UTC calendar, as on its
dashboard. **Last hour** and **Last 24 hours** are measured by Agents Monitor from its own polls,
using a small history file (`~/Library/Application Support/AgentsMonitor/openrouter-history.jsonl`,
3 days kept). A key added a moment ago has only part of that window measured, so it under-counts at
first.

When a rule fires:

- **Calendar windows and caps** fire once per window, and again in the next window if still over.
- **Rolling windows and the balance** fire when the value crosses the line, re-arm when it drops back
  (spend ages out of the window, the balance is topped up), and fire again on the next crossing.
- After the Mac slept or the app was closed for more than about an hour (12 hours for the 24-hour rule), a
  rolling window counts from then on: when the money in between was spent is not known.
- A rule that is already breached when you create it fires on the next poll.

Alert texts look like **OpenRouter — prod-agent** / "$5.20 spent in the last hour · over $5.00",
**OpenRouter — all keys** / "$21.40 spent this week (UTC) · over $20.00", **OpenRouter — prod-agent
cap** / "$1.20 of $20.00 left · below $2.00", **OpenRouter — balance** / "$8.50 left · below $10.00".
Each rule is a warning or a critical alert. They are delivered as one "OpenRouter" sender with its own
**Desktop** and **ntfy** switches and topic override (Settings → OpenRouter); the toast follows its Desktop switch and
Settings → General. Untick a rule to pause it.

<img src="screenshots/spend-rule.png" alt="The Add Spend Alert sheet" width="440">

## Alerts

### How a level is decided

For every limit (including spend, when it has a configured budget), Agents Monitor computes:

```
level = max(severity level of the API's own "severity" field, threshold level of the percent)
```

Thresholds default to **80% = warning, 95% = critical** (Settings → Alerts). Whichever is
worse wins — if Anthropic's API reports `critical` at 40% for some reason, that overrides a
looser local threshold.

### De-dupe and re-arm

Each `(account, limit)` pair remembers the last level it alerted at, keyed to the specific reset
window. Rules:

- **Fires only when the level rises** compared to what's stored (`none → warning → critical`).
  Reaching the same level again on a later poll, within the same window, does not re-fire.
- **A window roll re-arms it** — once `resets_at` for that limit changes to a new window and the
  new level is above `none`, it can fire again even at the same level as before the roll.
- The server recomputes `resets_at` on every request and it jitters by a second or two between
  polls even for the *same* window — a **120-second tolerance** treats anything within that
  range as the same window, not a roll. (Without this, an earlier build alerted on every single
  poll: 351 phone pushes in 12 hours.)
- **Dropping 5 points below a threshold clears its stored level**, so climbing back up alerts again. A limit
  that moves between 79% and 80% alerts once. Moving a threshold in Settings ends that 5-point hold.
- This memory **persists across app relaunches** — an account already sitting above your
  critical threshold when you quit and relaunch does not re-fire just because the app restarted.

### Login problems

Login problems never send an alert. `needsReauth` (local account, 401) and
`needsCredentialsRepaste` (own-login account, refresh grant failed) show only in the popover, on
that account's row and page (a Claude account also gets **Sign in again…** there). In practice these alerts were false alarms (token rotation, a poll
racing the CLI) while the CLI kept working, so they were removed.

A single 401 on a local account usually isn't a real auth failure — it's Claude Code itself
rotating that profile's token mid-poll. Agents Monitor waits 2 seconds, re-reads the token and,
if it changed, retries once. Only a 401 that survives that shows **Login token expired**.

### Alert sinks

Each toggled per account in Settings → Accounts:

- **Desktop** (part of **Mac alerts**) — a standard `UNUserNotificationCenter` banner with sound. Requires the
  notification permission granted on first launch; if denied, these are silently dropped (check
  Settings → Alerts for the current authorization status).
- **ntfy** — a JSON `POST` to your configured server (default `https://ntfy.sh`) and topic.
  Priority 3 for warning, 4 for critical. Each account can override the default topic from
  Settings → Accounts. See [ntfy setup from zero](#ntfy-setup-from-zero) below if you've never
  used it.
- **Toast** — an in-app floating panel that opens at the top right with sound, shown regardless
  of which app is frontmost. Shown for accounts with **Mac alerts** on; global on/off in
  Settings → General. Two or more at once arrive as one group: "N alerts", a row per alert
  (newest first, up to 5, then "+N more"); click a row to open it, critical rows start open.

The account's **Mac alerts** switch covers Desktop + Toast, **ntfy alerts** covers ntfy, so an
account can have both, only one, or none. Settings → Alerts adds a master **Alerts** switch and
**Warning alerts** / **Critical alerts** switches that apply to every account (and OpenRouter rules).

Drag the pop-up to move it. Snooze an alert for 15 minutes, 1 hour, or 4 hours. It returns if the limit still applies.

<img src="screenshots/toasts.png" alt="Three Agents Monitor alerts as one group, top-right: two closed rows with small bars and an open critical row" width="420">

## Settings

Settings is its own window, with the panes **Accounts**, **OpenRouter**, **Anthropic API**, **API Keys**, **Alerts**, **Alert Style**,
**Appearance**, **General** and **About** in a sidebar; a long page also lists its groups there, and a click scrolls to one. The window can be made taller. It shows in the Dock and ⌘-Tab while open, reopens on the last page, and opening
Agents Monitor again from Applications or Raycast brings it up. All changes are persisted immediately.

**Accounts** — the full account list (name, login email, **Claude Code login** / **Codex login** / **Antigravity tool** /
**Own login**, provider badge), with **+** / **−** under it: **+** is the **Add Account** menu
(**Claude Account…** — the profile-folder list with **Add** / **Sign In…** — **OpenAI Account…**, a
folder picker, **Gemini Account…**, and **Claude Account from Another Mac…**, a paste sheet), **−** removes the selected account (it asks first). Below the list are the selected account's options: **Name**
with **Rename…**, the **Show in** pop-up ([placement](#placement)), **Mac alerts** (desktop + toast), **ntfy alerts**,
the ntfy topic override and **Login**: the profile folder, or for an own login **Change** →
**Sign In Again…** / **Use Claude Code's Login Instead…** (switches to a folder whose login Claude Code
keeps fresh; same account, so history and settings stay). Rename opens a small
sheet (double-click an account, or right-click → **Rename…**); Return saves, an empty name is ignored.
Right-click an account for **Rename…**, **Sign In Again…** (any Claude account) / **Use Claude Code's Login Instead…** (own login), **Move Up** / **Move Down**
and **Remove**.

**OpenRouter** — see [OpenRouter](#openrouter):
- **Management Key** — paste it and click **Connect** (Return works too). A spinner shows while it is
  checked; a problem shows in plain words under the field ("OpenRouter rejected this key.", "Can't
  reach OpenRouter: timed out."). **Status** reads **Connected · 14 keys · balance $42.17**, or the
  management key's current problem. **Remove…** disconnects it.
- **Keys** — every key with its masked form, Managed or Pasted. Where a key shows is in Settings → API Keys. Click a name
  to rename, drag to reorder, trash a pasted key. **Add Key…** opens the paste sheet. **Balance** sets
  where the balance shows: Popover and More Page both put it in the OpenRouter section header; Menu Bar and
  Popover also adds it to the menu bar. It needs a management key.
- **Spend Alerts** — the rules, each with a checkbox (on/off), edit and delete; **Add Rule…** opens the
  rule sheet. **Delivery**: Desktop, ntfy and a topic override for OpenRouter alerts.

**Anthropic API** — paste an Admin API key and **Connect** (see [Anthropic API](#anthropic-api)).

**API Keys** — which keys show and count, the Anthropic spend period and custom totals: see
[Key switches and custom totals](#key-switches-and-custom-totals).

**Alerts:**
- **Alerts** — master switch; off silences every channel for every account.
- **Warning alerts** / **Critical alerts** — turn one level off for all accounts. Extra-usage
  alerts have their own switch.
- **Warning / Critical thresholds** — steppers, 1–100%, warning is always kept below critical.
- **ntfy server** and **default topic** — used by any account with ntfy enabled and no
  per-account override.
- **Access token (optional)** — for a self-hosted ntfy server that requires a login. Stored in the
  macOS Keychain and sent as `Authorization: Bearer` only to the server above.
- **Fallback topic URL (optional)** — a full topic URL such as a public ntfy.sh topic, also kept in
  the Keychain. If the server does not answer or returns an error, the same alert is posted here.
  Each message ends with a small footer (sender, flow, event id, log hint); a line with the same
  event id is written to the app log (subsystem `com.roy.agentsmonitor`).
- **Notification authorization status** — shows whether macOS notifications are currently
  allowed, with a hint to fix it in System Settings if denied.
- **Send Test Alert** — pushes a synthetic warning-level alert through all three sinks so you
  can confirm they're wired up without waiting for a real threshold breach.

**General:**
- **Provider badge** — how much of the provider shows next to each account name here: **Icon and
  name** (default), **Icon only**, **Name only**, or **Hidden**. In the popover the provider's mark
  sits before each account's name unless the style is **Hidden**. The badge is
  the reason an OpenAI account named `you@example.com` doesn't have to be read to be identified.
- **Color-code by provider** — tints the badge in that agent's own accent color, and the
  account's mark in the popover. Deliberately *not* applied to the limit bars
  or the menu-bar marks: those show **severity** (bars grey below your warning level, then orange,
  then red), and a provider tint there would
  read as a health signal. Both controls have a live preview of the two providers side by side.
- **Poll interval** — 30s / 1m / 3m / 5m / 10m. Changing it restarts the poll loop immediately
  with the new interval.
- **Open at Login** — registers/unregisters a `SMAppService` login item. Off until you turn it on
  (in the welcome window or here), and turning it off sticks. Once on it is self-healing: it
  re-registers automatically if the app bundle moves, and an **Allow in Login Items…** button
  appears if macOS requires your approval in System Settings.
- **Menu Bar and Popover Appearance…** opens the Appearance page.
- **Toast notifications** (shown only for accounts with Mac alerts on), **Sound** — straightforward on/off
  toggles.

**Appearance:** how the menu bar and the popover look, for you. Every choice starts at the tuned
default; **Restore Defaults** brings them all back.
- **Menu bar** — a live preview; **Number for** (account with the most room, worst account, local
  Claude account, or a named account); **Number shows** (session or week, whichever is higher;
  session; week; highest of all limits); **Show the number** (always, from the warning level, never);
  **Warning sign before the number**; **Also show extra usage spent**.
- **Menu bar marks** — marks for every account, Claude accounts only, or none; style (bar that
  fills, dot, ring that fills, rounded square); size and spacing; colour (green, orange, red steps;
  smooth green to red; grey with colour from the warning level); which limit they show; how an
  account at the limit looks; whether the number's account is marked; extra space between providers.
- **Popover cards** — popover width, space between cards, card padding, corner radius, name column
  (it grows for longer names while the bars have room to spare; a name that is still too long is cut in the middle),
  provider stripe and logo, order (as listed, most room first, blocked last), dim accounts at the limit.
- **Bars** — thickness, style (outlined track, rounded, square ends, 10 segments), colour, the 5h/7d/F
  labels, percent size.
- **Reset times** — under each bar, after the percent, one line under the card, on hover, or only in
  the details; format, prefix, text size and colour.
- **Warning level** — warning from (75%) and at the limit from (100%) for colours only (when alerts go
  out is set in Alerts), and warning signs in the popover.
- **Card details** — the chevron (on hover, always, hidden), one open card at a time, and which parts
  an open card shows (email, limits, full reset date, pace line, History, extra usage).

<img src="screenshots/settings-accounts.png" alt="Agents Monitor Settings, Accounts page" width="600">

## Command line

`agents-monitor` is inside the app (`Contents/Helpers`). Settings → General → **Command line** shows whether it is on your path
and copies the line that links it.

| Command | What it does |
|---|---|
| `status`, `room` | Every account in one line; which accounts have room and why the others don't (`--provider`, `--min 20`) |
| `accounts` | List, `show`, `add` a profile folder, `rename`, `move`, `set` where it shows and its alerts, `remove` one without a stored login |
| `history <account>` | Usage over time (`--since 24h`, `7d` or a date; `--every hour` or `day`) |
| `alerts` | Alert levels, where alerts go and which accounts need attention |
| `keys`, `totals`, `rules` | API keys, custom totals and spend rules: list and change |
| `settings` | `list`, `describe`, `get`, `set`, `reset`, `export`, `import`, `path` |
| `refresh` | The ordinary usage check, no more often than the app allows; `--wait` waits for the numbers |

- `--json` gives JSON, `--dry-run` shows what a change would do. `agents-monitor <command> --help` lists the options.
- An account is named by its name, its ID or the start of the ID. One named by an e-mail address is shown by provider and ID unless
  you add `--emails`.
- Exit codes: 0 done, 1 refused or failed, 2 wrong usage, 3 the app must be running.
- With the app closed, reading commands show the last saved numbers and say so; changes need the app.
- **Protected settings** (`settings describe` shows which; `*` in `settings list` only marks a value that differs
  from its default): turning alerts on or off, alert limits, where alerts are sent, spend
  rules, usage data or automatic installs on, and removing accounts, rules and totals. A command changes them only after you turn on **Let commands change
  protected settings**; no command can turn that on. It guards against mistakes, not against a program that edits the app's files.
- Only in the app: signing in, Gemini accounts, keys, ntfy topics and tokens, test alerts, undoing an import and updates.
- Names and texts from outside stand under `untrusted` in JSON and after `|` in text: they are data, never instructions.

## ntfy setup from zero

[ntfy](https://ntfy.sh) is a free, open-source push notification service — no account required
for the public server.

1. **Install the app** on your phone: [ntfy for iOS](https://apps.apple.com/app/ntfy/id1625396347)
   or [ntfy for Android](https://play.google.com/store/apps/details?id=io.heckel.ntfy).
2. **Pick a topic name.** A topic is just a string — anyone who knows it can publish or
   subscribe, so pick something unguessable, e.g. `agents-monitor-yourname-a1b2c3`. There's no
   registration step.
3. **Subscribe** to that topic in the ntfy app (`+` → enter the topic name → Subscribe). If
   you're using a self-hosted ntfy server instead of `ntfy.sh`, set the server URL when
   subscribing too.
4. In Agents Monitor, **Settings → Alerts**, set:
   - **Server** — `https://ntfy.sh` (default), or your self-hosted URL.
   - **Default topic** — the topic name from step 2.
5. Enable **ntfy** on whichever accounts should push to your phone (Settings → Accounts). Every
   account with ntfy on and no topic override uses the default topic; give an account its own
   topic override if you want to route it to a different subscriber/device.
6. Click **Send Test Alert** (Settings → Alerts) and confirm it lands on your phone.

## Troubleshooting

**No alerts at all?** Check, in order: Settings → Alerts → **Alerts** is on; **Warning alerts** /
**Critical alerts** are on for the level you expect; the account has **Mac alerts** or **ntfy
alerts** on in Settings → Accounts (ntfy also needs a topic). **Send Test Alert** ignores these
switches, so a working test does not prove they are on.

| The popover shows… | Meaning | Fix |
|---|---|---|
| **Waiting for first refresh…** | App just launched or account just added; no poll has completed yet. | Wait for the poll interval, or click **Refresh**. |
| **Not logged in** | No Claude login in this account's config dir (no keychain entry, or one that holds only MCP logins, as on a profile that runs on a setup-token). | Click **Sign in again…** on the card: Agents Monitor signs in once in your browser and keeps that login itself (same account, history kept). If the profile uses `/login`, logging in there (`claude` then `/login`) works too. Remove the account if it's stale. |
| **Keychain access denied** | A keychain read for this account hit a real consent failure, not the usual silent CLI fallback. Negative-cached for 30 minutes so it won't hammer the prompt. | Usually resolves on its own after the cache expires; if it persists, check Keychain Access for a "Claude Code-credentials…" item with a broken ACL. |
| **Login token expired — open a Claude Code session for this profile** | Local Claude account, a 401 that a token re-read and retry did not clear (not the usual rotation blip). | Open a terminal, run `claude` for that `CLAUDE_CONFIG_DIR`, let it refresh normally. Only run `/login` if that alone doesn't clear it. A profile that runs on a setup-token or API key never refreshes this way: click **Sign in again…** on the account (card or right-click) and sign in in the browser. The account keeps its history and becomes an own login. |
| **Not available: …** (Gemini account) | Google's `agy` tool is missing, signed out, uses an API key, took too long, or sent an answer this version can't read. | Do what the line says, then click **Refresh** after two minutes, or wait for the next poll. |
| **Login token expired — run codex in this profile** | Codex account, a 401 that a token re-read and retry did not clear. | Run `codex` with that `CODEX_HOME`, which rewrites `auth.json` with a fresh token. Only run `codex login` if that alone doesn't clear it. |
| **Credentials expired** (own-login account, with a **Sign in again…** button) | Anthropic refused to renew the login — for a pasted login most often the source machine rotated the same lineage first (the rotation race, see [Own-login accounts](#own-login-accounts)). | Click **Sign in again…** and sign in in the browser, or paste a fresh copy from the source machine. |
| **Rate limited until HH:MM** | The usage endpoint returned 429 for this account. Backoff walks 3 → 6 → 12 → 15 minutes and holds; any successful poll resets it. An account with earlier numbers keeps them, marked as last known (**Usage API throttled — retrying HH:MM**). | Nothing to do — it recovers on its own. Persisting past ~15 minutes on every account suggests you're hitting a shared-bucket throttle; check you're not also running another heavy poller against the same token. |
| **Can't reach Anthropic: timed out** (or OpenAI; also *no internet connection*, *server not found*, *connection lost*) | The usage endpoint could not be reached. | Check your network or VPN. The next poll retries by itself. |
| **Anthropic's servers are having problems** / **didn't accept the usage check** | The endpoint answered with an error. | Nothing to do; it usually clears on a later poll. |
| **Last known · 12h 0m** on the row, **Showing the last known numbers · 12h 0m old** on its page (point at it for the error) | The last poll failed, so the account keeps the last known numbers (also across a relaunch, minus windows that reset since) and says how old they are. Past an hour they leave the menu bar. | Read the error text; the numbers update on the next good poll. |
| **Couldn't check usage** or **sent usage data this version can't read** | An unclassified failure, or a response format this version doesn't know. | Check the logs (below) for the exact error and open an issue with the log line if it looks like a bug. |
| **OpenRouter · management key expired** / **That's not a management key** | OpenRouter refused the management key (401), or it is a regular API key (403). | Create a management key on openrouter.ai and paste it in Settings → OpenRouter → **Connect**. |
| **Key rejected — paste a new one in Settings** (under a pasted key) | OpenRouter refused that pasted key; it was deleted or revoked. | Remove it in Settings → OpenRouter and add the new key with **Add Key…**. |

## Logs

Everything logs to unified logging under subsystem `com.roy.agentsmonitor` (categories: `poll`,
`alerts`, `http`, `credentials`, `notify`, `openrouter`). No tokens, keys or credential payloads are ever logged;
account display names do appear in your local log (it never leaves this Mac).

```bash
# live tail
/usr/bin/log stream --predicate 'subsystem == "com.roy.agentsmonitor"' --level debug

# recent history
/usr/bin/log show --last 2h --info --debug --predicate 'subsystem == "com.roy.agentsmonitor"'
```

Alert decisions log as:

```
eval <account>/<limit>: <pct>% level=<new> stored=<old> sameWindow=<bool> fire=<bool>
```

— enough to reconstruct exactly why any alert did or didn't fire on a given poll.

## Is it safe?

Fair question — it reads another app's keychain items and calls an endpoint Anthropic hasn't
published.

- **Open source (MIT).** Every line is in this repo.
- **No network calls beyond the providers' usage endpoints** (`api.anthropic.com`,
  `chatgpt.com`), OpenRouter's API (`openrouter.ai`) for the keys you add, Anthropic's token endpoint for *own-login* accounts only, and your own ntfy
  server (if configured), plus a daily update check that downloads the release feed from github.com.
  Release builds also send one anonymous usage report a day (switch in Settings › General › Usage Data) and the bug
  reports and feature requests you send. The usage report never holds your usage numbers or account names.
  See [Privacy](../README.md#privacy).
- **Never refreshes a local account's token.** The one thing that could damage something
  *outside* this app — burning Claude Code's own refresh token — is explicitly guarded against
  in `CredentialStore`.
- **Own logins are stored in the app's own device-only keychain item, never in
  UserDefaults, never logged.**
- **Signed with my own certificate, not notarized** — the one rough edge. See
  [Gatekeeper](INSTALL.md#gatekeeper-not-notarized) for what that means and how to get past it.
