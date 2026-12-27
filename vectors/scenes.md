# scenes.json

Made-up app states and the reference pictures drawn from them. Both apps draw from this file.
Mac: `swift run --package-path Scripts/render-screenshots render scenes <folder>` writes `<name>-light.png` and `<name>-dark.png`, scale 2.

Top level: `appVersion` (About page), `scenes`, `alerts`, `pictures`.
**Every time is seconds from "now"** (`…In`; negative = past). Never absolute.

## Scene: everything the store holds
`base` names a scene to start from. A field replaces the base's field; `states`, `history`, `ui` and `settings` merge key by key. A missing field is empty or the default.

| Field | Shape |
|---|---|
| `accounts` | stored account JSON (`Account.Read`) |
| `emails` | account id → email |
| `states` | account id → `{state, snapshot?, error?, message?, untilIn?}`. `state`: idle, ok, stale, notLoggedIn, denied, needsReauth, needsSignIn, rateLimited, failed. No entry = idle |
| `snapshot` | `{limits:[{kind, percent, severity?, resetsIn?, model?, windowLength?}], spend?, resets?:[{id,label,left,expiresIn?,usableNow}], plan?, creditsLeft?, notes?, fetchedIn?}`. `severity` missing = normal. `spend` as in the dump: `usedMinor, limitMinor, exponent, currency, percent, severity, enabled` |
| `history` | account id → `{days, stepSeconds}`: samples are computed, see below |
| `settings` | stored settings JSON, only what differs from the defaults |
| `openRouter` | `keys`: stored key configs. `state`: `{state: idle/ok/stale/failed, keys:[usage fields, expiresIn?, error?], balance, managementError?, fetchedIn?, error?, message?}`. `activity`: key id → `{usdByDay, requestsByDay, models}`; the last entry is yesterday (UTC) |
| `anthropic` | `{state: off/loading/ok/failed, message?, costThroughIn, usageThroughIn, keys:[{id,name,hint,actualUSD,estimatedUSD,active,actualByDay?,estimatedByDay?,models?}]}`. The last array entry is today (UTC). The snapshot's `daily` is the keys' sum per day; `fetchedAt` is now. Missing `anthropic` = off |
| `anthropicKeyPrefs`, `anthropicPeriod`, `spendRules`, `spendGroups` | stored JSON |
| `lastRefreshIn`, `refreshing` | header status |
| `ui` | `expanded` (account ids), `openKeys` (key ids, `total:main`, `total:<id>`), `collapsed` `{totals, openRouter, anthropic}` (missing = collapsed), `span` Day/Week/Month |

## History samples
One sample every `stepSeconds` for `age` = `days`·86400 down to 0, taken at now − age. Each limit of the account's snapshot:
- with `resetsIn` and a window length: `elapsed = window − resetsIn`, `x = (elapsed − age) mod window` (made positive), `percent = floor(p · min(x / max(elapsed, 1), 1))`
- without: `percent = p`.

Spend, when the snapshot has it: weights `w = [2,1,5,3,1,4,2]`, `d = floor(age / 86400)`, `used = usedMinor · Σ(k=d…days−1) w[k mod 7] / Σ(k=0…days−1) w[k mod 7]` (integer division). Samples hold no reset times.

## Alerts and pictures
`alerts`: id → `{accountName, key, title, body, level, gauge?:{percent, threshold?, resetsIn?, value?, limit?, note?}}`.
`pictures`: `{name, view, scene?, …}`. `view`:
- `panel`: the panel at its whole content height; `scrolls: true` keeps the app's cap (cards scroll above 700 pt, less on a low screen). `more`: the More page.
- `settings`: `page` in a 780 pt wide Settings window, `height` (default 660), `scroll: "bottom"`.
- `sheet`: `sheet` + `args` (`profiles` with `status` live/stale/none, `added` folders, `running`, `url`, `accountId`, `problem`, `ruleId`, `groupId`).
- `popup`: `style`, `alerts[0]`; `open` present = the Capsule opened. `group`: `alerts`; `open[0]` = the row clicked open (critical rows are open anyway).

## Menus (no pictures)
**Header menu** (⋯ button): Settings… (⌘,) · About · Support ☕ · — · Report a Bug… · Request a Feature… · — · Quit (⌘Q).

**Right-click or control-click on the tray icon**, without the support and guide entries: Check for Updates… (or "Install Update <version>…") · — · Settings… (⌘,) · About Agents Monitor · Report a Bug… · Request a Feature… · — · Quit Agents Monitor (⌘Q).

**Account row, Settings › Accounts:** Rename… · Sign In Again… (Claude only) · Use Claude Code's Login Instead… (own login only) · — · Move Up · Move Down · — · Remove. Double-click or Return: rename.
**+ button there:** Claude Account… · OpenAI Account… · Gemini Account… (off when one exists) · Claude Account from Another Mac…
**Change (own login):** Sign In Again… · Use Claude Code's Login Instead…

**Key row in the panel:** ✓ Show When Collapsed · ✓ Show in Menu Bar (OpenRouter only) · ✓ Count in Total · — · Hide.
**Custom total row in the panel:** ✓ Show When Collapsed.
**Settings › API Keys rows** (acts on the selection): Show · Hide · — · Count in Total · Don't Count · — · Show When Collapsed · Don't Show When Collapsed · — · Add to Total ▸ (the custom totals, or "No custom totals").
**Custom total in that page:** Edit… (also double-click or Return).
**Settings › OpenRouter key:** Move to Top · Move Up · Move Down.

## Keys
Panel: ⌘R refresh, ⌘, Settings, ⌘Q quit, ⌘[ back from More. Sheets: Return = the filled button, Esc = Cancel (also stops a running sign-in; Add Claude Account closes on Esc only when no sign-in runs). Return connects the Admin key and the OpenRouter management key.
