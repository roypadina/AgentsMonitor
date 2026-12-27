# Install on a Windows PC

For one user, no administrator. On the Mac (or any computer with the .NET 10 SDK):

    windows/build.sh <out folder>

Copy that folder and this `install` folder to the PC, then in Windows PowerShell:

    .\install.ps1 -From <out folder>

- The program goes to `%LOCALAPPDATA%\Programs\AgentsMonitor`, with a Start menu entry and an entry under Installed apps.
- Run it again to update. A running copy is closed first.
- `-NoStart` installs without starting. Use it over SSH.
- "Start with Windows" is not changed; it is off on a first install.

Remove it under Settings, Apps, Installed apps, or with `.\uninstall.ps1`. Accounts and settings in `%LOCALAPPDATA%\AgentsMonitor` stay; `.\uninstall.ps1 -RemoveData` removes them too.

The scripts are not signed, and these steps do not change PowerShell's execution policy. It must allow local scripts (`RemoteSigned`), also for the Installed apps entry; Windows' default, `Restricted`, does not. Files that came from the internet need `Unblock-File` first.
