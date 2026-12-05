$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'InstallCommon.ps1')
$setup = Enter-FixSetup
try {
    $null = Get-FixStartupShortcut
    $null = Stop-FixHelper
    if (Test-Path -LiteralPath $startupLink) {
        $null = Get-FixStartupShortcut
        Remove-Item -LiteralPath $startupLink
    }
    'Excel Alt fix is disabled. The source files remain available.'
} finally { $setup.Dispose() }
