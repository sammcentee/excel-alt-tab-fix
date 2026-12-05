$installRoot = Join-Path $env:USERPROFILE '.local\share\ExcelAltFix'
$targetExe = Join-Path $installRoot 'ExcelAltFix.exe'
$powerShellExe = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
$powerShellPaths = @($powerShellExe, (Join-Path $env:WINDIR 'SysWOW64\WindowsPowerShell\v1.0\powershell.exe'))
$scriptArguments = '-NoLogo -NoProfile -NonInteractive -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $installRoot 'ExcelAltFix.ps1')
$startupLink = Join-Path ([Environment]::GetFolderPath('Startup', 'DoNotVerify')) 'Excel Alt shortcut fix.lnk'
$shell = New-Object -ComObject WScript.Shell

function Enter-FixSetup {
    $created = $false
    $userSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $mutex = [Threading.Mutex]::new($false, "Global\ExcelAltFix.Setup.$userSid", [ref]$created)
    if (-not $created) {
        $mutex.Dispose()
        throw 'Another Excel Alt fix setup is active. Try again after it finishes.'
    }
    return $mutex
}

function Get-FixStartupShortcut {
    $link = $shell.CreateShortcut($startupLink)
    if (Test-Path -LiteralPath $startupLink) {
        $ownedExe = $link.TargetPath -eq $targetExe -and -not $link.Arguments
        $ownedScript = $link.TargetPath -in $powerShellPaths -and $link.Arguments -eq $scriptArguments
        if (-not ($ownedExe -or $ownedScript)) {
            throw 'The startup shortcut belongs to another program.'
        }
    }
    return $link
}

function Stop-FixHelper {
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $filter = "SessionId = $session AND (Name = 'ExcelAltFix.exe' OR Name = 'powershell.exe')"
    foreach ($entry in Get-CimInstance Win32_Process -Filter $filter) {
        if ($entry.ExecutablePath -eq $targetExe) {
            $previousMode = 'Compiled'
        } elseif ($entry.ExecutablePath -in $powerShellPaths -and
            $entry.CommandLine -match '^\s*(?:"[^"]+"|\S+)\s+(.+)$' -and $Matches[1] -eq $scriptArguments) {
            $previousMode = 'PowerShell'
        } else {
            continue
        }

        $process = Get-Process -Id $entry.ProcessId -ErrorAction SilentlyContinue
        if (-not $process) { continue }
        try {
            # Pin the handle and check the creation time in case Windows reused the PID.
            $null = $process.Handle
            if ($process.HasExited -or [Math]::Abs(($process.StartTime - $entry.CreationDate).TotalMilliseconds) -ge 1) { continue }
            if ($previousMode -eq 'PowerShell') {
                $stop = $null
                if ([Threading.EventWaitHandle]::TryOpenExisting("Local\ExcelAltFix.PowerShell.Stop.$($process.Id)", [ref]$stop)) {
                    try { $null = $stop.Set() } finally { $stop.Dispose() }
                    $null = $process.WaitForExit(3000)
                }
            }
            if (-not $process.HasExited) {
                $process.Kill()
                if (-not $process.WaitForExit(5000)) { throw 'The current helper did not stop.' }
            }
            $previousMode
        } finally {
            $process.Dispose()
        }
    }
}

function Start-FixHelper([string]$Mode) {
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.WorkingDirectory = $installRoot
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    if ($Mode -eq 'PowerShell') {
        $info.FileName = $powerShellExe
        $info.Arguments = $scriptArguments
    } else {
        $info.FileName = $targetExe
    }
    $process = [Diagnostics.Process]::Start($info)
    try {
        if ($Mode -eq 'Compiled') {
            if ($process.WaitForExit(500)) { throw 'The compiled helper exited at startup.' }
            return
        }
        $timer = [Diagnostics.Stopwatch]::StartNew()
        do {
            if ($process.WaitForExit(100)) { throw "The PowerShell helper exited at startup (exit code $($process.ExitCode))." }
            $ready = $null
            if ([Threading.EventWaitHandle]::TryOpenExisting("Local\ExcelAltFix.PowerShell.Ready.$($process.Id)", [ref]$ready)) {
                try { if ($ready.WaitOne(0)) { return } } finally { $ready.Dispose() }
            }
        } while ($timer.Elapsed.TotalSeconds -lt 20)
        throw 'The PowerShell helper did not report that it was ready.'
    } catch {
        if (-not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
        throw
    } finally {
        $process.Dispose()
    }
}
