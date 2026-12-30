# Swift parity vectors

These are the Mac implementation's results for the tests of the Windows app, which reads them from here:
[AgentsMonitor-Windows](https://github.com/roypadina/AgentsMonitor-Windows) holds this repo as a submodule. The Swift
tests call the same decoders, models and view helpers the app uses. Decoder
payloads, including broken JSON, are stored as text in `in.json`.

Regenerate from the repository root on macOS with the render dependency already
restored.

```sh
WRITE_VECTORS=1 swift test --package-path AgentsMonitorKit --filter Vector
WRITE_VECTORS=1 swift test --package-path Scripts/render-screenshots --filter WordVector
```

Run the same commands without `WRITE_VECTORS` to verify. The tests compare
parsed JSON and report the first differing case. Files use sorted keys,
indentation, unescaped slashes and a final newline.

Each file has an `about` string and an ordered `cases` array. Each case has a
unique `name`, an `in` object and an `out` value. Mixed files use
`in.operation` or `in.type` to select the function. Optional fields are omitted.
Thrown errors use an `error` field with the case name or a value such as
`http:503`. Alert sequences contain ordered steps and final memory. Snapshot
dumps contain the limit and spend rows, worst and blocking grades, compact limit
IDs, reset grants, plan and credit fields, and notes. Money computed with
floating point can be compared with a small numeric tolerance.

Times are Unix epoch seconds. In `stored.json`, fields encoded as Swift
`Date` use seconds since 2001-01-01 UTC, as in the app's saved settings and alert
memory. Stored history samples and shared-cache timestamps are already Unix
epoch numbers. The appended history line has its JSON keys sorted for stable
comparison. Localized times use `<clock:EPOCH>` and localized dates use
`<date:EPOCH>`. Cases that need the live menu-bar clock carry relative ages.
New account IDs assigned by the view helpers are replaced with the case's
`generatedId` in the dump.

In `account-file.json`, `export` and `plan` take stored accounts and settings,
a fixture home, and the folder facts for that home. Optional `folderSpellings`
maps file names to the actual spellings of existing folders. `plan` takes the sheet choices
and replaces each new UUID with the next `generatedIds` value in file order.
File inputs and outputs are UTF-8 text, including the final newline and the check.
Compare export text byte for byte. `roundTrip` reads, plans, applies to the fixture
state and exports the result. A read input can also give raw `bytes` or
`repeatByte` and `count` for the size boundary.

In `commands.json`, each case supplies the versioned command state, history samples,
a fixture clock and home, and the request arguments and input. The clock and dates in
the saved state are Unix epoch seconds. `running` selects a fixture host. Its folder
lookup, stored-login check and switch failure have fields in `in`. It allocates the
IDs from `generatedIds` and completes any refresh it starts at the fixture clock.
Compare `out.out` and `out.err` as exact UTF-8 strings, including the final LF.
Compare `out.exit` and the structured `out.stateAfter` separately.
