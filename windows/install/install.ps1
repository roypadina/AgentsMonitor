# Installs or updates Agents Monitor for this user, no administrator. -From is the folder build.sh wrote.
param([Parameter(Mandatory = $true)][string]$From, [switch]$NoStart)
$ErrorActionPreference = 'Stop'

$local = [Environment]::GetFolderPath('LocalApplicationData')
$program = Join-Path $local 'Programs\AgentsMonitor'
$new = "$program.new"
$previous = "$program.previous"
$exe = Join-Path $program 'AgentsMonitor.exe'
$uninstall = Join-Path $PSScriptRoot 'uninstall.ps1'

$source = (Resolve-Path -LiteralPath $From).ProviderPath.TrimEnd('\')
if (-not (Test-Path -LiteralPath (Join-Path $source 'AgentsMonitor.exe'))) { throw "No AgentsMonitor.exe in $source" }
# The swap below would delete or move the folder being installed.
foreach ($folder in $program, $new, $previous) {
    if ("$source\".StartsWith("$folder\", [StringComparison]::OrdinalIgnoreCase)) { throw "-From must not be inside $folder" }
}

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

# Copy first: a copy that fails leaves the running app alone.
Remove-Folder $new
$null = [IO.Directory]::CreateDirectory($new)
Get-ChildItem -LiteralPath $source -Force | Copy-Item -Destination $new -Recurse -Force
Copy-Item -LiteralPath $uninstall -Destination $new -Force

& $uninstall -QuitOnly

$updating = [IO.Directory]::Exists($program)
if ($updating) {
    Remove-Folder $previous
    [IO.Directory]::Move($program, $previous)
}
try {
    [IO.Directory]::Move($new, $program)
} catch {
    if ($updating) { [IO.Directory]::Move($previous, $program) }
    throw
}

# WScript.Shell cannot write a path with letters outside the PC's code page, which a user name may have.
# So: the target by variable, the file made in the Public folder and then moved.
$draft = Join-Path $env:PUBLIC "AgentsMonitor-$([Guid]::NewGuid().ToString('N')).lnk"
$shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($draft)
$shortcut.TargetPath = '%LOCALAPPDATA%\Programs\AgentsMonitor\AgentsMonitor.exe'
$shortcut.Save()
Move-Item -LiteralPath $draft -Destination (Join-Path ([Environment]::GetFolderPath('Programs')) 'Agents Monitor.lnk') -Force

$info = [Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\AgentsMonitor'
$null = New-Item -Path $key -Force
$values = @{
    DisplayName = 'Agents Monitor'
    DisplayVersion = ($info.ProductVersion -split '\+')[0]
    Publisher = $info.CompanyName
    DisplayIcon = $exe
    InstallLocation = $program
    UninstallString = "powershell.exe -NoProfile -File `"$(Join-Path $program 'uninstall.ps1')`""
}
foreach ($value in $values.GetEnumerator()) { $null = New-ItemProperty -LiteralPath $key -Name $value.Key -Value $value.Value -PropertyType String -Force }
foreach ($flag in 'NoModify', 'NoRepair') { $null = New-ItemProperty -LiteralPath $key -Name $flag -Value 1 -PropertyType DWord -Force }

# The previous version stays until the new one has started; with -NoStart, until the next install.
if (-not $NoStart) {
    $app = Start-Process -FilePath $exe -WorkingDirectory $program -PassThru
    $null = $app.Handle  # without this Windows PowerShell has no ExitCode later
    if ($app.WaitForExit(5000) -and $app.ExitCode -ne 0) {
        if (-not $updating) { throw "Agents Monitor ended right after its start (code $($app.ExitCode))." }
        Remove-Folder $program
        [IO.Directory]::Move($previous, $program)
        Start-Process -FilePath $exe -WorkingDirectory $program
        throw "The new version ended right after its start (code $($app.ExitCode)). The previous one is back."
    }
    Remove-Folder $previous
}
Write-Host "Agents Monitor $($values.DisplayVersion) is installed."
