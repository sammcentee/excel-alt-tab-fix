# Exercise the install and disable entry points with a temporary profile and Startup folder.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("Excel Alt test " + [guid]::NewGuid())
$sourceRoot = Join-Path $tempRoot 'source'
$testStartup = Join-Path $tempRoot 'Startup'
$testLink = Join-Path $testStartup 'Excel Alt shortcut fix.lnk'
$originalProfile = $env:USERPROFILE

function Assert($condition, $description) {
    if (-not $condition) { throw $description }
}

try {
    $env:USERPROFILE = Join-Path $tempRoot 'test [profile]'
    $installed = Join-Path $env:USERPROFILE '.local\share\ExcelAltFix'
    New-Item -ItemType Directory -Path $sourceRoot, $env:USERPROFILE | Out-Null
    foreach ($name in 'Install.ps1', 'Disable.ps1', 'InstallCommon.ps1') {
        Copy-Item -LiteralPath (Join-Path $repo $name) -Destination $sourceRoot
    }
    foreach ($name in 'ExcelAltFix.ps1', 'NativeMethods.ps1') {
        Set-Content -LiteralPath (Join-Path $sourceRoot $name) -Value '# Dummy payload'
    }

    # Keep real .lnk reads and writes in the fixture. Never launch or stop a desktop helper.
    $worker = @{ Mode = $null; FailNextStart = $false }
    Add-Content -LiteralPath (Join-Path $sourceRoot 'InstallCommon.ps1') -Value @'

$startupLink = $testLink
function Enter-FixSetup { [IO.MemoryStream]::new() }
function Stop-FixHelper { $worker.Mode; $worker.Mode = $null }
function Start-FixHelper($Mode) {
    if ($worker.FailNextStart) {
        $worker.FailNextStart = $false
        if ($worker.LockOnFailure) {
            $worker.Lock = [IO.File]::Open((Join-Path $installRoot 'ExcelAltFix.ps1'), 'Open', 'Read', 'None')
        }
        throw 'Test startup failure.'
    }
    $worker.Mode = $Mode
}
function Start-Process { throw 'Unexpected process launch in install test.' }
function Stop-Process { throw 'Unexpected process stop in install test.' }
function Get-CimInstance { throw 'Unexpected process lookup in install test.' }
'@
    $install = Join-Path $sourceRoot 'Install.ps1'
    $disable = Join-Path $installed 'Disable.ps1'
    & $install -Mode PowerShell | Out-Null
    Assert ($worker.Mode -eq 'PowerShell') 'The installer did not start the script.'
    Assert (Test-Path -LiteralPath $testLink) 'Missing PowerShell Startup shortcut.'
    $shell = New-Object -ComObject WScript.Shell
    $link = $shell.CreateShortcut($testLink)
    Assert ((Split-Path $link.TargetPath -Leaf) -eq 'powershell.exe') 'Wrong PowerShell shortcut host.'
    Assert ($link.Arguments.Contains(('"' + (Join-Path $installed 'ExcelAltFix.ps1') + '"'))) 'The script path must stay quoted.'
    Assert (Test-Path -LiteralPath (Join-Path $installed 'NativeMethods.ps1')) 'Missing PowerShell interop script.'
    Assert (-not (Test-Path -LiteralPath (Join-Path $installed 'ExcelAltFix.exe'))) 'The script-only install generated an executable.'

    & (Join-Path $installed 'Install.ps1') -Mode PowerShell | Out-Null
    $payload = Join-Path $installed 'ExcelAltFix.ps1'
    $originalHash = (Get-FileHash -LiteralPath $payload).Hash
    Set-Content -LiteralPath (Join-Path $sourceRoot 'ExcelAltFix.ps1') -Value '# Updated dummy payload'
    $worker.Mode = @('PowerShell', 'PowerShell') # A second launch can overlap the stop.
    $worker.FailNextStart = $true
    $failed = $false
    try { & $install -Mode PowerShell | Out-Null } catch { $failed = $_.Exception.Message -eq 'Test startup failure.' }
    Assert $failed 'The installer did not report the failed start.'
    Assert (($worker.Mode -is [string]) -and $worker.Mode -eq 'PowerShell') 'The installer did not restart the previous helper.'
    Assert ((Get-FileHash -LiteralPath $payload).Hash -eq $originalHash) 'The installer did not restore the previous script.'
    Assert ($shell.CreateShortcut($testLink).Arguments -eq $link.Arguments) 'The failed update changed the shortcut.'

    $worker.FailNextStart = $worker.LockOnFailure = $true
    $message = ''
    try { & $install -Mode PowerShell | Out-Null } catch { $message = $_.Exception.Message }
    finally { if ($worker.Lock) { $worker.Lock.Dispose() } }
    $backup = Get-ChildItem -LiteralPath $installed -Recurse -Filter 'ExcelAltFix.ps1' |
        Where-Object { $_.Directory.Name -eq 'backup' }
    Assert ($backup -and $message.Contains($backup.DirectoryName)) 'Setup did not identify the backup after a locked rollback.'
    Assert ((Get-FileHash -LiteralPath $backup.FullName).Hash -eq $originalHash) 'A locked rollback lost the original script.'

    & $disable | Out-Null
    Assert ($null -eq $worker.Mode) 'Disable left the helper active.'
    Assert (-not (Test-Path -LiteralPath $testLink)) 'Disable left the Startup shortcut.'
    & $disable | Out-Null

    # A different script can use the same host and shortcut name.
    $foreign = $shell.CreateShortcut($testLink)
    $foreign.TargetPath = $link.TargetPath
    $foreign.Arguments = '-NoProfile -File "C:\Unrelated.ps1"'
    $foreign.Save()
    foreach ($entry in $install, $disable) {
        $blocked = $false
        try {
            if ($entry -eq $install) { & $entry -Mode PowerShell | Out-Null }
            else { & $entry | Out-Null }
        } catch { $blocked = $true }
        Assert $blocked 'An entry point accepted a foreign Startup shortcut.'
        Assert (Test-Path -LiteralPath $testLink) 'An entry point removed a foreign Startup shortcut.'
        Assert ($shell.CreateShortcut($testLink).Arguments -eq $foreign.Arguments) 'An entry point changed a foreign Startup shortcut.'
    }
    'Installer checks passed.'
} finally {
    $env:USERPROFILE = $originalProfile
    if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Recurse -Force }
}
