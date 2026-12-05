param([ValidateSet('Compiled', 'PowerShell')][string]$Mode = 'Compiled')

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'InstallCommon.ps1')
$setup = Enter-FixSetup
$stage = $null
$keepBackup = $false
try {
    $null = Get-FixStartupShortcut
    $names = @('Install.ps1', 'Disable.ps1', 'InstallCommon.ps1')
    if ($Mode -eq 'PowerShell') {
        $names += 'ExcelAltFix.ps1', 'NativeMethods.ps1'
    } else {
        $names += 'ExcelAltFix.cs'
    }

    # Prepare the complete update before stopping the current helper.
    $null = [IO.Directory]::CreateDirectory($installRoot)
    $stage = Join-Path $installRoot ([Guid]::NewGuid().ToString())
    $backup = Join-Path $stage 'backup'
    $null = [IO.Directory]::CreateDirectory($backup)
    foreach ($name in $names) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination (Join-Path $stage $name)
    }
    if ($Mode -eq 'Compiled') {
        $compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
        $output = Join-Path $stage 'ExcelAltFix.exe'
        & $compiler /nologo /warnaserror /platform:x64 /target:winexe /reference:System.Windows.Forms.dll /reference:System.Drawing.dll "/out:$output" (Join-Path $stage 'ExcelAltFix.cs')
        if ($LASTEXITCODE -ne 0) { throw 'The helper did not compile.' }
        $names += 'ExcelAltFix.exe'
    }

    $previous = Stop-FixHelper | Select-Object -Last 1
    $changed = @()
    $started = $false
    try {
        foreach ($name in $names) {
            $target = Join-Path $installRoot $name
            if ([IO.File]::Exists($target)) {
                [IO.File]::Move($target, (Join-Path $backup $name))
            }
            $changed += $name
            [IO.File]::Move((Join-Path $stage $name), $target)
        }
        Start-FixHelper $Mode
        $started = $true
        $shortcut = Get-FixStartupShortcut
        if ($Mode -eq 'PowerShell') {
            $shortcut.TargetPath = $powerShellExe
            $shortcut.Arguments = $scriptArguments
        } else {
            $shortcut.TargetPath = $targetExe
            $shortcut.Arguments = ''
        }
        $shortcut.WorkingDirectory = $installRoot
        $shortcut.Description = 'Use one left-Alt tap for Excel ribbon shortcuts.'
        $shortcut.WindowStyle = 7
        $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($startupLink))
        $shortcut.Save()
    } catch {
        try {
            if ($started) { $null = Stop-FixHelper }
            foreach ($name in $changed) {
                $oldFile = Join-Path $backup $name
                $target = Join-Path $installRoot $name
                if ([IO.File]::Exists($target)) { Remove-Item -LiteralPath $target -Force }
                if ([IO.File]::Exists($oldFile)) { [IO.File]::Move($oldFile, $target) }
            }
        } catch {
            $keepBackup = $true
            throw "Setup could not restore all files. The remaining backup files are in '$backup'. $($_.Exception.Message)"
        }
        if ($previous) { Start-FixHelper $previous }
        throw
    }
    "Excel Alt fix ($Mode) is enabled now and at sign-in."
} finally {
    try {
        if ($stage -and !$keepBackup -and [IO.Directory]::Exists($stage)) { Remove-Item -LiteralPath $stage -Recurse -Force }
    } finally { $setup.Dispose() }
}
