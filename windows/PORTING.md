# The Windows app: rules

The Windows app is a second app in C# that behaves and looks like the Mac app. The Swift code is the reference: same numbers, same states, same words, same stored JSON. `vectors/` holds what the Swift code does; the C# tests read it.

## Shape

- `src/Core` (plain .NET, no Windows call, runs on every system), `src/Platform` (Windows parts without a screen), `src/App` (WPF screens, look from `external/PadinaDesignSystem/windows`).
- One C# file per Swift file, same name, same order inside, same names in C# case. A Swift file with a client and pure code has two: `OpenRouter.cs` and `OpenRouterClient.cs`.
- Port behaviour, not syntax. Keep the comments that say why. No features, options or layers the Mac app does not have.
- Dependencies: the .NET library with WPF. Nothing else.

## Threads

- The store and the screens live on the window's thread, as `@MainActor` in Swift. Files, secrets and requests run off it (`Task.Run` around blocking calls). `await` comes back to the window's thread, so never `ConfigureAwait(false)`, `.Result`, `.Wait()` or a lock in the store.
- Between two `await`s nothing else runs. After an `await`, look again: the account may be gone or have another sign-in.
- Time comes from a `TimeProvider`, never from `DateTime.Now`.

## Values

- Records and `Seq<T>` (a list that compares by content). Change with `with { … }`.
- `Json` reads loosely, like Swift's `as?`: missing, null or another type is null. `true` counts as the number 1 and 1 as `true`, as in Swift, except where Swift checks for it.
- `Read` returns null exactly where Swift's decoder would throw, and falls back field by field exactly where Swift does.
- Writing leaves nil fields out. Ids are upper-case (`Json.Id`). Stored dates count seconds from 2001 (`Json.SwiftDate`); history files and the usage cache count from 1970.
- Rounding goes away from zero (`Json.Rounded`). Numbers, money and stored text use the invariant culture. Only clock times and dates on the screen follow the PC's settings.
- Text is compared with `StringComparison.Ordinal`; emails and paths without case.
- Regex: the Swift patterns are ASCII. `[0-9]` for `\d`, `\z` for a final `$`.

## Sign-ins and secrets

- Files of Claude Code, Codex and Google are opened only by `Core/Logins/LoginFiles.cs`: with all sharing allowed, one read, closed at once, never written. The normal .NET way (`File.ReadAllText`) makes Claude Code lose a renewed sign-in.
- `AppHome` says where things are, `Endpoints` which servers. Both refuse real folders and other servers in a mix. No other code asks for the user's home folder.
- Never a token, key, email, answer or private topic in a log, an exception text or a test name. Requests with a token do not follow redirects.

## Words

Words are the Mac's, character for character, but for the machine:

| Mac | Windows |
|---|---|
| Menu Bar and Popover | Tray and Panel |
| Popover, popover | Panel, panel |
| menu bar, menu-bar | tray |
| Menu bar marks | Tray marks |
| Mac alerts | Windows alerts |
| on this Mac | on this PC |
| your login Keychain, in the Keychain, in the macOS Keychain | encrypted for your Windows account |
| Couldn't save the key in the Keychain. | Couldn't save the key. |
| Couldn't read the Admin key from the Keychain | Couldn't read the saved Admin key |
| It is deleted from the Keychain | It is deleted from this PC |
| Keychain access denied | Can't open the saved login |
| in Terminal, for Terminal | in a terminal, for a terminal |
| brew install --cask antigravity-cli | winget install Google.AntigravityCLI |
| Claude Account from Another Mac…, (other Mac) | Claude Account from Another Computer…, (other computer) |
| Denied — enable in System Settings > Notifications | Off — turn on in Windows Settings > System > Notifications |
| macOS draws menu-bar text in one colour, so the number's state shows as a sign, not a colour. | Windows gives the tray icon a small square: the number, and under it one coloured mark per account. |
| Launch at login | Start with Windows |
| ⌘R, ⌘,, ⌘Q, ⌘[ | Ctrl+R, Ctrl+Comma, Ctrl+Q, Alt+Left |
| ↩ | Enter |
| VoiceOver | screen reader |
| Console: subsystem … | %LOCALAPPDATA%\AgentsMonitor\log |

"Laptop" for a login on this computer stays a laptop sign. "Claude Code login" and "Own login" stay.
The vectors hold the Mac's words; `tests/Core/Vectors/WindowsWords.cs` maps them with this table before comparing.

## Better than the Mac

Found in reviews of the Windows app; the Mac app has the same faults, and gets the fixes in its own time.

- An own login that is gone or can't be decrypted shows "Sign in again…" on its card.
- Messages about a failed save never hold the system's text, which can name a folder and with it the user.
- A 400 without a readable error is not taken as "this login is refused for good".
- The same login can't be pasted twice. Removing an account or a key deletes its secret also when the list can't be saved.
- A clock that ran ahead doesn't stop the history, the tray or the alerts after it is set right; nor does a 429 park longer than a day.
- Removing an account asks first: here the Delete key does it, and an own login can't be brought back.
- An ntfy token is not sent over http to a server outside the user's network (macOS blocks such requests by itself).

Still as on the Mac, for both to decide: a limit that moves between 79 and 80% alerts each time; an "all keys" rule alerts again after one key failed for a moment; "in the last hour" can hold days of spend after a sleep.

## Not on Windows

Guide, What's New, Welcome window, support card, feedback form, usage data, in-app updates: not yet. Settings from before the app's old name, folders inside WSL: not at all. An old setting stays in the Mac's preferences for a downgrade; there is no older Windows version, so here it goes with the next save. Two folders with the same last name share a cache file on the Mac; here a folder outside the home folder gets a short hash in the file's name.
