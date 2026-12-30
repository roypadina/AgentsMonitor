# Install

Requires **macOS 14 (Sonoma) or later**, on Apple Silicon or Intel (universal binary). No admin rights, no sudo, no paid Apple Developer
account needed to build or run it.

## Homebrew (recommended)

```bash
brew tap roypadina/tap
brew trust --cask roypadina/tap/agents-monitor
brew install --cask agents-monitor
```

Homebrew installs to `/Applications/AgentsMonitor.app`. `brew upgrade --cask agents-monitor`
picks up new releases later.

## Manual install

1. Download the latest `AgentsMonitor.zip` from the
   [Releases page](https://github.com/roypadina/AgentsMonitor/releases).
2. Unzip it and drag `AgentsMonitor.app` into `/Applications`.
3. Launch it from Applications or Spotlight.

## Build from source

```bash
git clone https://github.com/roypadina/AgentsMonitor.git
cd AgentsMonitor
xcodebuild -workspace AgentsMonitor.xcworkspace -scheme AgentsMonitor \
  -configuration Release -derivedDataPath build build
cp -R build/Build/Products/Release/AgentsMonitor.app /Applications/
open /Applications/AgentsMonitor.app
```

Run the unit tests first if you want to sanity-check your toolchain before building the app:

```bash
swift test --package-path AgentsMonitorKit    # 233 tests, no network/keychain access needed
```

## Gatekeeper (not notarized)

The released app is signed with my own certificate, not notarized — there's no paid
Apple Developer ID behind it. macOS will refuse to open it the first time with a "can't be
opened because Apple cannot check it for malicious software" dialog. Two ways past it:

- **System Settings → Privacy & Security → Open Anyway** (macOS 15 and later; right-click → Open
  no longer works there). Only needed once.
- Or clear the quarantine flag yourself:
  ```bash
  xattr -dr com.apple.quarantine "/Applications/AgentsMonitor.app"
  ```

Homebrew casks generally clear quarantine automatically on install; if you still hit the dialog
after a `brew install --cask`, the `xattr` command above works regardless of install method.

A build of your own is ad-hoc signed (`CODE_SIGN_IDENTITY = -`), so its designated requirement (the cdhash)
changes on every rebuild. If you build from source repeatedly, expect the Gatekeeper prompt — and any keychain
"Always Allow" you granted — to reset each time. This is expected and harmless for a personal
tool; see [the How it works wiki page](https://github.com/roypadina/AgentsMonitor/wiki/How-it-works) for why the app doesn't need it
anyway.

## Clear quarantine first

The app is signed with my own certificate and not notarized, and Homebrew 6 dropped the `--no-quarantine`
option — so however you install it, the bundle arrives with `com.apple.quarantine` set.
Launching it like that raises the Gatekeeper dialog whose **default button is "Move to Trash"**,
and answering that dialog by reflex deletes the app out of `/Applications`. (Observed exactly
that: `syspolicyd` logs `Prompt shown (6, 0)`, then the bundle is gone.)

So strip it before the first launch, not after:

```bash
xattr -dr com.apple.quarantine "/Applications/AgentsMonitor.app"
open /Applications/AgentsMonitor.app
```

On macOS 15+, **System Settings → Privacy & Security → Open Anyway** also works — just make sure you never click Move to Trash. A copy you
built yourself needs none of this: `xcodebuild` registers an execution-policy exception for it,
so it never gets prompted.

If the app does vanish, nothing is lost but the bundle — your accounts, settings and alert
history live in `defaults`, so reinstalling and clearing quarantine brings it all back.

## First run

1. **No Dock icon.** Agents Monitor is a menu-bar-only app (`LSUIElement`); look for the gauge
   icon in the menu bar. A **welcome window** opens on first launch (once after updating from an
   older version too) with an **Open at Login** switch, off until you turn it on. Reopen it from
   Settings → About → **Welcome Guide…**. If the icon is hidden, open Agents Monitor again from
   Applications or Raycast: that opens Settings.
2. **Accounts are auto-discovered.** Agents Monitor checks `~/.claude` and any `~/.claude-*`
   directory for a matching keychain entry, and `~/.codex` and any `~/.codex-*` directory for a
   readable `auth.json`, adding every one it finds — named from that profile's email/org in its
   `.claude.json`, or from the signed-in address in the stored Codex token. If you use one
   profile of one agent, you'll see one account row. Nothing is added for a directory
   without usable credentials — check
   [Troubleshooting](USER-GUIDE.md#troubleshooting) if you expected an account that didn't show
   up. Each provider is scanned once, so upgrading picks up a newly supported one without
   re-adding accounts you've since removed.
3. **Notification permission.** macOS will prompt to allow notifications. Click **Allow** if
   you want desktop alerts — without it, desktop notifications are silently dropped (ntfy and
   toast alerts still work regardless of this permission).
4. It starts polling immediately at the default 180-second interval. The popover fills in as
   soon as the first poll for each account completes.

## Updating

- **Homebrew:** `brew upgrade --cask agents-monitor`
- **Manual / build from source:** repeat the install steps above — settings, accounts, and
  alert history all live in `UserDefaults` and the keychain, independent of the app bundle, so
  replacing the `.app` doesn't lose anything.

## Uninstall

```bash
# if installed via Homebrew
brew uninstall --cask agents-monitor

# otherwise, just remove the app
rm -rf /Applications/AgentsMonitor.app
```

Also remove it from **System Settings → General → Login Items** if you enabled "Open at
Login" and it's still listed there.

To forget all settings and accounts (optional — this does not touch your actual Claude Code or
Codex login, only Agents Monitor's own state):

```bash
defaults delete com.roy.agentsmonitor
rm -rf ~/Library/Application\ Support/AgentsMonitor    # usage history behind the graphs, OpenRouter spend history
```

If you added any **own-login accounts** or **OpenRouter keys**, Agents Monitor stored them in its own
keychain items: `AgentsMonitor-account-<uuid>` per own-login account,
`AgentsMonitor-openrouter-management` for the management key and `AgentsMonitor-openrouter-key-<uuid>`
per pasted key. `defaults delete` above does not remove these — list and delete them explicitly if
you want them gone:

```bash
# list them
security dump-keychain 2>/dev/null | grep -A1 -E 'AgentsMonitor-(account|openrouter)-' | grep '"svce"' | sort -u

# delete one by its exact service name
security delete-generic-password -s "AgentsMonitor-account-<uuid>"
```

Uninstalling never touches any `Claude Code-credentials*` keychain item or any
`<CODEX_HOME>/auth.json` — those belong to Claude Code and Codex, not to this app, and Agents
Monitor only ever reads them.
