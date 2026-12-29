# For coding agents

Agents Monitor is a Mac menu-bar app (Swift). [CONTRIBUTING.md](CONTRIBUTING.md) holds for you too. Its Windows twin (C#) has its own repo: [AgentsMonitor-Windows](https://github.com/roypadina/AgentsMonitor-Windows).

**One rule for the two:** a change to what the app decides, stores or says is done when both repos have it. This repo is the source of the shared files (`vectors/` and the test fixtures): change them here, never in the Windows repo's submodule. Order:

1. Commit here, with the shared test vectors written again (`vectors/README.md`).
2. In the Windows repo: move the pin (`external/AgentsMonitor`), change the C# code, run the tests, push.

A fix that starts on Windows: push it, bring it here, then set `twin-seen` here to that Windows commit. Every change here gets a line in the Windows
repo's `MAC-CHANGES.md` (`to do`, `done` or `not for Windows`): the maintainer decides, so ask. A Windows change this app does not need:
move `twin-seen` and say why in the commit. The `Twin` workflow lists the Windows commits nobody has looked at in its run summary, and opens one issue labelled `twin` when one has waited for a day.

- Mac: `swift test --package-path AgentsMonitorKit` and `swift test --package-path Scripts/render-screenshots`.
- Public repository: never a token, a real account name, an ntfy topic or a personal path, also not in tests and vectors.
