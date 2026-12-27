# For coding agents

Agents Monitor is a Mac menu-bar app (Swift) with a Windows twin (C#, `windows/`). [CONTRIBUTING.md](CONTRIBUTING.md) holds for both.

**One rule for the two:** a change to `AgentsMonitorKit` or to a screen is done when the shared test vectors are written again (`vectors/README.md`) and both test suites pass. When the Windows side cannot follow at once, note the gap in `windows/PORTING.md`, section "Not on Windows".

- Mac: `swift test --package-path AgentsMonitorKit` and `swift test --package-path Scripts/render-screenshots`.
- Windows: `cd windows && dotnet build`, then the test program of `tests/Core` (runs everywhere) and `tests/Windows` (runs on Windows).
- Public repository: never a token, a real account name, an ntfy topic or a personal path, also not in tests and vectors.
