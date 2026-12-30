> Runner: Scripts/qa.sh fast|full. Plan IDs ↔ tests are checked strictly (a test ID not in the plan, or a
> plan ID with no test and not DEFERRED, fails the run).
> Release gate: qa.sh full green, every P0 GUARD passes, every open P0 XFAIL named in the release notes.

# AgentsMonitor: easy Claude account add QA test plan
- Baseline: branch `feat/easy-claude-accounts` (1.23.2 + unreleased), 178 Kit tests + 48 render-package tests green. Evidence: forensics classes C1-C4 (confirmed), S1-S4, S8, S9 (suspected), G2, G3, G5 (fixed bugs without a test) of this QA run (run dir not committed); code read of `ClaudeSignIn.swift`, `CredentialStore.swift`, `KeychainService.swift`, `Models.swift`, `AppStore.swift`, `SettingsView.swift`, `AccountCards.swift`, `AccountRows.swift`.
- Confirmed classes and their P0 scenarios: C1 → ST-03 (XFAIL-C) + ST-04 (PD-1); C2 → SF-06 (XFAIL-C, PD-3) and SH-05 (XFAIL-C, PD-3, the row's Add). C3 has no XFAIL-C: its cause is not attributed, so it gets guards (ST-01, ST-02, CV-01, CV-02) and ST-04. C4 is confirmed only for the old manual recipe; for the new flow it gets a P0 guard (SI-03) and a suspected leak (SI-05).
- A real browser sign-in is not part of `qa.sh`: SI-07 (`live`) records it.

## 0. How to read
| Label | Meaning |
|---|---|
| `GUARD` | Correct today, must stay. |
| `XFAIL-C` | Fails today; the bug class is confirmed by field data. Asserts sit in `knownBug("<ID>", "<ref>")`. |
| `XFAIL-S` | Expected to fail, suspected from code. The first run confirms; a pass turns it into `GUARD`. |
| `DECISION` | Asserts the recommended default of an open product decision (PD-n, section 4). |
| `CONTRACT` | A fact about the real `claude` CLI that the fake imitates. |
| `DEFERRED` | Planned, no test yet. The body says `Status when built`. |

Layers: `unit` = a pure call, no process. `it` = the real `ClaudeSignIn` (or the sign-in flow) against a fake `claude` shell script and a fake Keychain. `live` = the real CLI and a real account, opt-in, never in `qa.sh`. `manual` = a person follows the steps.

Words used below:
- **Claude Code login** = an account of kind `.local(path)`: the app reads the login Claude Code keeps for that profile folder and never refreshes it.
- **Own login** = an account of kind `.remote`: the app holds the login in its own Keychain item `AgentsMonitor-account-<id>` and refreshes it.
- **Throwaway folder / item** = the config folder one sign-in runs in, and the Keychain item `Claude Code-credentials-<sha256(folder)[:8]>` the CLI writes for it.
- **Leftover age** = 20 min (`ClaudeSignIn.leftoverAge`). **Sign-in timeout** = 600 s by default; tests pass 0.5 s.
- **Real-shape list** = the fixture that mirrors the field data: 1 Claude Code login (`<home>/.claude`), 6 own logins with plain names (no `@`) and no `loginEmail`, 1 Codex login. Names are `acct#1`..`acct#6`, emails are `@example.com`.

Where the tests live: Kit scenarios in `AgentsMonitorKit/Tests/AgentsMonitorKitTests/` (`@testable import AgentsMonitorKit`); app-level scenarios (code in `AgentsMonitor/*.swift`) in `Scripts/render-screenshots/Tests/GuideKitTests/` (`@testable import render`: that package compiles the app sources). Class names `<Area>QATests`.

## 1. Model
**Actors**
- The user: Settings › Accounts (+ › Claude Account…, Sign In Again…, Use Claude Code's Login Instead…) and the popover card link "Sign in again…".
- The `claude` CLI, run as `claude auth login --claudeai [--email <expected>]` in a throwaway folder. Tests use a fake shell script.
- The browser: approves whoever is signed in to claude.ai. The app cannot steer it, only check the result.
- Claude Code and account switchers: they rewrite a profile's Keychain item at any time.
- The poller (`AppStore.poll`): reads a login per account and maps errors to an account state.

**State**

| State | Written by | Read by | Cleared by | Sandbox |
|---|---|---|---|---|
| Profile folders `<home>/.claude`, `<home>/.claude-*` with `.claude.json` (email) | Claude Code | `ClaudeProfiles.discover(home:)`, `KeychainService.claudeEmail(configDir:home:)` | never by the app | yes: `home:` parameter |
| Keychain item of a folder, `Claude Code-credentials[-<hash>]` | Claude Code, switchers | `ClaudeProfiles.loginStatus(configDir:)`, `CredentialStore.accessToken(for:)` | never by the app | **no**: `loginStatus(configDir:)` calls `KeychainService.readPayload` directly → H-3. The pure half `CredentialStore.loginStatus(payloads:now:)` is testable. |
| Throwaway folder `<workRoot>/<UUID>` and its Keychain item | the CLI | `ClaudeSignIn.run` | `ClaudeSignIn.discard` (every exit), `sweepLeftovers` (older than 20 min) | yes: `workRoot`, `home`, `readItem`, `deleteItem` are injected |
| Own Keychain item `AgentsMonitor-account-<id>` | `CredentialStore.storeRemoteCredentials` (sign-in, paste), refresh write-back | `CredentialStore.accessToken(for:)` | `useClaudeCodeLogin` only; removing an account leaves it | **no**: `KeychainService.writeOwnedPayload` / `deleteOwnedPayload` run `/usr/bin/security` directly → tests never call them; the decisions around them are extracted (H-7, H-8) or injected (H-9) |
| Account list (`AgentsMonitor.accounts` in `UserDefaults.standard`), incl. `loginEmail` | `AppStore.save()` | `AppStore.bootstrap()` | a failed decode is replaced by discovery | **no**: `UserDefaults.standard` is hard-coded in `AppStore` → tests never call `bootstrap()` / `save()`; the decode is extracted (H-4). Full injection is out of this plan (section 3, not planned). |
| `AppStore.accountEmails` (email per Claude account) | `poll()` | `isAdded`, cards | each poll | **no**: built inside `poll()` → H-4 |
| Sign-in flow state (`running`, `url`, `error`) | `ClaudeSignInFlow` | the sheet that owns it | with the sheet | **no**: the flow calls `ClaudeSignIn.findClaude()`, the real cache folder, the real Keychain store, `AppStore.shared` and `NSAlert` → H-6 (decisions) and H-9 (environment) |

**Transitions the scenarios use**
1. Folder → row: `discover` → `loginStatus` (`none` / `live` / `stale`) → buttons (`Added`, `Add`, `Sign In…`, both).
2. Add: new account `.local(path)`, named by the folder's email or the folder name.
3. Sign in: `run` → exit 0 → read the throwaway item → keep only `claudeAiOauth` (needs `accessToken` and `refreshToken`) → compare emails → `Result` → the flow stores it (new own login, or the same account's login) → discard.
4. Sign in again: expected email = `loginEmail`, else the name when it contains `@`, else none (then a confirm alert).
5. Use Claude Code's login: own login → `.local(path)` on the same id; own item deleted.
6. Poll error → state: Claude Code login that ran out → `needsReauth`; own login that ran out → `needsCredentialsRepaste` (the only state with the "Sign in again…" link).

**Invariants**
- I1. A token, API key or config dir of the parent process never reaches the child `claude`.
- I2. After `run` returns or throws, its throwaway folder is gone and its Keychain item was deleted.
- I3. A login is stored only for the account the user meant; a wrong or unverified account is never stored silently.
- I4. One login = one account in the list: a sign-in never adds a second account for a login that is already monitored.
- I5. Decoding the saved account list never loses accounts because of one field or one element.
- I6. Changing an account's login kind keeps its id (history, alert memory and settings hang on the id).
- I7. The app's own Keychain items are written and deleted only through `/usr/bin/security` (no `SecItemAdd` / `SecItemDelete`).

## 2. Scenario catalogue

### 2.0 Already covered (do not duplicate)
| Existing test | Guards |
|---|---|
| `ClaudeSignInTests.testLoginStatus` | `none` for no payload, MCP-only item, blanked login; `live` for a future expiry (ms) and a missing expiry; `stale` for a past expiry; the freshest of two items decides |
| `ClaudeSignInTests.testDiscoverFindsUsedProfilesOnly` | `.claude-*` without `.claude.json` and non-folders are left out; the email comes from `.claude.json` |
| `ClaudeSignInTests.testFindClaudePrefersUserInstall` | `~/.local/bin/claude` is found with an empty PATH |
| `ClaudeSignInTests.testSignInURLAndLoginOnly` | the first `…/oauth/authorize` address is found; `loginOnly` keeps only `claudeAiOauth` and refuses a blank refresh token |
| `ClaudeSignInTests.testRunCopiesLoginAndCleansUp` | success path: payload, `--email` argument, case-insensitive email match, item read and deleted, folder gone |
| `ClaudeSignInTests.testWrongAccountIsRefusedAndCleanedUp` | another email → `wrongAccount`, one delete |
| `ClaudeSignInTests.testFailedOrEmptyLoginThrows`, `testTimeout`, `testCancelStopsTheRunAndSweepsLeftovers` | the failure kinds; an old leftover folder goes, a young one stays. None of them checks the Keychain delete (→ SI-03, SI-04) |
| `ClaudeSignInTests.testAccountLoginEmailRoundTrip`, `AgentsMonitorKitTests.testOldAccountBlobDecodesWithDefaults`, `testBlobWithoutProviderDecodesAsClaude` | `loginEmail` round trip; older blobs decode |
| `AgentsMonitorKitTests.testDefaultClaudeDirUsesUnsuffixedService`, `testVerifiedHashedDir`, `testDefaultDirChecksHashedAndUnsuffixedItems`, `testFreshestPayloadWins` | Keychain item names and the freshest-item rule |
| `AgentsMonitorKitTests.testExpiresAtAcceptsBothMillisecondsAndSeconds`, `testMergeCredentialsPreservesUnknownKeysAndWritesMillisecondExpiry` | expiry units, refresh merge |
| `AgentsMonitorKitTests.testClaudeEmailReadsOauthAccount`, `testClaudeEmailFallsBackToHomeFileForDefaultDir` | the `.claude.json` email and the home-file fallback |
| `AgentsMonitorKitTests.testAuthStatesNeverAlert`, `testAuthStatesAreNotSoftenedToStale` | login states never alert and are never shown as old numbers |
| `ClaudeSignInLiveTests` (opt-in, feature branch) | one real browser sign-in (→ SI-07) |

Not covered by any test today, and not by this plan (pre-existing, outside the change): the 401 retry-once rule (G1), the legacy Keychain item fallback (G4), the 30-minute negative cache after a Keychain denial (G6). They need a Keychain seam inside `CredentialStore` and a usage-client fake.

### PF — Profile folders and login status
Which folders the sheet lists, and how a folder's login reads: none, live or stale.

#### PF-01 | P0 | unit | GUARD | The list is ~/.claude first, then the used ~/.claude-* folders in name order, each with its email
- Status when built: GUARD.
- Given: a sandbox home with `.claude-zeta` created first and `.claude-alpha` second, both with `.claude.json` (emails `z@example.com`, `a@example.com`); `.claude` with no `.claude.json` inside but `<home>/.claude.json` holding `main@example.com`.
- When: `ClaudeProfiles.discover(home:)`.
- Then: paths are `[.claude, .claude-alpha, .claude-zeta]`, emails `[main@…, a@…, z@…]`.
- And: with `.claude` deleted, the list is `[.claude-alpha, .claude-zeta]` (no row for a missing default folder).
- Evidence: change behaviour 1 (`ClaudeSignIn.swift:20-32`). The existing discovery test has one `.claude-*` folder and no email for `.claude`.
- Discriminates: creation order opposite to name order — an unsorted listing fails; the home-level `.claude.json` — a lookup without the fallback gives no email for `.claude`; the deleted `.claude` — an unconditional first row fails.

#### PF-02 | P0 | unit | GUARD | A folder's login reads none, live or stale from its newest usable Keychain payload, to the second
- Given: a fixed clock `now` = 1 800 000 000 s (a real-size epoch: a value counts as milliseconds only above 1e12, so a small test clock would read the millisecond cases as seconds) and payload builders (fake tokens).
- When: `CredentialStore.loginStatus(payloads:now:)`.
- Then: expiry `now + 1 s` → `live`; expiry `== now` → `stale`; expiry `now − 1 s` → `stale`; the same three in milliseconds give the same answers.
- And: `[blanked login (empty tokens, expiry 0), login expiring now + 1 h]` → `live`; `[MCP-only item, login expired 1 h ago]` → `stale`; `[blanked login]` → `none`.
- And: a payload shaped like a setup-token profile's rewritten item (fresh expiry) reads `live`: the payload alone cannot tell the two apart (the limit behind PD-2).
- Evidence: change behaviour 2 (`CredentialStore.swift:173-178`), forensics C1. The existing test has no boundary and no blanked-plus-live pair.
- Discriminates: the clock at `expiry`, `expiry ± 1 s` — `<=` instead of `<` fails; the blanked item listed first with expiry 0 next to a live one — picking the first item, or counting blank logins, fails.

#### PF-03 | P1 | unit | GUARD | A Keychain read that is denied is not shown as "no login"
- Status when built: XFAIL-S.
- Given: H-3 reader that throws `CredentialError.denied` for the folder's items.
- When: `ClaudeProfiles.loginStatus(configDir:home:read:)`.
- Then: the result is not `.none`: the caller can tell "cannot read" from "no login".
- And: a reader that throws `notFound` for every item still gives `.none`.
- Evidence: forensics S2: `try?` at `ClaudeSignIn.swift:38` drops the error. The sheet then offers only Sign In… for a folder Claude Code keeps fresh, and Use Claude Code's Login Instead… answers "No Claude Code Login" (`SettingsView.swift:312-316`).
- Was: `.none`. Now `.stale` (a login may be there, can't vouch for it): the row offers Add and Sign In…, and the switch to it asks, then checks that login first (F-11).
- Discriminates: `denied` against `notFound` from the same reader — code that treats both alike fails one of the two asserts.

#### PF-05 | P1 | unit | GUARD | A folder with one denied and one readable Keychain item reads its status from the readable one
- Given: H-3 reader for `~/.claude` (two items: hashed and unsuffixed); the hashed item throws `denied`.
- When: `loginStatus` with the unsuffixed item a live login; missing (`notFound`); a blanked login (empty tokens, expiry 0).
- Then: live → `.live`; missing → `.stale`; blanked → `.stale`.
- Evidence: F-4: `denied` only counts when nothing else says; `loginStatus(payloads:)` drops blank tokens, so the status is tested, not `payloads.isEmpty`.
- Discriminates: "any denied → stale" fails the live row; ignoring `denied` fails the other two.

#### PF-04 | P0 | unit | GUARD | The claude CLI is found in the user's install places before PATH, and only when it can run
- Status when built: GUARD.
- Given: a sandbox home; executable fake files at `<home>/.local/bin/claude`, `<home>/.claude/local/claude` and `<sandbox>/pathdir/claude`; `path: "<sandbox>/pathdir"`.
- When: `ClaudeSignIn.findClaude(home:path:)`, then again after deleting the first hit, twice.
- Then: 1st `<home>/.local/bin/claude`; 2nd `<home>/.claude/local/claude`; 3rd `/opt/homebrew/bin/claude` or `/usr/local/bin/claude` when this Mac has one, else `<sandbox>/pathdir/claude`.
- And: a `claude` file without the execute bit in `<home>/.local/bin` is skipped.
- And: with no candidate anywhere (skip this assert when this Mac has a system-wide `claude`) the result is `nil`.
- Evidence: change behaviour 3 (`ClaudeSignIn.swift:88-94`). The existing test has one candidate and an empty PATH.
- Discriminates: all three candidates present at once — a PATH-first order returns the wrong one; the non-executable file — an existence check returns it.

### SI — Sign-in run
One run of `ClaudeSignIn`: the child process, its environment and arguments, what it returns, and what it leaves behind.

#### SI-01 | P0 | it | GUARD | The child claude gets a clean environment: no token, API key or config dir of the parent
- Given: the test process sets `CLAUDE_CODE_OAUTH_TOKEN=qa-fake-token`, `ANTHROPIC_API_KEY=qa-fake-key`, `CLAUDE_CONFIG_DIR=<sandbox>/parent-profile` (unset again in `tearDown`); a fake `claude` that writes the names of its environment variables and the value of `CLAUDE_CONFIG_DIR` to files.
- When: `run(expectedEmail: nil)`.
- Then: the child's variable names are exactly `HOME USER LOGNAME PATH LANG TMPDIR CLAUDE_CONFIG_DIR` (plus names the shell adds itself: `PWD SHLVL _ OLDPWD __CF_USER_TEXT_ENCODING`).
- And: the child's `CLAUDE_CONFIG_DIR` is a folder under `workRoot`, not `<sandbox>/parent-profile`; `HOME` is the injected home.
- And: `PATH` starts with the fake claude's own folder.
- Evidence: change behaviour 4, security line (`ClaudeSignIn.swift:133-139`). The existing assert (`token=key=`) cannot fail in a scrubbed test run: the parent has no such variables.
- Discriminates: the three variables set in the parent — a child that inherits the environment shows them.

#### SI-02 | P0 | it | GUARD | The email is passed to claude only when one is expected, and the sign-in address is reported once
- Status when built: GUARD.
- Given: a fake `claude` that records its arguments and prints two different `https://…/oauth/authorize…` lines.
- When: `run(expectedEmail: "me@example.com")`, then a second run with `expectedEmail: nil`.
- Then: arguments `auth login --claudeai --email me@example.com`, then `auth login --claudeai` (no `--email`).
- And: `onURL` is called exactly once per run, with the first address.
- Evidence: change behaviour 4 (`ClaudeSignIn.swift:131`, `:172-198`).
- Discriminates: the `nil` run — code that always appends `--email` fails; the second printed address — a scanner without the `sent` latch calls back twice.

#### SI-03 | P0 | it | GUARD | Every way a sign-in can end deletes the throwaway folder and its Keychain item
- Given: a fake Keychain (H-2) and one fake `claude` per case: success; exit 1; exit 0 with no item; exit 0 with an item whose refresh token is blank; exit 0 as another email than expected; sleeps past a 0.5 s timeout; cancelled after 0.3 s; a `claudePath` that does not exist.
- When: `run` for each case.
- Then: the result is, in order, a `Result`, `exited(1)`, `noLogin`, `noLogin`, `wrongAccount`, `timedOut`, `cancelled`, `claudeNotFound`.
- And: in every case `workRoot` is empty afterwards, and the delete calls hold exactly one name, `Claude Code-credentials-<hash of that run's folder>` (for `claudeNotFound`: one name with the prefix `Claude Code-credentials-`).
- Evidence: change behaviour 4 ("cleanup always"), forensics C4: 4 such items were left behind by the old manual recipe; the existing tests assert the delete only for success and wrong account.
- Discriminates: eight different endings in one table — a cleanup placed after any of the `throw`s (instead of the `defer`) fails that row.

#### SI-04 | P0 | it | GUARD | Leftover folders older than 20 minutes are removed with their Keychain item at the next run; younger ones stay
- Status when built: GUARD.
- Given: `workRoot` holds `<UUID-a>` created 21 min ago, `<UUID-b>` created 19 min ago and `notes` (not a UUID) created 60 min ago; a fake `claude` that exits 1 at once.
- When: one `run`.
- Then: `<UUID-a>` is gone and the delete calls contain its item name; `<UUID-b>` and `notes` still exist and their item names were never deleted.
- Evidence: change behaviour 5 (`ClaudeSignIn.swift:216-225`). The existing test checks only the folders.
- Discriminates: 19 against 21 minutes — a sweep without the age test removes the running sign-in's folder; the `notes` folder — a sweep without the UUID test removes it.

#### SI-05 | P1 | it | GUARD | A Keychain item whose delete failed is deleted at a later run
- Status when built: XFAIL-S.
- Given: the fake Keychain refuses the first delete of the throwaway item (the item stays); run 1 succeeds.
- When: anything still in `workRoot` is aged to 21 min, then run 2 (a fake that exits 1).
- Then: the fake Keychain no longer holds run 1's throwaway item.
- Evidence: forensics C4 (new flow, suspected): `discard` ignores a failed delete and removes the folder (`ClaudeSignIn.swift:209-212`); the sweep is keyed on folders (`:216-223`), so the item is never tried again. `deleteOwnedPayload` swallows errors and a 5 s watchdog can end it early (`KeychainService.swift:174-176`, `:193-199`).
- Was: the item stayed for good; it held a full login. Now `discard` keeps the folder when the item's delete did not succeed, so the sweep retries it.

#### SI-08 | P1 | it | GUARD | A refused delete keeps the sign-in folder only until the item is gone
- Given: a normal fake Keychain; then one that refuses the first delete.
- When: a successful `ClaudeSignIn.run` with each.
- Then: the normal run leaves no folder in `workRoot`; the refused one leaves exactly one (not aged), so the next sweep can retry the item.
- Evidence: F-5, `discard` removes the folder only when `deleteItem` returns true.
- Discriminates: a fix that keeps every folder fails the normal run; the old code fails the refused run. SI-05 covers the retry.

#### SI-06 | P1 | unit | GUARD | The app's own Keychain items are written and deleted only through /usr/bin/security
- Status when built: GUARD.
- Given: the Swift sources under `AgentsMonitorKit/Sources` and `AgentsMonitor/` (found from `#filePath`).
- When: the test searches them for `SecItemAdd(`, `SecItemUpdate(` and `SecItemDelete(` calls.
- Then: 0 hits. `SecItemCopyMatching(` appears only in `KeychainService.swift`.
- Evidence: forensics G5 (fix 1.6.1, no test): an item made by `SecItemAdd` asks for consent after every update. The change adds one writer (`SettingsView.swift:811`) and two deleters (`ClaudeSignIn.swift:79`, `SettingsView.swift:329`).

#### SI-07 | P0 | live | CONTRACT | The real claude CLI leaves the login and the email where the fake puts them
- Given: the opt-in test `ClaudeSignInLiveTests` (variable `AM_LIVE_SIGNIN=<email>`; `qa.sh` scrubs it), the real `claude` and a real account; the owner's OK for that run.
- When: one real browser sign-in in a throwaway folder.
- Then: exit 0; the item `Claude Code-credentials-<sha256(folder)[:8]>` holds `claudeAiOauth` with both tokens; `<folder>/.claude.json` holds `oauthAccount.emailAddress`; the folder and the item are gone afterwards.
- Evidence: passed once on the feature branch (2026-12-17). The hash rule matches real items (forensics C4).
- And: never part of `qa.sh`; repeat it when the CLI's sign-in output or storage changes. It is the only check of the fake's honesty (SF-05 depends on when the CLI writes the email).

### SF — Sign-in flow (store the result)
What the app does with a finished sign-in: add an account, replace an account's login, ask first, or save nothing.

#### SF-01 | P0 | unit | GUARD | A sign-in for a new account adds one own login named by its email
- Status when built: GUARD.
- Given: H-6 plan function; an empty account list; no account id; result email `new@example.com`; fallback name `.claude-work`.
- When: the plan is made and applied to the list.
- Then: one new account: kind own login, provider Claude, name `new@example.com`, `loginEmail` `new@example.com`; no question asked.
- Evidence: change behaviour 7 (`SettingsView.swift:810-815`).

#### SF-02 | P0 | unit | GUARD | Sign in again with a known email replaces the login of the same account and keeps everything else
- Status when built: GUARD.
- Given: a list with own login X (`loginEmail` `x@example.com`, placement Popover, desktop alerts off, a topic override) and two other accounts; account id X; expected `x@example.com`; result email `X@Example.com`.
- When: the plan is made and applied.
- Then: the plan is "replace X's login" with no question; the list has the same 3 ids in the same order; X keeps name, placement, alert switches and override; X's `loginEmail` is the result email.
- Evidence: change behaviour 7 (`SettingsView.swift:816-818`), invariant I6.
- Discriminates: three accounts with X in the middle — a plan that appends, or that touches index 0, changes the id list or another account.

#### SF-03 | P0 | unit | GUARD | Sign in again expects the remembered email, else a name that is an email, else nobody
- Status when built: GUARD.
- Given: H-6 `expectedEmail(for:)`; three own logins: (a) `loginEmail` `a@example.com`, name `b@example.com`; (b) no `loginEmail`, name `b@example.com`; (c) no `loginEmail`, name `acct#1`.
- When: the expected email is asked for each.
- Then: (a) `a@example.com`; (b) `b@example.com`; (c) none.
- Evidence: change behaviour 10 (`SettingsView.swift:1012-1013`).
- Discriminates: (a) carries two different emails — preferring the name fails; (c) has no `@` — using any name as the email fails.

#### SF-04 | P0 | unit | GUARD | Sign in again without a known email asks the user who signed in before it saves
- Status when built: GUARD.
- Given: the real-shape list; account id of `acct#2`; no expected email; result email `p2@example.com`.
- When: the plan is made.
- Then: the plan is "confirm, then replace `acct#2`'s login", and it carries the result email and the account name for the question.
- And: the same input with expected `p2@example.com` gives "replace" with no question.
- Evidence: change behaviour 7 (`SettingsView.swift:801-809`), forensics C2: 6 of 6 own logins in the field have no email, so every one of their sign-ins takes this path.
- Discriminates: expected email present against absent — a plan that never asks, or always asks, fails one of the two.

#### SF-05 | P0 | it | GUARD | A sign-in whose email cannot be read is never saved without a check when an email was expected
- Status when built: XFAIL-S.
- Given: a fake `claude` that exits 0 and leaves a usable item but writes no `oauthAccount.emailAddress` (one case: no `.claude.json`; one case: `{}`); expected `me@example.com`; one case with an account id, one without.
- When: `ClaudeSignIn.run`, and, when it returns, the H-6 plan for its result.
- Then: either `run` throws, or the plan is a "confirm first" plan. It is never a silent "replace" or "append". Refusing and asking first both satisfy the intent "wrong account → nothing saved"; the fix picks one.
- And: the same fake writing `me@example.com` gives a silent "replace" (with an account id) and, with no account id on a list holding an own login without an email, a plan that asks which account (SF-06; a control).
- Evidence: forensics S1: `if let expectedEmail, let email, …` (`ClaudeSignIn.swift:121`) skips the comparison when the email is missing. The browser approves whoever is signed in (a wrong-account approval happened once in the field).
- Was: the login was returned and stored; a new account was named after the folder. Now `run` throws `unknownAccount` when an email was expected and none can be read.
- Discriminates: email missing against email present with the same expected email — code that always asks, or never asks, fails one side.

#### SF-06 | P0 | unit | GUARD | A sign-in from a folder row does not silently add a second account when own logins without an email exist
- Status when built: XFAIL-C (PD-3 answered B; fixed by F-3 part 2).
- Given: the real-shape list (6 own logins, plain names, no `loginEmail`); no account id (the row's Sign In…); expected and result email `p3@example.com` (the login `acct#3` already monitors).
- When: the plan is made.
- Then: the plan asks, with the 6 own logins as the choices next to "A new account" (SF-20 runs the answers).
- And: with an empty list, and with a list whose own logins all have a `loginEmail` different from the result, the plan is "append".
- Evidence: forensics C2: 6 of 6 own logins in the field have neither an email name nor `loginEmail`, so `isAdded` (`SettingsView.swift:952-960`) misses them, the row shows Sign In…, and `SettingsView.swift:812-815` appends a 7th own login for a login that is already monitored.
- Was: "append": two accounts, two Keychain items and two polls for one login. Now the plan asks which account this is (`ClaudeSignInFlow.unclaimedOwnLogins`).
- Discriminates: lists with and without an email-less own login — asking always, or never, fails one side.

#### SF-07 | P1 | unit | GUARD | A new sign-in as an email that an own login already has updates that account instead of adding one
- Status when built: XFAIL-S.
- Given: a list with own login X (`loginEmail` `x@example.com`); no account id, no expected email (Sign In to Another Account…); result email `X@Example.com`.
- When: the plan is made and applied.
- Then: the plan asks which account this is (SF-18); answered "X", the list still has the same ids, and X is the account that gets the login.
- And: result email `other@example.com` gives "append".
- Evidence: `SettingsView.swift:812-815` appends whenever no account id was passed. The browser approves whoever is signed in, so this button can return an account that is already in the list.
- Was: a second account for the same email. Now `plan` offers the own login that already has that email (it asks, SF-18; the row door that names the folder's email replaces silently).
- Discriminates: a matching against a non-matching result email (case differs on purpose) — a case-sensitive match, or no match at all, fails.

#### SF-20 | P0 | it | GUARD | The answer to "which account is this sign-in?" decides where the login goes; a pick removed meanwhile stores nothing
- Status when built: GUARD.
- Given: the real-shape list; the row's Sign In… for `p3@example.com` (fake `claude` returns it).
- When: the flow runs and the question is answered: Cancel, "A new account", `acct#3`, and `acct#3` again but removed while the question is open.
- Then: Cancel stores nothing and leaves the list; "A new account" stores for the new account and no other account gets an email; `acct#3` stores for its id, adds no account and gets `loginEmail` `p3@example.com`; the removed pick stores nothing.
- Evidence: F-3 part 2 (PD-3 B) and review must-fix 1: the question is resolved before F-6's guards and the store; otherwise a removed pick is written to an orphan item.
- Discriminates: a question resolved after the guards stores for the removed account; a "new" answer that touches `acct#3` fails.

#### SF-21 | P1 | unit | GUARD | The chooser maps each pick to its own account when names repeat
- Status when built: GUARD.
- Given: candidates named [Work, Work, Home, "A new account"]; `ClaudeSignInFlow.chooserPopup` and `choice(forTag:candidates:)`.
- When: the pop-up is built and each of its items is mapped to a choice by its tag.
- Then: five items, the repeated names kept, "A new account" selected; item 0 is `.newAccount`, every other item is `.existing` of its own candidate's id.
- Evidence: 73970ae review must-fix 1: `addItem(withTitle:)` drops a repeated title, so a pick shifted by one and the sign-in overwrote the wrong account's login.
- Discriminates: building by title gives 3 items and maps "Home" to the second Work.

#### SF-14 | P1 | unit | GUARD | A sign-in as a Claude Code login's email still adds an own login
- Given: a list with only a Claude Code login `y@example.com`; no account id; result email `y@example.com`.
- When: the plan is made.
- Then: the plan is "append" of an own login with `loginEmail` `y@example.com`.
- Evidence: F-3 part 1 matches only own logins; matching a Claude Code login would convert it without asking.
- Discriminates: a match that ignores the account kind turns this into a replace and fails.

#### SF-18 | P1 | it | GUARD | Sign In to Another Account… as an email an own login has asks first, and the default keeps both
- Status when built: GUARD.
- Given: a list [Claude Code login y, own login X `x@example.com`, name "Work"]; no account id, no expected email; result `X@Example.com`.
- When: the plan is made, and the flow runs with each answer: Cancel, "A new account", the existing account X.
- Then: the plan asks (candidates: X only); Cancel stores nothing and leaves the list; "A new account" stores for a new account with that `loginEmail` and leaves X as it was; X stores for X's id and adds no account.
- And: the row's Sign In… (expected email given) still replaces X silently.
- Evidence: F-3 review: one email can belong to several Claude organizations; the sign-in that used to add the second one now overwrote the first organization's working login without a question. "A new account" is the chooser's selected default.
- Discriminates: a silent replace fails the asked/answers check; a plan that always asks fails the row-door check; a "new" answer that touches X fails.

#### SF-19 | P1 | unit | GUARD | Sign in again for a Claude Code login expects the folder's email
- Status when built: GUARD.
- Given: `ClaudeSignInFlow.signInAgainExpectedEmail(for:accountEmails:)`; a Claude Code login with a known folder email; an own login with no email and a plain name; an own login with `loginEmail`.
- When: called for each.
- Then: the folder's email; nil; the own login's email.
- Evidence: F-2: the sheet built a throwaway own-login probe, so a Claude Code login's folder email was never the expected one.
- Discriminates: ignoring the known email fails the first; inventing an email for the plain-named own login fails the second (SF-04: it asks first).

#### SF-08 | P1 | unit | GUARD | Each way a sign-in fails has its own plain message, and a cancel has none
- Status when built: GUARD.
- Given: H-6 makes `ClaudeSignInFlow.message(_:expected:)` reachable.
- When: it is called for `cancelled`, `claudeNotFound`, `timedOut`, `exited(1)`, `noLogin`, `wrongAccount("b@example.com")` with expected `a@example.com`, and a non-sign-in error.
- Then: `cancelled` → no message; `timedOut` mentions 10 minutes; `exited` and `noLogin` say nothing was saved; `wrongAccount` names both `b@example.com` and `a@example.com` and says nothing was saved; the other error starts with "Couldn't save the login".
- Evidence: change behaviour 7 (`SettingsView.swift:831-841`).
- Discriminates: seven inputs, five different texts — a shared fallback text for all fails; `cancelled` returning any text fails.

#### SF-09 | P0 | it | GUARD | A sign-in started from a sheet still stores the login after that sheet is gone
- Status when built: GUARD.
- Given: H-9 environment (fake `claude` that waits 0.5 s, fake Keychain, a recording login store, an in-memory account list, a confirm answer); the test starts the flow and drops its only reference to it at once.
- When: the fake finishes.
- Then: the login store was called once, with a payload whose only top-level key is `claudeAiOauth`, for the new account's id; the list has that account; the throwaway folder and item are gone.
- And: a no-email sign in again whose confirm answer is Cancel calls the login store 0 times and leaves the list unchanged.
- And: a sign-in that ends in `wrongAccount` calls the login store 0 times.
- Evidence: change known risk: the popover closes when the browser comes forward; the flow must still store (`SettingsView.swift:768-770`, `:793-826`).
- Discriminates: Use This Login against Cancel, and right against wrong account — a store call placed before the question or before the email check shows up as 1 call.

#### SF-10 | P1 | manual | XFAIL-S | The question and the error of a sign-in are visible after the browser took the focus
- Given: the installed app, an own login without `loginEmail`, a browser signed in to claude.ai.
- When: (1) popover › expired own login › "Sign in again…" › Sign In…; approve in the browser; stay in the browser. (2) the same, but approve as another account than the expected one, for an own login with `loginEmail`.
- Then: (1) the "Signed In as …" question comes to the front within 2 s, above the browser. (2) the user sees "You signed in as … Nothing was saved" without reopening anything.
- Evidence: forensics S3: the flow outlives its sheet; the alert is opened by an accessory app while the browser is frontmost (`SettingsView.swift:801-808`); `flow.error` is shown only by the sheet that owns the flow (`:845-861`), and the popover closes on any app switch. Three earlier fixes were about windows opening behind other apps.
- Today: expected: the question can open behind the browser; the error is lost with the sheet.
- And: manual because the answer depends on window order on the real screen; no headless check decides it. It opens Settings or the popover, one sheet and the browser.

#### SF-11 | P2 | it | GUARD | A sign-in that finishes after its account was removed stores nothing
- Status when built: XFAIL-S.
- Given: H-9 environment; a sign in again for own login X with a known email; the test removes X from the list while the fake `claude` waits.
- When: the fake finishes with X's email.
- Then: the login store was called 0 times, or its item for X was deleted again; the list is unchanged.
- Evidence: forensics S4: `SettingsView.swift:811` stores before it looks for the account (`:816-817`); nothing deletes the item later.
- Was: a Keychain item with a fresh login for an account that no longer existed. Now `start` checks the account is still listed before the store and again after it (deleting the item if it vanished).

#### SF-15 | P2 | it | GUARD | A new-account sign-in stores its login even when another account was removed meanwhile
- Given: H-9 environment; list [a, acct#2]; no account id; the test removes acct#2 while the fake waits; result `new@example.com`.
- When: the fake finishes.
- Then: the login store was called once and the new account is appended.
- Evidence: F-6 checks only plans that replace an account.
- Discriminates: a check that refuses whenever the list changed fails; the `.append` exemption is the negative.

#### SF-16 | P2 | it | GUARD | An account removed while its login is being stored loses that login again
- Given: H-9 environment whose `storeLogin` also removes the account (a removal landing during the store); sign in again for own login X.
- When: the flow finishes.
- Then: the Keychain delete for `AgentsMonitor-account-<X id>` was called, the list has no X, and no refresh ran.
- Evidence: F-6 post-store check (`SettingsView.swift` `ClaudeSignInFlow.start`).
- Discriminates: a fix with only the pre-store check leaves the item and fails.

#### SF-30 | P1 | it | GUARD | Quitting while a finished sign-in is being saved lists its account once
- Given: H-9 environment; a new sign-in whose login store takes 0.5 s, once accepted and once refused.
- When: the app quits during the store.
- Then: accepted: the account is in the list, and once after the flow ends; refused: it is not. No refresh, no alert.

#### SF-31 | P1 | it | GUARD | Quitting during the browser step leaves nothing behind
- Given: H-9 environment; a fake `claude` that waits 8 s in the browser step.
- When: the app quits.
- Then: the throwaway folder and its Keychain item are gone; nothing is stored and the list is empty.

#### SF-32 | P2 | it | GUARD | A browser step that will not stop does not cost another sign-in its account
- Given: one flow whose fake `claude` ignores the stop, one flow whose login is being saved for 1 s.
- When: the app quits with a browser limit of 0.2 s.
- Then: the saved login's account is in the list, and the quit ends in under 2.5 s.

#### SF-12 | P2 | it | GUARD | A sign-in whose sheet closed before it ended still tells the user why it failed
- Status when built: XFAIL-S.
- Given: H-9 environment with H-11's recorded `report`; sign in again for own login X with `loginEmail` `a@example.com`; the fake `claude` waits 0.5 s and signs in as `b@example.com`; the test drops its only reference to the flow at once, as SF-09 does, so no sheet shows `flow.error`.
- When: the fake finishes.
- Then: `report` was called once, with the text SF-08 gives for `wrongAccount("b@example.com")` with expected `a@example.com`.
- And: the login store was called 0 times and the list is unchanged.
- And: the same run signed in as `a@example.com` calls `report` 0 times; a run the test cancels calls `report` 0 times.
- Evidence: forensics S3: the flow outlives its sheet by design (`SettingsView.swift:790-792`), but its catch writes the failure only to `flow.error` (`:862-864`), and `SignInStatus` inside the sheet that started it is the only reader. The popover's sheet (`PopoverView.swift:47-52`) is gone once the browser comes forward. The "Signed In as …" question coming to the front is on-screen only and stays with SF-10.
- Was: `report` was never called; the failure was lost with the sheet. Now `start`'s catch calls `env.report` when no sheet is open or Agents Monitor is not in front (default: an alert brought to the front).
- Discriminates: a wrong-account end against a good end and a cancel — reporting every end, or none, fails one side.

#### SF-13 | P0 | it | GUARD | A sign-in with no expected email still returns the login when its email cannot be read
- Given: a fake `claude` that exits 0, leaves a usable item and writes no `.claude.json`; expected email nil (Sign In to Another Account…).
- When: `ClaudeSignIn.run(expectedEmail: nil)`.
- Then: it returns the login with `email == nil` (the new account is named by the fallback); it does not throw.
- Evidence: F-1 refuses a sign-in whose email cannot be read only when an email was expected (`ClaudeSignIn.run`).
- Discriminates: a fix that throws on any missing email fails this; SF-05 holds the other side.

#### SF-17 | P2 | it | GUARD | A failure shown by an open sheet in front is not also raised as an alert
- Given: H-9 environment with `isFrontmost` injected; sign in again for own login X; the fake signs in as another account (and once as the right one, cancelled).
- When: the flow ends.
- Then: sheet open and app in front: 0 `report` calls, `flow.error` set. Sheet open but app not in front (the browser is): 1 call. No sheet: 1 call. Cancelled, no sheet: 0 calls.
- Evidence: F-10; `shouldReport(viewers:frontmost:)`. The popover's sheet may stay "open" (view not torn down) while hidden, so `viewers` alone is not enough.
- Discriminates: a rule on `viewers` alone fails the not-in-front case; a rule that always reports fails the in-front case.

#### SF-22 | P2 | it | GUARD | The sign-in sheet's own Cancel stops a running sign-in
- Status when built: GUARD.
- Given: H-9 environment; sign in again for own login X; the fake waits 3 s and then signs in as another account; no sheet in front.
- When: the sheet's Cancel path (`cancelAndClose`) runs 0.3 s in, and in a control the sheet is only closed.
- Then: after Cancel the flow is not running and no alert is raised; in the control the flow still runs and its failure is reported as an alert.
- Evidence: check B NEW8: Cancel only dismissed the sheet, so `claude auth login` ran up to 10 minutes and its failure then raised an alert that took focus.
- Discriminates: a Cancel that only closes leaves the flow running (first assert fails). Not covered: the button's wiring to `cancelAndClose` (SwiftUI, no on-screen run).

### SH — Add Claude Account sheet rows
What each folder row of + › Claude Account… offers, and when a folder counts as already added.

#### SH-01 | P0 | unit | GUARD | A row offers Added, a spinner, Add and Sign In, or Sign In alone, by login status
- Status when built: GUARD.
- Given: H-5 `rowActions(status:added:)`.
- When: it is called for every status (not checked yet, `none`, `stale`, `live`) with `added` true and false.
- Then: `added` true → `[Added]` for every status; not checked yet → `[spinner]`; `stale` → `[Add, Sign In…]` in that order; `none` → `[Sign In…]`.
- Evidence: change behaviour 8 (`SettingsView.swift:920-937`). `live` is SH-02.
- Discriminates: `stale` against `none` against added — swapping two branches, or dropping Add for `stale`, fails.

#### SH-02 | P0 | unit | DECISION | A folder whose login reads live offers Add only
- Status when built: DECISION (PD-2).
- Given: H-5 `rowActions(status:added:)`.
- When: status `live`, not added.
- Then: `[Add]` (PD-2 default = today).
- Evidence: forensics C1: a setup-token profile whose item was just rewritten is expected to read `live` and then gets no Sign In… in its row; that the item reads `live` in the field is suspected only (the expiry was not read). `SettingsView.swift:926-928`.
- Discriminates: the `live` input — option B of PD-2 returns `[Add, Sign In…]` and fails this assert.

#### SH-03 | P0 | unit | GUARD | A folder counts as added by its path, or by its email under any Claude account
- Status when built: GUARD.
- Given: H-5 `isAdded(profile:accounts:accountEmails:)`; folder F (`<home>/.claude-work`, email `me@example.com`).
- When: it is asked against one-account lists.
- Then: added for: a Claude Code login on F's path; an own login named `ME@example.com`; an own login with `loginEmail` `me@example.com`; a Claude Code login on another path whose polled email is `me@example.com`.
- And: not added for: a Codex account named `me@example.com`; an own login named `acct#1` without email; a Claude account with another email; and, for a folder without an email, any account that is not on its path.
- Evidence: change behaviour 8 (`SettingsView.swift:952-960`).
- Discriminates: four ways to match and four near misses — a match by name only, a case-sensitive match, or one that ignores the provider, fails at least one line.

#### SH-04 | P1 | unit | GUARD | Add makes a Claude Code login for that folder, named by its email or else by the folder
- Status when built: GUARD.
- Given: H-5 `newLocalAccount(for:)`; folder `<home>/.claude-work` once with email `me@example.com`, once without.
- When: the account is built.
- Then: kind Claude Code login on that path, provider Claude; name `me@example.com`, or `.claude-work` without an email; no `loginEmail`.
- Evidence: change behaviour 8 (`SettingsView.swift:970-977`).
- Discriminates: the folder with and without an email — always using the folder name, or an empty name without an email, fails one of the two.

#### SH-05 | P1 | unit | GUARD | A row's Add does not silently add a second account when own logins without an email exist
- Status when built: XFAIL-C (PD-3 answered B; fixed by F-3 part 2).
- Given: H-10 `AddClaudeAccountSheet.addPlan(profile:accounts:)`; the real-shape list (6 own logins, plain names, no `loginEmail`); folder `<home>/.claude-p3` with email `p3@example.com` (the login `acct#3` already monitors).
- When: the row's Add is planned.
- Then: the plan asks: the user is asked whether this folder is the login of one of the own logins without an email, and the 6 own logins are the choices next to "A new account" (PD-3 default, the same question as SF-06).
- And: with an empty list, with a list whose own logins all have a `loginEmail` different from `p3@example.com`, and with the real-shape list but a folder without an email (nothing to name in the question), the plan is a plain add of `newLocalAccount(for:)`.
- Evidence: forensics C2: 6 of 6 own logins in the field have neither an email name nor `loginEmail`, so `isAdded` misses them (SH-03) and the row offers Add. Both Add buttons (`SettingsView.swift:1012`, the stale row; `:1015`, the live row) call `addLocal` (`:1075-1081`), which appends with no check and never goes through the sign-in plan, so a fix to the plan alone (SF-06) leaves this door open. The folders behind the field's own logins look stale, so their rows show Add next to Sign In….
- Was: a plain add: a Claude Code login on the folder next to the own login of the same claude.ai account; two cards and two polls per cycle on one usage bucket, and the twin shows "Login token expired" when the folder's login is stale. Now `addPlan` asks, and `applyAdd` applies the answer (SH-06).
- Discriminates: lists with and without an email-less own login, and a folder with and without an email — asking always, or never, fails one side.

#### SH-06 | P1 | unit | GUARD | Picking an existing own login at a folder's Add adds nothing and records the folder's email on that account
- Status when built: GUARD.
- Given: `AddClaudeAccountSheet.applyAdd(_:choice:accounts:email:)`; the real-shape list; folder `.claude-p3` with `p3@example.com`.
- When: applied with the answers `acct#3`, "A new account" and Cancel.
- Then: `acct#3`: same ids, `acct#3` gets `loginEmail` `p3@example.com`, stays an own login, no other account gets an email; "A new account": one Claude Code login on the folder is appended; Cancel: nothing (nil).
- Evidence: F-3 part 2 / SH-05: Add on a setup-token folder must not convert the own login; the recorded email stops the question coming back for that account.
- Discriminates: an Add that converts the account or appends anyway fails the first; a "new" answer that records the email fails the second.

### CV — Use Claude Code's login instead
Turning an own login into a Claude Code login of a chosen folder, on the same account.

#### CV-01 | P0 | unit | GUARD | The switch is refused without a login in the folder, warned when that login is stale, plainly confirmed when live
- Status when built: GUARD.
- Given: H-7 `convertPlan(status:)`.
- When: it is called with `none`, `stale` and `live`.
- Then: `none` → refuse (nothing changes); `stale` → confirm with the "hasn't refreshed that login lately" warning; `live` → confirm without the warning.
- Evidence: change behaviour 9 (`SettingsView.swift:312-323`).
- Discriminates: the three statuses give three different outcomes — a missing warning for `stale`, or a refusal that also hits `stale`, fails.

#### CV-02 | P0 | unit | GUARD | The switch keeps the account's id and settings and deletes nothing
- Status when built: GUARD.
- Given: H-7 `converted(_:toFolder:)`; own login X (placement Popover, desktop alerts off, a topic override, `loginEmail` set) between two other accounts.
- When: X is converted to `<home>/.claude-work`.
- Then: X's kind is a Claude Code login on that path; id, name, placement, alert switches and override are unchanged; the other two accounts are untouched.
- And: the switch deletes no Keychain item (X's own item stays until X is removed, AC-04).
- Evidence: change behaviour 9 (`SettingsView.swift:326-329`), invariant I6, forensics C3 (the account moves to the login kind with the blind time, so it must stay the same account).
- Discriminates: X in the middle of three accounts — a conversion that builds a new account changes the id.
- Was: the test also named `AgentsMonitor-account-<X's id>` as the item to delete. Now `converted` returns the account only (lead decision: the own login is kept until removal).

#### CV-03 | P2 | unit | DECISION | The switch is offered for any folder, also one that belongs to another email
- Status when built: DECISION (PD-4).
- Given: H-7 `convertPlan(status:accountEmail:folderEmail:)`; own login with `loginEmail` `a@example.com`; a folder with email `b@example.com`, status `live`.
- When: the plan is made.
- Then: confirm without a mismatch warning (PD-4 default = today; the alert text already shows the folder's email).
- Evidence: forensics S9: `SettingsView.swift:318-327` accepts any folder; a mix-up joins two accounts' history under one id.
- Discriminates: two different emails — option B of PD-4 adds a warning (or refuses) and fails this assert.

#### CV-04 | P2 | unit | GUARD | The switch happens only after the folder's Claude Code login has read usage once
- Status when built: XFAIL-S.
- Given: H-12 `AccountsTab.convertAfterProbe(_:)`, the decision taken on the result (`AccountState`) of one usage read through the folder's login (`AppStore.probe`), after the user confirmed the switch.
- When: it is called with the read results `needsReauth`, `keychainDenied`, `notLoggedIn`, `rateLimited(until: now + 60 s)` and `failed("HTTP 500")`.
- Then: each returns false: the account stays an own login (alert with the reason).
- And: `ok(<a usage snapshot>)` returns true: the account switches (the own Keychain item stays until the account is removed).
- Evidence: `useClaudeCodeLogin` switched the kind and deleted the own item right after the confirm, before any read of the folder's login; `convertPlan` lets a folder whose login status is `stale` through with a warning only. A setup-token folder reads `stale`, and its local token fails: the account showed "Login token expired" and only a new browser sign-in brought its login back.
- Was: true for every read result (no read was made; the delete ran at once). Now the switch waits for one good read, and never deletes the own item.
- Discriminates: `ok` against five failing read results — switching always, or never, fails one side.

#### CV-05 | P2 | unit | GUARD | Only a good read switches, not a last-good snapshot behind a failed read
- Given: H-12 `convertAfterProbe(_:)`.
- When: it is called with `stale(<snapshot>, error: "HTTP 500")` and with `ok(<snapshot>)`.
- Then: `ok` → true; `stale` → false (its numbers come from an earlier read, not through this login).
- Evidence: F-11 review: the decision is on the probe result, and a state that merely carries a snapshot is not proof.
- Discriminates: a rule "any state with numbers" fails the `stale` side; "never" fails `ok`.

### AC — Account list on disk
The saved account list: the new `loginEmail` key, and what a bad entry costs.

#### AC-01 | P0 | unit | GUARD | The saved account list decodes with, without and with a null login email, and keeps ids
- Status when built: GUARD.
- Given: the real-shape list as JSON written by the previous version (no `loginEmail` key), the same with `"loginEmail": null` on one own login, and the same with `"loginEmail": "p1@example.com"` on one.
- When: each is decoded as `[Account]`, re-encoded and decoded again.
- Then: 8 accounts every time, same ids and kinds in the same order; `loginEmail` is nil, nil and `p1@example.com`; an account without `loginEmail` is encoded without that key.
- Evidence: change behaviour 6 (`Models.swift:136,155,169,187`), forensics G3 (fix 1.2.0: a strict decode once reset the whole list). The `null` form has no test.
- Discriminates: key absent, null and set — a non-optional decode fails the first two; an encoder that always writes the key fails the last assert.

#### AC-02 | P0 | unit | GUARD | An own login shows the email it signed in as; a Claude Code login shows its folder's email
- Status when built: GUARD.
- Given: H-4 `accountEmails(for:readFolderEmail:)`; an own login with `loginEmail` `own@example.com`; an own login without; a Claude Code login on a folder whose email is `folder@example.com` and that still carries `loginEmail` `old@example.com` (converted earlier); a Codex login.
- When: the email map is built.
- Then: `own@example.com` for the first; no entry for the second; `folder@example.com` for the third; no entry for Codex.
- Evidence: change behaviour 6 (`AppStore.swift:331-336`), forensics S9 (`loginEmail` stays after a conversion).
- Discriminates: the converted account carries two emails — preferring `loginEmail` for every kind shows the old one.

#### AC-03 | P1 | unit | GUARD | One unreadable account entry does not cost the other accounts
- Status when built: XFAIL-S.
- Given: H-4 `decodeAccounts(_:)`; a saved list of 3 accounts where the middle one has `"loginEmail": 7`; a second list where the middle one has a kind this version does not know.
- When: each list is decoded.
- Then: the two good accounts are returned, in order.
- And: a well-formed list returns all its accounts; data that is not a JSON array returns nothing (outside `knownBug`).
- Evidence: forensics G3: one bad element fails the whole `[Account]` decode; `AppStore.swift:171-181` then replaces the list with discovered folders and saves over it, so every own login is lost and its Keychain item orphaned. `loginEmail` is a new key in that list.
- Was: no accounts were returned. Now `decodeAccounts` decodes per entry and drops only the one it cannot read.

#### AC-05 | P1 | unit | GUARD | A saved account list that cannot be read is backed up before discovered folders replace it
- Status when built: XFAIL-S.
- Given: H-4 `accountsToLoad(saved:discover:)` and `unreadableBackup(saved:)`; `discover` returns one Claude Code login.
- When: `accountsToLoad` is called with no saved data, with a well-formed list of 3, and with saved data that does not decode.
- Then: undecodable data → the discovered account is used (the app keeps working), and `unreadableBackup` returns the same bytes.
- And: no saved data → the discovered account (first run); a well-formed list → its 3 accounts.
- Evidence: forensics G3: `AppStore.swift` treats "no saved list" and "a list that failed to decode" alike, then `save()` writes the discovered folders over the saved list. Every own login is lost and its Keychain item orphaned.
- Was: the saved list was overwritten at launch with nothing kept. Now `init` copies the bytes to `AgentsMonitor.accounts.unreadable` first (lead decision: keep the discovered-folders fallback, back up first).
- Discriminates: no data against unreadable data — code that treats both alike fails one side.

#### AC-06 | P1 | unit | GUARD | Only an account list that loads short is backed up
- Given: `unreadableBackup(saved:)`; inputs: nil, a well-formed list of 3, `[]`, a list with one bad entry, `not json {`, `{"a":1}`.
- When: each is asked.
- Then: nil, 3 and `[]` → nothing; the bad-entry list, the non-JSON text and the non-array object → the saved bytes.
- Evidence: F-8; a count comparison written on optionals reads `nil == nil` as "nothing lost" for non-arrays.
- Discriminates: a backup of every blob fails the well-formed case; a check on the count alone fails the non-array cases.

#### AC-04 | P2 | unit | GUARD | Removing a Claude account also removes the login the app stored for it
- Status when built: XFAIL-S.
- Given: H-8 `keychainItemsToDelete(onRemove:)`; an own login X; a Claude Code login L; a Codex account.
- When: it is asked for each.
- Then: for X and for L: `[AgentsMonitor-account-<id>]`. For Codex: nothing: Codex's items are never the app's to delete.
- Evidence: forensics S4: `remove` left the item, which holds a refresh token that still works. In the field: 6 own items for 6 own logins, 0 orphans so far. L is listed because converting an own login to a Claude Code login keeps that item until the account is removed (lead decision, F-11); for a never-converted L the delete finds nothing.
- Was: nothing was deleted. Now the Claude account's item is deleted off the main thread (lead decision: any Claude account, not only an own login).
- Discriminates: Claude against Codex — a rule that deletes for every provider names Codex's item; the old `[]` fails X.

### ST — Account states and labels
Which state and wording an account gets when its login fails, by login kind, and what it offers then.

#### ST-01 | P0 | unit | GUARD | A login that ran out reads "expired" for a Claude Code login and "sign in again" for an own login
- Status when built: GUARD.
- Given: H-4 `state(forError:account:)`; a Claude Code login L and an own login X.
- When: it is called with the errors a poll can end in.
- Then: token known to be expired or refused (`UsageError.unauthorized`): L → `needsReauth`, X → `needsCredentialsRepaste`.
- And: `notFound` → `notLoggedIn`; `denied` → `keychainDenied`; `refreshFailed(401)` → `needsCredentialsRepaste`; `badPayload` → `failed("Can't read the saved login")`, for both kinds.
- Evidence: forensics G2 (fix 1.4.4, no test for the mapping), `AppStore.swift:663-673`. The change turns accounts from one kind into the other (CV-02), which changes the state they reach.
- Discriminates: the same error for both kinds — a mapping that ignores the kind gives L the own-login state (and its "Sign in again…" link).

#### ST-02 | P0 | unit | GUARD | Accounts are labelled Claude Code login, Codex login or Own login, and only an expired own or Claude Code login gets "Sign in again…"
- Status when built: GUARD.
- Given: H-5 `loginLabel(_:)` and `AccountCard.offersSignInAgain(account:state:)`; the existing `compactNote(account:state:)`.
- When: they are called for a Claude Code login, a Codex login and an own login, in the states `needsCredentialsRepaste`, `needsReauth`, `keychainDenied`, `notLoggedIn`, `ok`.
- Then: labels `Claude Code login`, `Codex login`, `Own login`.
- And: the "Sign in again…" link shows only for `needsCredentialsRepaste` (any Claude/Codex kind as before) and for a Claude Code login in `needsReauth` (PD-1 B; ST-04).
- And: notes: `needsCredentialsRepaste` → "Credentials expired"; `needsReauth` → "Login token expired — open Claude Code in this profile" (Codex: "… run codex in this profile"); `keychainDenied` → "Keychain access denied"; `notLoggedIn` → "Not logged in".
- Evidence: change behaviour 11 (`SettingsView.swift:298-301`, `AccountCards.swift:161-165`, `:252-255`, `AccountRows.swift:150-171`). ST-04 holds the decision for `needsReauth`.
- Discriminates: three kinds × five states — a label by provider only, or a link for every login error, fails.

#### ST-03 | P0 | unit | GUARD | A sign-in for an account on a Claude Code login turns that account into an own login
- Status when built: XFAIL-C (fixed by F-2).
- Given: H-6 plan function; a list with Claude Code login L (folder email `l@example.com`, state `needsReauth`: the profile runs on a setup-token) between two other accounts; account id L; expected and result email `l@example.com`.
- When: the plan is made and applied.
- Then: L's kind is own login; L keeps its id, name and settings, gets `loginEmail` `l@example.com`, and the list keeps its 3 ids (outside).
- Evidence: forensics C1: one account went blind for 6.5 h after its profile moved to a setup-token, until it was rebuilt as an own login by hand; 5 of 7 Claude profiles in the field run on setup-tokens. `SettingsView.swift:816-818` updates only `loginEmail`: the kind stays, so the new login is stored and never read. No screen passes a Claude Code login's id to the flow today (ST-04 decides where), so the only in-app way out is to remove the account (its history goes with the id) and sign in as a new one.
- Was: the kind stayed a Claude Code login; the account kept showing "Login token expired". Now `apply` sets the kind to own login on a replace, and the card link and the right-click menu offer the sign-in (ST-04, ST-06).

#### ST-04 | P0 | unit | DECISION | A Claude account whose Claude Code login ran out offers a sign-in that keeps the account
- Status when built: DECISION (PD-1; PD-1 answered B; asserted as the chosen default).
- Given: H-5 `AccountCard.offersSignInAgain(account:state:)`.
- When: a Claude account on a Claude Code login is in `needsReauth`.
- Then: a sign-in is offered.
- And: a Codex login in `needsReauth` offers none; a Claude Code login in `ok`, `keychainDenied` or `notLoggedIn` offers none (outside).
- Evidence: forensics C1 (1 blind period of 6.5 h; 5 of 7 Claude profiles on setup-tokens) and C3 (the one Claude Code login in the field: 7 blind periods, about 23 h, since 2026-11-25; own logins: 0). `AccountCards.swift:252-255` shows the link only for own logins; the note tells the user to open Claude Code, which does not help a setup-token profile.
- Was: no sign-in offered. Now `offersSignInAgain` is true for a Claude Code login in `needsReauth`.
- Discriminates: Claude against Codex and `needsReauth` against the other states — offering it for every account or every login error fails the outside asserts.

#### ST-06 | P1 | unit | GUARD | The account menu offers Sign In Again… for Claude accounts of both kinds and never for Codex
- Status when built: GUARD.
- Given: `ClaudeSignInFlow.offersSignInAgainInMenu(_:)`.
- When: called for an own login, a Claude Code login and a Codex login.
- Then: true, true, false.
- Evidence: F-2 (PD-1 B): a user can move a setup-token profile off its Claude Code login before it goes blind; the card link shows only when expired, the menu always.
- Discriminates: a Codex account offered a Claude sign-in fails; an own-login-only gate fails the Claude Code case.

#### ST-07 | P1 | unit | GUARD | A pasted login at Sign In Again… turns a Claude Code login into an own login; "other Mac" only adds
- Status when built: GUARD.
- Given: `RemoteCredentialsSheet.savedList(mode:accountId:accounts:)`; list [own login, Claude Code login].
- When: saved in repaste mode for the Claude Code login, and in add mode.
- Then: repaste keeps the 2 ids, the Claude Code login's kind is own login and the other account is unchanged; add appends one own login "Claude Account (other Mac)" and leaves both kinds alone.
- Evidence: F-2: the paste path stored a login and never changed the kind, so it was never read (the same bug as ST-03).
- Discriminates: a repaste that does not convert fails; an add that converts or reorders fails.

#### ST-08 | P1 | unit | GUARD | A Claude Code login whose Keychain item holds only MCP logins reads as not logged in
- Status when built: GUARD.
- Given: `CredentialStore.freshestLogin(_:)` (the local branch's pick); payloads: an MCP-only item, no item, an MCP-only item plus a live login, a blanked login (empty tokens, `expiresAt` 0).
- When: the pick is made for each.
- Then: nothing (`notFound`, so "Not logged in"), nothing, the live login, the blanked login.
- Evidence: check B 1.5 (variant c): the pick returned the MCP-only payload, `badPayload` turned into `.failed`, and `preservingSnapshot` showed it as last-known numbers with no note and no link.
- Discriminates: picking among all payloads returns the MCP-only item (first row fails); requiring a non-empty token drops the blanked login, which would lose its Sign in again link (last row fails).

#### ST-05 | P2 | unit | GUARD | A refresh that fails on the server side does not ask the user to sign in again
- Status when built: XFAIL-S; fixed after 1.25.0 (`OwnLoginTests` covers the store's half).
- Given: H-4 `state(forError:account:)`; an own login.
- When: it is called with the errors the store gives for a 503 and a 429.
- Then: the state is not `needsCredentialsRepaste`.
- And: `refreshFailed(400)` and `refreshFailed(401)` give `needsCredentialsRepaste`.
- Evidence: forensics S8: every non-200 answer of the token endpoint becomes `refreshFailed` (`CredentialStore.swift:151-152`) and then `needsCredentialsRepaste` (`AppStore.swift:667-668`); the change makes that state a prominent "Sign in again…" link.
- Today: "Credentials expired" and the link, for an outage or a throttle.
- Discriminates: 5xx/429 against 400/401 — a rule that never asks to sign in again fails the outside asserts.

## 3. Harness
Smallest first. Every extraction moves existing code into a function the tests can call; behaviour does not change (the bug stays, inside `knownBug`).

| # | What | Where | Needed by |
|---|---|---|---|
| H-1 | `Scripts/qa.sh` CONFIG: `run_tests` = `swift test` in `AgentsMonitorKit` (all tests) and, through `CALLER_TEST_DIR=Scripts/render-screenshots`, the scenario tests there; `build_app` = the compile-only `xcodebuild … CODE_SIGNING_ALLOWED=NO build` of scheme `AgentsMonitor` into a temp derived-data folder, followed by `lsregister -u` of the built app. `SCRUB_RE` adds `AM_LIVE_SIGNIN`, `CLAUDE_CODE_OAUTH_CLIENT_ID`, `RENDER_DIR`, `CLAUDE_CODE_OAUTH_TOKEN`, `ANTHROPIC_API_KEY`, `CLAUDE_CONFIG_DIR`. `QACase.swift` copied into both test targets. | `Scripts/`, both test targets | all |
| H-2 | Test helpers: `FakeClaude` (script builder: email or none, `.claude.json` or none, exit code, sleep, records arguments and environment names, prints one or two addresses); `FakeKeychain` (a dictionary behind `readItem` / `deleteItem`, records calls, can refuse the first delete); login payload builder (fake tokens, expiry, optional MCP part); `realShapeAccounts()` (1 Claude Code login, 6 plain-named own logins without `loginEmail`, 1 Codex login; `acct#N`, `@example.com`). Any `UserDefaults(suiteName:)` a scenario test makes is removed in `tearDown`. | Kit test target; the fixture and `FakeClaude` copied into the render test target for B3/B4 | SI-*, SF-*, AC-01, ST-03 |
| H-3 | `ClaudeProfiles.loginStatus(configDir:home:read:)` with the Keychain reader as a parameter (default: `KeychainService.readPayload`). | `ClaudeSignIn.swift:35` | PF-03 |
| H-4 | Three pure functions cut out of `AppStore`: `decodeAccounts(_ data: Data) -> [Account]?` and `accountsToLoad(saved:discover:)` → saved list / discovered folders (from `bootstrap`, `:171-176`); `accountEmails(for:readFolderEmail:)` (from `poll`, `:331-335`); `state(forError:account:)` (the `catch` ladder of `fetch`, `:663-680`). | `AppStore.swift` | AC-02, AC-03, AC-05, ST-01, ST-05 |
| H-5 | Pure functions cut out of the views: `AddClaudeAccountSheet.rowActions(status:added:)`, `.isAdded(profile:accounts:accountEmails:)`, `.newLocalAccount(for:)`; `loginLabel(_:)` (no longer `private`); `AccountCard.offersSignInAgain(account:state:)` (today: `needsCredentialsRepaste` only). The views call them. | `SettingsView.swift:298`, `:912-977`; `AccountCards.swift:252` | SH-01..04, ST-02, ST-04 |
| H-6 | The decisions of `ClaudeSignInFlow.start` as pure functions: `plan(accountId:expectedEmail:resultEmail:fallbackName:accounts:)` → append(new account) / replace(id) / confirm-then-replace(id, shown email, account name); `apply(_:to:)` → the new account list; `expectedEmail(for:)` (from the Sign In… button, `:1012-1013`); `message(_:expected:)` no longer `private`. | `SettingsView.swift:779-841`, `:1012` | SF-01..08, ST-03 |
| H-7 | The decisions of `useClaudeCodeLogin`: `convertPlan(status:accountEmail:folderEmail:)` → refuse / confirm(stale warning: yes or no); `converted(_:toFolder:)` → the changed account (no Keychain item is deleted). | `SettingsView.swift:305-331` | CV-01..03 |
| H-8 | `keychainItemsToDelete(onRemove:)` (today: none), called by `remove(_:)`. | `SettingsView.swift:363` | AC-04 |
| H-9 | An environment for `ClaudeSignInFlow`: `findClaude`, the work folder, the Keychain reader and deleter for the run, the login store (`(Data, UUID) throws -> Void`), the account list (read, write, "saved and refreshed" callback) and the confirm question (`(email, name) -> Bool`). The default is today's code (`AppStore.shared`, the shared `CredentialStore`, `NSAlert`). Tests pass an in-memory one; nothing in a test reaches the real Keychain, `AppStore.shared`, `UserDefaults.standard` or an alert. | `SettingsView.swift:771-827` | SF-09, SF-11 |
| H-10 | `AddClaudeAccountSheet.addPlan(profile:accounts:)` → `add(Account)` / `askWhich(Account, candidates: [UUID])`; today always `add(newLocalAccount(for:))`. `addLocal` calls it. | `SettingsView.swift:1075-1081` | SH-05 |
| H-11 | `ClaudeSignInFlow.Environment.report: @MainActor (String) -> Void`, default `{ _ in }` and not called today. The `environment()` helper of `SignInFlowQATests.swift` sets it to a recorder for every test there (SF-09 included), so no test opens an alert once `report` gets a real default. | `SettingsView.swift:803-827` | SF-12 |
| H-12 | `AccountsTab.convertAfterProbe(_ state: AccountState) -> Bool`: may the switch go ahead after one usage read through the folder's login? True only for `ok`; `useClaudeCodeLogin` calls it after `AppStore.probe`. | `SettingsView.swift:322-350` | CV-04 |

Not planned in this round (state that stays out of reach of tests):
- `AppStore.bootstrap()` / `save()` read and write `UserDefaults.standard` (12 call sites). No scenario calls them. The decode-or-discover decision is extracted instead (H-4, AC-05).
- `CredentialStore.accessToken(for:)` reads and writes the Keychain directly. A reader/writer seam would let tests cover the legacy item fallback (G4), the negative cache (G6), a refresh racing a sign-in (S5) and, with a usage-client fake, the 401 retry-once rule (G1).
- Two sign-ins at once from two sheets (S5) and a cancel between process setup and start (S6): timing windows no script decides reliably.
- A login kept in `<folder>/.credentials.json` instead of the Keychain (S7): 0 such files in the field.
- Layout facts of behaviour 11 (Settings pane width, the Login row) and "Esc closes the sheet unless a sign-in runs": on-screen only.

## 4. Product decisions
| PD | Question | Options | Recommended default (tests assert this) | Scenarios |
|----|----------|---------|------------------------------------------|-----------|
| PD-1 | A Claude account on a Claude Code login shows "Login token expired". Should the app offer a sign-in there that turns the same account into an own login? | A (today): only the note "open Claude Code in this profile"; the way out is remove + sign in as a new account (history lost). B: "Sign in again…" on the card and in the account's menu; same id, becomes an own login. C: B, and the sheet row of an added folder with a stale login also shows Sign In…. | **B.** Forensics: 1 blind period of 6.5 h for exactly this case (C1); 5 of 7 Claude profiles run on setup-tokens; the one Claude Code login had 7 blind periods, about 23 h (C3). The common case is not hurt: the note stays, the link is one more choice. | ST-04, ST-03 |
| PD-2 | A folder whose login reads live gets Add only. Should it also get Sign In…? | A (today): Add only. B: Add and Sign In…, as for stale. C: Add asks first whether the profile runs on a setup-token. | **A: today.** B needs data: that a setup-token folder reads live after its item is rewritten is suspected only (item change dates; the expiry was not read). The sheet's "Sign In to Another Account…" is the way out today. | SH-02, PF-02 |
| PD-3 | A row's Sign In… succeeds, or its Add is clicked (SH-05), while the list holds own logins without an email. The app cannot tell whether this login is one of them. | A (today): add a new account; the user removes the old one by hand. B: ask "A new account, or the login of <one of those own logins>?" and replace that account's login when picked. C: fill in the missing emails once (one profile request per own login; the change ruled out automatic migration). | **B.** Forensics C2: 6 of 6 own logins in the field have no email, so every such row click ends in a duplicate. Users without email-less own logins never see the question. | SF-06, SH-05 |
| PD-4 | Use Claude Code's Login Instead… accepts a folder that belongs to another email than the account signed in as. | A (today): allowed; the alert shows the folder's email. B: warn when the emails differ. C: refuse. | **A: today.** No data: the switch has not been used in the field. | CV-03 |

## 5. Batches
Each batch is one implementer run and one local commit; `qa.sh fast` is green after each.

| Batch | Harness | Scenarios | Files |
|---|---|---|---|
| B1 | H-1, H-2 | PF-02, SI-01, SI-03 (3 tests). SI-07 is `live` and SF-10 is `manual`: no test. | `Scripts/qa.sh`; `AgentsMonitorKit/Tests/AgentsMonitorKitTests/`: `QACase.swift`, `QAFakes.swift`, `ProfileFoldersQATests.swift` (PF), `SignInRunQATests.swift` (SI); `Scripts/render-screenshots/Tests/GuideKitTests/QACase.swift` |
| B2 | H-3, H-4 | PF-01, PF-03, PF-04, SI-02, SI-04, SI-05, SI-06, AC-01, AC-02, AC-03, AC-05, ST-01 (12 tests, all in the Kit) | `ClaudeSignIn.swift`, `AppStore.swift`; the Kit test files of B1 plus `AccountListQATests.swift` (AC), `AccountStatesQATests.swift` (ST-01) |
| B3 | H-5, H-6 | SH-01, SH-02, SH-03, SH-04, ST-02, ST-04, SF-01, SF-02, SF-03, SF-04, SF-08, ST-03 (12 tests, all in the render package) | `SettingsView.swift`, `AccountCards.swift`; `Scripts/render-screenshots/Tests/GuideKitTests/`: `QAFakes.swift` (the account fixture), `SheetRowsQATests.swift` (SH), `AccountLabelsQATests.swift` (ST-02, ST-04), `SignInFlowQATests.swift` (SF, ST-03) |
| B4 | H-7, H-8, H-9 | CV-01, CV-02, CV-03, AC-04, ST-05, SF-05, SF-06, SF-07, SF-09, SF-11 (10 tests; ST-05 in the Kit, the rest in the render package) | `SettingsView.swift`; `SignInFlowQATests.swift`, `ConvertLoginQATests.swift` (CV), `AccountRemovalQATests.swift` (AC-04), `QAFakes.swift` (+ `FakeClaude`, `FakeKeychain`); Kit `AccountStatesQATests.swift` (ST-05) |
| B5 | H-10, H-11, H-12 | SH-05, SF-12, CV-04 (3 tests, all in the render package) | `SettingsView.swift`; `SheetRowsQATests.swift` (SH-05), `SignInFlowQATests.swift` (SF-12, and the `report` recorder in `environment()`), `ConvertLoginQATests.swift` (CV-04) |

Notes for every batch:
- A scenario area spans both test targets (ST, AC): the class name carries the area, the test name carries the ID (`test_ST01_…` in the Kit, `test_ST02_…` in the render package).
- SF-05, SF-06 and SF-07 use the H-6 plan function of B3.
- The implementer of B2..B5 flips each built ID from `DEFERRED` to its `Status when built` in the same commit.
- Each `Discriminates` bullet is proved once by mutation (break the case locally, see the test fail, revert) and noted in the batch report.
- No test in any batch calls `AppStore.shared`, `AppStore.bootstrap()`, `AppStore.save()`, `AppStore.refresh()`, `KeychainService.readPayload`, `writeOwnedPayload` or `deleteOwnedPayload`, runs the real `claude`, or opens a window or an alert.

# AgentsMonitor: reading the OpenAI and Gemini limits QA test plan
- Baseline: version 1.24.1 plus the unreleased changes (OpenAI shared allowance and optional limits, Gemini accounts); 263 Kit tests and 95 render-package tests green. Evidence: code read of `Gemini.swift`, `Codex.swift`, `Models.swift`, `History.swift`, `AlertEngine.swift`, `Ntfy.swift`, `AppStore.swift`, and the same files as released in 1.24.1.
- No field data for this round, so there is no `XFAIL-C`: P0 = guards of what the change must do, `XFAIL-S` = suspected from code.

## L0. How to read
Labels and layers as in section 0. Here `it` = the Kit's Gemini client or `AppStore` against a fake `agy` shell script, a stubbed usage answer and sandbox state. Every value is invented. No test runs the real `agy`, signs in, or asks OpenAI or Google.

Words used below:
- **Window** = one limit with its own length: session (5 h), week, month. An answer states the length; its place in the answer does not decide.
- **Blocking limit** = session, week or month of the whole plan. Per-model or per-feature limits and the workspace limit never block.
- **Poll** = one `AppStore.refresh`. The Gemini tool runs beside it and may answer after it ended.

## L1. Model
**State**

| State | Written by | Read by | Sandbox |
|---|---|---|---|
| Account states (`AppStore.states`) | the poll, and the Gemini run beside it | cards, menu bar | in memory |
| Usage history (`history.jsonl`, keyed by limit label) | `apply` after a good answer | graphs, numbers after a relaunch | `UsageHistory(url:)` takes a path; `AppStore.usageHistory` is fixed → H-13 |
| Alert memory (keyed `<account>\|<kind>\|<model>`, with the window's reset time) | `AlertEngine` | `AlertEngine` | in memory in tests; `AppStore` saves it to `UserDefaults.standard` → H-13 |
| Usage-check count (timing of the support and feedback asks) | `apply` | `AppStore.usageChecks` | `UserDefaults.standard` → H-13 |
| Gemini answer cache (10 min good, 2 min failed) | `GeminiUsageClient` | the same | in memory; a test replaces the client |

**Invariants**
- L-I1. A limit keeps its identity (kind, name) across a poll, a relaunch and an update, so its row, graph line and alert memory stay one.
- L-I2. An alert goes out once per threshold level and window.
- L-I3. Only what the answer says is shown: no number is made up, and nothing of this app's environment reaches Google's tool.
- L-I4. One provider's slow or failing answer never changes another account's numbers.

## L2. Scenario catalogue

### L2.0 Already covered (do not duplicate)
| Existing test | Guards |
|---|---|
| `GeminiUsageTests.testTwoGroupsEachWithItsOwnWindows`, `testAnyWrapper`, `testOnlyNothingLeftIsFull`, `testUnknownValuesAreNeverNumbers`, `testAmountWithoutAShareIsALineNotAPercent`, `testChangedShapes` | Gemini decoding: groups, wrappers, percents, missing and changed values, unknown window in the Gemini group, history round trip of known windows |
| `GeminiUsageTests.testGoodRunGetsOnlyTheUsageCommandAndNoUpdate`, `testEveryFailureHasItsReason`, `testASlowOrEndlessToolIsStopped`, `testToolPathSkipsAnAppsOwnCopy` | the one command, no self-update, empty start folder, closed input, each failure reason, timeout, endless output, the copy inside Gemini.app |
| `GeminiUsageTests.testAsksAtACalmPaceAndOnceAtATime`, `testASlowToolNeverHoldsThePoll`, `testStatesAndMessages` | cache times, one run at a time, the first poll does not wait, state per failure |
| `GeminiUsageTests.testNeverFoundByItselfAndCountsInTheMenuBar`, `testAlertsFollowTheUsersThresholds` | never discovered; menu number of a weekly-only and a scoped-only Gemini answer |
| `OpenAIUsageTests` (all 8) | a full answer, extra windows in history, missing and changed optional fields, credits, workspace limit units, coverage by plan, the offer date, alerts on a scoped and a workspace limit |
| `AC-01`, `AC-03` and the older account-blob tests | a saved account list decodes; one bad entry costs only itself |

### LR — Limit reading
How the OpenAI and Gemini limits are read, shown in the menu bar, alerted on, and kept across the update.

#### LR-01 | P0 | unit | GUARD | A window is a session, a week or a month by its own length, one row per window
- Given: OpenAI answers with only `primary_window` of 604800 s; with only `primary_window` of 2592000 s; with two windows of 604800 s (20% and 60%); with windows of 86399, 86400, 1209599 and 1209600 s; with no length and a length of 0; with one additional limit listed twice (30%, 70%).
- When: each is decoded with `UsageSnapshot.decodeCodex`.
- Then: weekly-only gives one row "Week"; monthly-only one row "Month" (kind `monthly`, 30 days, tag "30d", blocking, in the compact row); two weeks give one row at 60%.
- And: the four boundary lengths give session, week, week, month; without a usable length the primary window is the session and the secondary the week; the doubled additional limit is one row at 70% and does not block.
- Evidence: `Codex.swift:153-161`, `:198-201`, `:250-251`; `Models.swift:415-422`, `:585-593`.
- Discriminates: a weekly or monthly window sent as primary — a decode by place calls it "Session"; the fuller of two listed second — keeping the first gives 20% / 30%.

#### LR-02 | P0 | unit | GUARD | The menu bar shows the window the plan has, and only a plan's own window blocks
- Given: an OpenAI account with a monthly-only answer at 100%; one with a week at 37%, a per-feature week at 90%, another at 100% and a workspace limit at 40%; one with only a workspace limit at 40%; a Claude account with only a weekly row.
- When: `menuBarModel` and `isBlocked` are read with the number and the mark set to Session, to Week and to all limits (marks on for all accounts).
- Then: monthly-only reads 100 under Session and under Week, mark 100, blocked.
- And: the mixed account reads 37 under Session and Week and 100 under all limits, not blocked; the workspace-only account reads 40; the Claude account asked for Session shows no number and no mark.
- Evidence: `AppStore.swift:562-565`, `:619-652`.
- Discriminates: a 100% per-feature limit beside a 37% week — a fallback to the fullest row reads 100 or blocks; the Claude account — a fallback without the provider check reads its week; monthly-only — `isBlocked` without monthly says free.

#### LR-03 | P0 | unit | GUARD | The new limits alert on the user's thresholds alone, once per level and window
- Given: thresholds warning 85 and critical 97; OpenAI answers with a month, a per-model session, a per-model month and a workspace limit, and a Gemini answer with a month, all at 80%; then the same limits at 86%.
- When: one `AlertEngine` evaluates the 80% answers, the 86% answer twice, then 86% with a reset time 30 days later, then 98%.
- Then: 80% raises nothing; 86% raises one warning per limit, the second time none; the later window raises the warnings again; 98% raises critical.
- And: the same 80% row of a Claude account graded "warning" by Anthropic does alert; `Ntfy.flow` of the alert keys gives `monthly-limit`, `session-model-limit`, `monthly-model-limit`, `workspace-limit`.
- Evidence: `AlertEngine.swift:140-156`; `Ntfy.swift:73-89`.
- Discriminates: 80% is "warning" by the app's own grade (75) and under the user's 85 — using the grade for OpenAI or Gemini alerts; a second evaluation and a later reset — no memory alerts twice, a memory without the window never re-alerts.

#### LR-04 | P0 | it | GUARD | Google's tool runs with only the fixed environment, in a folder removed afterwards, and only a finished run gives numbers
- Given: `GEMINI_API_KEY` and one sentinel variable set in the test process; fake `agy` scripts that record the names of their environment, their folder and their process id.
- When: `GeminiUsageClient.ask(tool:timeout:)` runs a script that answers well and also prints "sign in to sync" on stderr; scripts that exit 1 with "You are not logged in." and "SIGN IN required"; and one that prints a good answer and then hangs (`timeout` 0.5 s).
- Then: the child sees `HOME`, `USER`, `LOGNAME`, `PATH`, `TMPDIR`, `LANG`, `AGY_CLI_DISABLE_AUTO_UPDATE` and only shell-added names besides; neither test variable.
- And: the folder it ran in is gone after the call; the good run gives its numbers; both exit 1 runs give `signedOut`; the hanging run gives `timedOut` and its process no longer exists.
- Evidence: `Gemini.swift:71-113`, `:116-124`.
- Discriminates: the two test variables — an inherited environment passes them on; stderr words on a successful exit — sorting by words first says signed out; a good answer before the hang — reading output of a stopped run shows numbers.

#### LR-05 | P0 | it | GUARD | A Gemini account beside another keeps its own state while Google's tool is slow, fails or signs out
- Given: one OpenAI account (sandbox `auth.json`, stubbed usage answer) and one Gemini account; the Gemini client is replaced between polls.
- When: four forced polls: a good Gemini answer; a slow one (1.5 s) returning `timedOut`; after it ended, a `signedOut` one; then a good one.
- Then: poll 1 ends with both `ok`; while the slow run of poll 2 is still going the Gemini account is still `ok` with its numbers and the poll has ended.
- And: after the slow run it is `stale` with the same numbers and the timeout message; signed out gives `notLoggedIn` with no menu-bar mark for it; the last gives `ok`. The OpenAI account is `ok` throughout.
- HARNESS H-13: sandbox defaults and history, stubbed Codex usage client.
- Evidence: `AppStore.swift:352-353`, `:385-402`, `:425-438`.
- Discriminates: reading the state while the run is in flight — a poll that resets or waits for Gemini fails; `timedOut` against `signedOut` — treating both alike loses the numbers or keeps them after sign-out.

#### LR-06 | P0 | unit | GUARD | After the update from 1.24.1 a session-and-week account keeps its place, history and alert memory
- Given: a saved account list as 1.24.1 wrote it (a Claude and a Codex account); a 1.24.1 history line with `Session`, `Week` and `Code Review`; alert memory holding `<id>|session|` and `<id>|weekly_all|` at warning with their reset times.
- When: the list is decoded (`decodeAccounts`, `unreadableBackup`), the line is turned into rows (`lastKnownSnapshot`), and today's decode of an answer with the same windows and reset times is evaluated with that memory.
- Then: both accounts load with their ids and provider, nothing is backed up; the rows are Session, Week, Code Review with the ids today's decode gives; no alert.
- Evidence: `AppStore.swift:731-747`; `History.swift:31-51`; `AlertEngine.swift:140-156`.
- Discriminates: the old memory with the same reset time — a changed memory key alerts again; a two-window plan — a change that renames every old `Session` shows Week twice.

#### LR-07 | P1 | unit | GUARD | After the update, a weekly-only or monthly-only plan is not alerted a second time for the same window
- Given: alert memory as 1.24.1 left it for a weekly-only plan: `<id>|session|`, warning, reset time of the week; the same for a monthly-only plan with the month's reset time.
- When: today's decode of that plan's answer (85%, same reset time) is evaluated.
- Then: no alert.
- And: a week that reset (reset time 7 days later) alerts; a 98% answer alerts critical; a memory of a real 5-hour session does not silence a weekly warning.
- Evidence: 1.24.1 decoded the primary window as `session` whatever its length; it is `weekly_all` or `monthly` now (`Codex.swift:153-156`), and the memory key is the kind (`AlertEngine.swift:141`, `:146-148`).
- Was: a second warning for a window the user was already told about; the engine now reads the 1.24.1 `session` memory for an OpenAI week or month with the same reset time.
- Discriminates: same reset time against a later one, a higher level, and a session memory with its own reset time — a fix that silences every first weekly alert fails.

#### LR-08 | P1 | unit | GUARD | A weekly window saved by 1.24.1 as "Session" reads as the week after the update
- Given: a sandbox history file with a 1.24.1 line `p: {Session: 37}` whose reset time is 3 days after the sample; a second account's line with `Session` resetting 4 hours after its sample.
- When: the file is read with `UsageHistory(url:).load`; each sample goes to `lastKnownSnapshot`, and to `AppStore.history` to read `points(for:label:)`.
- Then: the first account's row is "Week" (7 days) and its Week graph line holds 37.
- And: the second stays "Session" on row and graph.
- Evidence: `History.swift:32-33`; `AppStore.swift:197-203`, `:218-227`, `:235-237`.
- Was: after a failed first poll the card said "Session, 5h" for a week, and the Week graph started empty at the update; loading the history now reads such samples as Week or Month.
- Discriminates: a reset 3 days away against one 4 hours away — a fix that renames every `Session` fails. The fix belongs where this test reads: loading or reading the history.

#### LR-09 | P2 | it | GUARD | One poll counts as one usage check, with or without a Gemini account
- Given: a sandbox usage-check count; three stores: OpenAI and Gemini both answering; Gemini only; OpenAI answering HTTP 500 and Gemini answering.
- When: each polls once and every state has arrived; the first polls a second time.
- Then: the first counts 1, then 2; the other two count 1.
- HARNESS H-13.
- Evidence: the poll and the Gemini run each call `apply`, which adds one when any result is good (`AppStore.swift:379`, `:391`, `:450-452`); the count is meant as "polls that brought fresh numbers" (`:145-147`).
- Was: 2 per poll with both, so the support and feedback asks came after half as many polls; the store now counts one check per poll.
- Discriminates: Gemini alone and Gemini beside a failing account — a fix that simply never counts the Gemini run gives 0.

#### LR-10 | P2 | unit | GUARD | A window name this version does not know keeps the model group's name
- Given: a Gemini answer with the same unknown window ("Sprint limit") in the Gemini group (half left) and in the Claude and GPT group (20% left).
- When: it is decoded and turned into a `UsageSample`.
- Then: there are two rows, 50% and 80%; their labels differ, the second names "Claude and GPT", and the sample holds both percents.
- Evidence: `Gemini.swift:199`, `:204-210` keep the raw name as the kind; `Models.swift:293-295` labels it without `modelDisplayName`; the sample is keyed by label (`History.swift:20`).
- Was: two rows both "Sprint Limit", and one history line that kept only one of the two numbers; the label now adds the group name, and a restored row reads it back.
- Discriminates: two different percents under one unknown name — a shared label drops one.

## L3. Harness
| # | What | Where | Needed by |
|---|---|---|---|
| H-13 | In `AppStore`: `usageHistory` and `codexClient` become internal `var`s, and a `var defaults: UserDefaults = .standard` replaces `.standard` in the usage-check count (read and write) and in `saveAlertMemory`. No behaviour change. Tests set a `qa.<UUID>` suite (removed in `tearDown`), a sandbox history file, a `CodexUsageClient` on an ephemeral session with a stub `URLProtocol` (no request leaves the process), and `anthropicSpendFetchedAt = Date()`. | `AppStore.swift:128`, `:137`, `:450-461`, `:524` | LR-05, LR-09 |

The other scenarios need no change in app code. The fake `agy` is a shell script written into the test's sandbox and passed to `GeminiUsageClient.ask(tool:timeout:)`.

## L4. Product decisions
None new.

## L5. Batches
| Batch | Harness | Scenarios | Files |
|---|---|---|---|
| B1 of this section | H-13 | LR-01 … LR-10 | `AppStore.swift`; `AgentsMonitorKit/Tests/AgentsMonitorKitTests/LimitReadingQATests.swift` (class `LimitReadingQATests: QACase`) |

Notes:
- One run, one local commit, `qa.sh fast` green after it.
- No test calls `AppStore.shared`, `bootstrap()`, `save()` or `probe`, reads a real Keychain item or login file, writes `UserDefaults.standard` or the real history file, sends a notification, or runs the real `agy`. `refresh` is called only on a store set up as H-13 says, with no Claude account in it.
- Each `Discriminates` bullet is proved once by mutation.

### LR (header) — accounts with no session, week or month limit
Decided by the coordinator (Q137): judge by the fullest limit; only credits = room while credits are left; "Getting your usage" only while an answer is missing. Tests in `Scripts/render-screenshots/Tests/GuideKitTests/LimitHeaderQATests.swift`.

#### LR-11 | P1 | unit | GUARD | An account with no main limit is judged by its fullest limit
- Given: OpenAI answers with only a workspace limit (40%, 90%), only per-feature limits (20% and 100%); a Gemini answer with no Gemini group.
- When: the header sentence is made from the answer.
- Then: room, nearly full, limit reached; room for the Gemini one.

#### LR-12 | P1 | unit | GUARD | Only credits, and some left, is room
- Given: OpenAI answers with no limit: a balance, credits with no amount, unlimited.
- When: the header sentence is made.
- Then: "Room to work".

#### LR-13 | P1 | unit | GUARD | Only credits, and none left, is a reached limit
- Given: OpenAI answers with no limit: no credits, balance 0, the overage limit reached, the workspace spending limit reached.
- When: the header sentence is made.
- Then: "Limit reached".

#### LR-14 | P1 | unit | GUARD | "Getting your usage" shows only while an answer is missing
- Given: an account not answered yet, a throttled one, and an answer with no limit and no word on credits.
- When: the header sentence is made.
- Then: the first two say "Getting your usage"; the empty answer is not counted as waiting.


# Command line, account file and new keys

Amendment for the unreleased features after 1.25.2: the `agents-monitor` command and its protected settings, account export, import and Undo Import, and "New keys start with". No field data exists for them yet, so there is no `XFAIL-C`; P0 is the core promises. Everything above stays as the regression suite.

## M0. How to read
- **Protected** = a change a command may make only when the user turned on Settings › General › Let commands change protected settings.
- **Nameless entry** = an account in the file without a name (its name holds `@` or another thing that cannot be shared).
- Layers: all `unit` (in-process calls, real lock and socket in a made-up home).

## M1. Model
| State | Written by | Read by | Cleared by | Sandbox |
|---|---|---|---|---|
| Accounts, settings, keys, totals, rules, key memory (`UserDefaults`) | the app; a command only through the running app (`StoreCommandHost`) | app, commands | user, command, Undo Import | yes: `AppStore(defaults:)` or `AppStore(place:)` |
| `command-state.json` | the running app | commands while the app is closed | rewritten by the app | yes: `CommandPlace` |
| `command.lock`, `command.sock` | the running app | the command program | the app; a crash leaves both files | yes: `CommandPlace` |
| Import backup (one, the last import with changes) | import | Undo Import | undo, or the next import with changes | yes: `accountImportBackupFolder` |

Invariants:
- M-I1. No command turns the protection switch on, and none starts sending or installing, quiets alerts or removes while it is off.
- M-I2. No command answer, success or refusal, holds a secret; an e-mail address only with `--emails`.
- M-I3. Import only adds (settings and matching accounts change only when taken over); Undo Import takes back only that.
- M-I4. "New keys start with" never changes a key the app already knows.

## M2. Scenario catalogue

### M2.0 Already covered (do not duplicate)
| Existing test | Guards |
|---|---|
| `CommandEngineTests.testNothingThatSendsOrInstallsStartsWithoutTheUsersLeave` | turning alerts, ntfy, automatic installs and rules on is refused |
| `vectors/commands.json` (`VectorCommandTests`) | protected dry run and atomic refusal, read-only switch, secret settings, ntfy server with a token, account remove (protected, own, kept and unknown login), total and rule removals, import preview, protected import, `--accounts-only` |
| `CommandEngineTests.testLiveStateAndAnswersHideSecrets`, `testNoAnswerTellsARightSecretFromAWrongOne` | reads hide topics, labels, hints and addresses; the state file holds no secret; no secret can be guessed |
| `CommandEngineTests.testCommandImportSavesUndoWithoutPollingOrChangingPermission` | a command import saves an undo, keeps the permission switch; a stale plan is refused |
| `CommandEngineTests.testCommandsAndOpenEditorsKeepEachOthersChanges` | a total editor keeps a key a command added; a shown key is no longer new |
| `CommandChannelTests`, `CommandProgramTests`, `CommandEndToEndTests` | lock and leftover socket at server start, half, oversize and wrong-version requests, ninth client, quit drains accepted calls, saved state while closed, input and output files |
| `vectors/account-file.json`, `AccountFileTests` | hostile and damaged files refused by the reader, folder and name rules, apply then undo after edits and sign-ins, undo offered only while something is left, undo reservation |
| `KeyTotalsTests` (`NewKeyTests`) | first list is not new, existing keys stay, missing and returning keys keep choices, disconnect and reconnect, the file carries the setting |

### CP — What commands may change
The protection switch, and chains of allowed commands around it.

#### CP-01 | P0 | unit | GUARD | With protection off, set and reset refuse every change that quiets alerts, sends or installs, and allow the opposite direction
- Given: a live store, protection off, every protected setting away from its default in the protected direction.
- When: for each of `alerts.enabled|warning|critical|extraUsage|warningPercent|criticalPercent|ntfyServer`, `alerts.popups|sound`, `keys.desktopAlerts|ntfyAlerts`, `app.updateChecks|updateInstall|usageData`: `settings set` in the protected direction, `settings reset <key>` where the default lies in that direction, then `settings reset --all --yes`.
- Then: each refusal exits 1 with `protected`, settings and app switches are unchanged; the opposite direction (popups on, update checks on, usage data off) exits 0.
- Evidence: `CommandSettings.swift` `Protection.protects`, `CommandEdit.swift` `settings`; the existing test covers only `set` turning things on.
- Discriminates: each setting starts on both sides — a table that protects the wrong direction or a reset that skips the check changes a value. The expected directions are written in the test, not read from the app's table.

#### CP-02 | P0 | unit | GUARD | No command spelling changes the protection switch, on or off
- Given: a live store, run once with protection off and once with it on.
- When: `settings set commands.allowProtected <on|off>`, the same in capitals and after `--`, `settings reset commands.allowProtected`, `settings reset --all --yes`, and `settings import` of an export with `commandsMayChangeProtected` added by hand.
- Then: the switch keeps its value in all cases; the hand-edited file is refused as damaged.
- Evidence: `CommandEdit.swift` guard on `commands.allowProtected`, `AccountFileSetting.fields` has no such field.
- Discriminates: both starting values — a command that only turns it off passes with "off" and fails with "on".

#### CP-03 | P0 | unit | GUARD | No chain of unprotected commands makes an account or key start sending
- Given: protection off, an ntfy default topic and server set, one account with ntfy off.
- When: `accounts add` (injected folder reader), `settings import` of a file that adds an own login and a folder account, `accounts rename|move|set --show-in`, `totals add`, `keys set --show-in`, `settings set keys.newShowIn icon`.
- Then: every account added has ntfy off and no own topic; `keys.ntfyAlerts`, spend rules and the existing account's ntfy stay as they were.
- Evidence: `Models.swift:163` default `ntfyEnabled: false`, `AccountImport.swift` `makeAccount`, `CommandHost.swift` `apply`.

### CO — What commands print
Secrets and e-mail addresses in answers and refusals.

#### CO-01 | P0 | unit | GUARD | Refusals, previews and ambiguous matches print no secret and no e-mail address
- Given: topics, key labels and hints as marker strings; two accounts named by e-mail with a common ID prefix; a folder with an address in its name.
- When: an ambiguous and an unknown account, `accounts add` of a monitored folder, `accounts remove` of an own login, `settings import --dry-run` of a file matching those accounts, a protected refusal, `--dry-run` of rename, totals and rules, each as text and `--json`, without `--emails`.
- Then: no marker and no address appears in `out` or `err`.
- Evidence: `CommandEngine.swift` `match` uses `privateName`; `CommandImport.swift` adds the plan's sentences to the answer.

### AF — Account file through commands and twice
Importing the same or a hostile file, and what Undo Import takes back afterwards.

#### AF-01 | P0 | unit | GUARD | Importing a file a second time adds nothing and keeps the first import's undo
- Given: a file with a named own login, a folder account, Gemini and settings; imported once.
- When: the same file is imported again, settings taken over, by the sheet's call and by `settings import --yes`.
- Then: the account list and settings are byte equal, the backup file is unchanged, and Undo Import still removes what the first import added.
- Evidence: `AccountImport.swift:371` returns before writing a backup when nothing changes.
- Discriminates: the second import — code that rewrites the backup leaves nothing to undo.

#### AF-03 | P1 | unit | GUARD | After two imports, Undo Import takes back only the second
- Given: import A adds one folder account; import B adds another and changes one setting.
- When: Undo Import.
- Then: B's account and setting are gone, A's account stays, and Undo Import is no longer offered.
- Evidence: `AccountImport.swift:377` one backup, overwritten.

#### AF-04 | P1 | unit | GUARD | A refused file changes nothing and leaves the last undo in place
- Given: a store with a pending undo.
- When: `settings import --yes --json` with: not JSON, a truncated export, a file over 1 MB, a hopper file, an export whose name was edited to an e-mail address, deeply nested brackets.
- Then: each exits 1 with `invalid`; accounts, settings and the backup are unchanged; no text from the file is in the answer.
- Evidence: `CommandImport.swift`, `AccountFile.read`.

#### AF-05 | P1 | unit | DECISION | A command import takes the file's settings over unless `--accounts-only`
- Given: protection off; a file that changes the poll interval and card gap and adds one account.
- When: `settings import <file> --yes`.
- Then: the account is added and both settings change (PD-6 default = today).
- Evidence: `CommandImport.swift:9`; the sheet's "Take over the settings too" starts off.
- Discriminates: two settings that differ here and in the file — opt-in behaviour leaves them.

### CH — Command channel
The app closing, leftover files and two commands at once.

#### CH-01 | P1 | unit | GUARD | After a crash, the leftover socket and lock files read as a closed app
- Given: a made-up home with `command.lock` (not held), a `command.sock` with no listener, and saved state.
- When: the command program runs `status` and `settings set alerts.sound on`; then, with the lock held and no listener, `status`.
- Then: exit 0 from saved state; exit 3; exit 1 `busy` in under 10 s.
- Evidence: `CommandProgram.swift` `answer`, `CommandLock.probe`.
- Discriminates: the same files with the lock free and held.

#### CH-02 | P1 | unit | GUARD | A connection closed before the answer ends the command with an error and no output file
- Given: a held lock and a server that reads the request and closes.
- When: `settings export out.json` and `totals add x`.
- Then: exit 1 within the deadline, no `out.json`, one request received per command.
- Evidence: `CommandProgram.swift:73` maps the read failure to "busy"; no retry.

## M3. Harness
| # | What | Where | Needed by |
|---|---|---|---|
| H-14 | A shared live-store fixture: `AppStore(defaults:)` with a per-test suite, no-op `LoginItems` that fail on any credential read or write, `StoreCommandHost` with a sandbox home (the pattern of `CommandEngineTests.withStore`). Test code only. | `AgentsMonitorKit/Tests/AgentsMonitorKitTests/CommandQASupport.swift` | CP, CO, AF, CH-03, CH-04, NK |
| H-15 | A peer that listens on the fixture's socket, reads one line and closes; a socket file bound and then closed. Test code only, from `CommandChannelTests.Fixture`. | same file | CH-01, CH-02 |
| H-16 | `AppStore.onPollReschedule: (() -> Void)?`, internal, called first in `rescheduleCommandPolling()`. No behaviour change. | `AppStore.swift:694` | AF-06 |
| H-17 | Move the save of the spend rule sheet and of the key name field into `AppStore.saveSpendRule(_:editedFrom:isNew:)` and `AppStore.setNickname(_:forKey:editedFrom:)`; the views call them with the value they opened with. No behaviour change. | `AgentsMonitor/OpenRouterSettings.swift:187`, `:414` | NK-02, NK-03 |

CH-03 and CH-04 need no change in app code: `StoreCommandHost(readFolder:)` is the gate.

## M4. Product decisions
| PD | Question | Options | Recommended default (tests assert this) | Scenarios |
|----|----------|---------|------------------------------------------|-----------|
| PD-5 | A nameless own login in a file matches no account, so every import of that file adds another signed-out copy, also on the computer that exported it. Should it? | A (today): add; the preview lists it. B: skip when an own login of that provider is already here with a name that cannot be shared. C: add only when no own login of that provider is here. | **A: today.** No field data. | AF-02 |
| PD-6 | `settings import` takes settings over by default; the window's "Take over the settings too" starts off. Same default for both? | A (today): command takes them, `--accounts-only` leaves them. B: command needs a flag to take them. | **A: today.** No field data; protected settings are still refused. | AF-05 |
| PD-7 | A command sets a new hidden key to `hidden`. Is it then "kept hidden"? | A (today): it stays mentioned until shown or Keep Hidden. B: the command counts as Keep Hidden. | **A: today.** No field data. | NK-04 |

## M5. Batches
| Batch | Harness | Scenarios | Files |
|---|---|---|---|
| B1 of this section | H-14, H-15 | CP-01, CP-02, CP-03, CO-01, AF-01, AF-03, AF-04, AF-05, CH-01, CH-02 | `CommandQASupport.swift`, `CommandPermissionQATests.swift` (CP, CO), `AccountImportQATests.swift` (AF), `CommandChannelQATests.swift` (CH) |
| B2 of this section | H-16, H-17 | AF-02, AF-06, CH-03, CH-04, NK-01 … NK-04 | the files above, `NewKeyQATests.swift` (NK), `AppStore.swift`, `OpenRouterStore.swift`, `OpenRouterSettings.swift` |

All test files in `AgentsMonitorKit/Tests/AgentsMonitorKitTests/`, classes on `QACase`. No test reads a real Keychain item, writes `UserDefaults.standard`, or runs the installed `agents-monitor`. Each `Discriminates` bullet is proved once by mutation.

### AF (second batch)

#### AF-02 | P1 | unit | DECISION | A nameless own login is added again by each import of the same file
- Given: one own login named by an e-mail address, exported.
- When: the file is imported twice on the same store.
- Then: two signed-out accounts are added, `Claude 1` and `Claude 2`; each preview says Add; Undo Import removes only `Claude 2`.
- Evidence: `AccountImport.swift:71` matches an own login by name only; the export leaves such a name out.
- Discriminates: a nameless entry beside a named one — the named one is not added again.

#### AF-06 | P2 | unit | GUARD | An imported poll interval takes effect when a command imports it
- Given: interval 600 s; a file with 30 s.
- When: `settings import <file> --yes`.
- Then: polling is rescheduled once, as `settings set app.pollSeconds 30` does.
- Evidence: `AccountImport.swift:361` drops `pollChanged`; `CommandHost.apply` reschedules for `settings set`.
- Was: the running wait ended first (up to 10 minutes); a command import now reschedules when the interval changed.
- Discriminates: a file with the same interval — no reschedule.

#### AF-07 | P3 | unit | GUARD | Accounts added by a command import are checked at once
- Given: a file that adds one account and keeps the poll interval.
- When: `settings import <file> --yes`.
- Then: one usage check is asked for, as `accounts add` does.
- Evidence: `CommandImport.swift` `importSettings`.
- Was: the added account read "waiting" until the next poll.
- Discriminates: a file that adds no account — no check.

### CH (second batch)

#### CH-03 | P1 | unit | GUARD | Two commands at once never lose a change or add a folder twice
- Given: `accounts add` of one folder held at the folder read.
- When: meanwhile `settings set app.providerColors` runs, and in a second run another `accounts add` of the same folder; then the reads are released.
- Then: the setting change stays; the folder is in the list at most once; a refused command exits 1 and says to try again.
- Evidence: `CommandEngine.swift:86` compares the state before the commit.
- Discriminates: the order of release.

#### CH-04 | P2 | unit | GUARD | A usage check that ends while a command reads a folder does not refuse it
- Given: one account; `accounts add` of a new folder held at the folder read.
- When: the existing account's numbers change (a check ended), then the read is released.
- Then: exit 0, the folder is added.
- Evidence: `CommandHost.swift:248` `matches` compares the whole state, numbers and check times included.
- Was: "The settings changed while checking this command. Try again."; measured numbers, check times and how a check went are no longer compared.
- Discriminates: a settings change or a login status change instead of new numbers must still refuse.

### NK — New keys start with
Keys a command changed, and editors that were open meanwhile.

#### NK-01 | P0 | unit | GUARD | A key a command changed keeps name and switches when it goes missing and returns
- Given: new keys start hidden and not counted; keys `a`, `b` known; `c` appears.
- When: `keys rename c ci`, `keys set c --show-in icon --counted on`; a poll without `c`, a restart, a poll with `c`.
- Then: `c` is `ci`, on the icon, counted, not mentioned as new; `a`, `b` unchanged; a fourth key `d` starts hidden and is mentioned.
- Evidence: `KeyTotals.swift` `KeyMemory.settle`, `CommandHost.swift:239`.
- Discriminates: defaults that differ from the command's choice.

#### NK-02 | P1 | unit | GUARD | An open spend rule sheet keeps what a command changed meanwhile
- Given: a rule, spend 10 USD, warning; the sheet is open on it.
- When: `rules edit --amount 20` (protection on), then the sheet saves with level changed to critical.
- Then: the rule is 20 USD, critical.
- Evidence: `AgentsMonitor/OpenRouterSettings.swift:422` writes the whole draft, keeping only `enabled`.
- Was: the amount went back to 10; the sheet now takes over only the fields it changed, kind, unit and amount as one, and its cap alert stays whole when the two sides don't fit.
- Discriminates: one field changed by the command, another by the user.

#### NK-03 | P2 | unit | GUARD | A key name field confirmed unchanged keeps a command's rename
- Given: a key named `old`; its name field is open.
- When: `keys rename <key> new`, then the field is confirmed without typing.
- Then: the name is `new`.
- Evidence: `AgentsMonitor/OpenRouterSettings.swift:152`, `:187` stores the text read when the field opened.
- Was: `old` again; a field confirmed unchanged now writes nothing, the account rename sheet too.
- Discriminates: a typed name must still win.

#### NK-04 | P2 | unit | DECISION | A new hidden key set to hidden by a command is still mentioned
- Given: a new key that started hidden.
- When: `keys set <key> --show-in hidden`, then `--show-in panel` on a second one.
- Then: the first is still mentioned, the second is not.
- Evidence: `CommandHost.swift:239`.
- Discriminates: two keys, two placements.
