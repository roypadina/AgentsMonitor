# Removes Agents Monitor for this user. Your accounts and settings stay unless -RemoveData.
# -QuitOnly only ends the installed copy; install.ps1 uses it.
param([switch]$RemoveData, [switch]$QuitOnly)
$ErrorActionPreference = 'Stop'

$local = [Environment]::GetFolderPath('LocalApplicationData')
$program = Join-Path $local 'Programs\AgentsMonitor'
$exe = Join-Path $program 'AgentsMonitor.exe'

function Remove-Folder($folder) {
    if (-not [IO.Directory]::Exists($folder)) { return }
    Remove-Links $folder
    [IO.Directory]::Delete($folder, $true)
}

# Windows PowerShell's Delete stops with an error at a link to another folder. The link goes first; what it points to stays.
function Remove-Links($folder) {
    foreach ($inner in [IO.Directory]::GetDirectories($folder)) {
        if ([IO.File]::GetAttributes($inner) -band [IO.FileAttributes]::ReparsePoint) { [IO.Directory]::Delete($inner) } else { Remove-Links $inner }
    }
}

function Get-Ours { @(Get-Process -Name AgentsMonitor -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe }) }

if (Get-Ours) {
    # The event the running copy listens to, so it can save and take its icon away.
    $name = 'Global\AgentsMonitor-quit-' + [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $quit = $null
    if ([Threading.EventWaitHandle]::TryOpenExisting($name, [ref]$quit)) {
        [void]$quit.Set()
        $quit.Dispose()
        # It may be renewing a login, which the server gives only once: up to a minute. Ending it then could sign that account out.
        for ($i = 0; $i -lt 650 -and (Get-Ours); $i++) { Start-Sleep -Milliseconds 100 }
    }
    # Not heard, or it hangs.
    foreach ($process in Get-Ours) {
        Stop-Process -InputObject $process -Force
        $process.WaitForExit()
    }
}
if ($QuitOnly) { return }

# A folder that is some process's current folder cannot be removed.
Set-Location -LiteralPath $env:TEMP
[Environment]::CurrentDirectory = $env:TEMP

# Names as in the app: windows/src/Platform/Shell.
$appName = 'Agents Monitor'
$appId = 'RoyPadina.AgentsMonitor'

$run = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Microsoft\Windows\CurrentVersion\Run', $true)
if ($run) {
    # An entry for a copy in another folder is that copy's.
    if (([string]$run.GetValue($appName)).StartsWith("`"$exe`"", [StringComparison]::OrdinalIgnoreCase)) { $run.DeleteValue($appName) }
    $run.Dispose()
}

try {
    $null = [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
    [Windows.UI.Notifications.ToastNotificationManager]::History.Clear($appId)
} catch { }  # never showed one, or notifications are off

foreach ($key in "HKCU:\Software\Classes\AppUserModelId\$appId", 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\AgentsMonitor') {
    if (Test-Path -LiteralPath $key) { Remove-Item -LiteralPath $key -Recurse -Force }
}

$link = Join-Path ([Environment]::GetFolderPath('Programs')) "$appName.lnk"
if (Test-Path -LiteralPath $link) { Remove-Item -LiteralPath $link -Force }

$folders = "$program.new", "$program.previous", $program
if ($RemoveData) { $folders += Join-Path $local 'AgentsMonitor' }
else { $folders += Join-Path $local 'AgentsMonitor\sign-in' }  # a sign-in that was cut off leaves its login there in plain text
# Not Remove-Item: Windows PowerShell follows links inside a folder and empties what they point to.
foreach ($folder in $folders) { Remove-Folder $folder }
Write-Host 'Agents Monitor is removed.'
