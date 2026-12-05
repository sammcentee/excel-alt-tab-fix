# Run in Windows PowerShell. Dot-sourcing loads the helper without installing its hooks.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'ExcelAltFix.ps1')

function Assert-Equal($actual, $expected, $description) {
    if ($actual -ne $expected) {
        throw "$description. Expected '$expected', got '$actual'."
    }
}

# Verify the layout that SendInput and the two Windows hook callbacks expect.
$layout = if ([IntPtr]::Size -eq 8) { @(40, 8, 24, 32, 24) } else { @(28, 4, 20, 24, 20) }
Assert-Equal ([Runtime.InteropServices.Marshal]::SizeOf([type][ExcelAltFix.Input])) $layout[0] 'INPUT size'
Assert-Equal ([Runtime.InteropServices.Marshal]::OffsetOf([type][ExcelAltFix.Input], 'data').ToInt32()) $layout[1] 'INPUT union offset'
Assert-Equal ([Runtime.InteropServices.Marshal]::SizeOf([type][ExcelAltFix.KeyboardEvent])) $layout[2] 'KBDLLHOOKSTRUCT size'
Assert-Equal ([Runtime.InteropServices.Marshal]::SizeOf([type][ExcelAltFix.MouseEvent])) $layout[3] 'MSLLHOOKSTRUCT size'
Assert-Equal ([Runtime.InteropServices.Marshal]::OffsetOf([type][ExcelAltFix.MouseEvent], 'extraInfo').ToInt32()) $layout[4] 'Mouse tag offset'

$script:foreground = [IntPtr]42
$script:excel = $true
$script:held = $false
$script:inputsSent = New-Object Collections.ArrayList
$script:sendCounts = New-Object 'Collections.Generic.Queue[int]'

function Get-AltForeground { $script:foreground }
function Test-ExcelWindow($window) { $script:excel }
function Test-AltModifierHeld { $script:held }
function Send-AltInput([ExcelAltFix.Input[]]$inputs) {
    foreach ($inputEvent in $inputs) { [void]$script:inputsSent.Add($inputEvent) }
    if ($script:sendCounts.Count -gt 0) { return $script:sendCounts.Dequeue() }
    return $inputs.Count
}

function New-TestKey([int]$vk, [int]$scan, [int]$flags = 0) {
    $key = New-Object ExcelAltFix.KeyboardEvent
    $key.vk = $vk
    $key.scan = $scan
    $key.flags = $flags
    return $key
}

$alt = New-TestKey 0xA4 0x38
$tab = New-TestKey 9 0x0F
$rightAlt = New-TestKey 0x12 0x38 1
$tag = [uint32]3457816560
$taggedAlt = New-TestKey 0xA4 0x38
$taggedAlt.extraInfo = [UIntPtr]::new($tag)

Assert-Equal (Invoke-AltKeyboard 0x104 $taggedAlt) $false 'Pass the helper replay unchanged'
Assert-Equal (Invoke-AltKeyboard 0x104 $alt) $true 'Hold left Alt down'
Assert-Equal (Invoke-AltKeyboard 0x104 $alt) $true 'Ignore repeat'
Assert-Equal (Invoke-AltKeyboard 0x105 $alt) $true 'Consume left Alt up'
Assert-Equal $inputsSent.Count 2 'One F10 tap'
Assert-Equal $inputsSent[0].data.keyboard.vk 0x79 'F10 key'
Assert-Equal $inputsSent[0].data.keyboard.flags 0 'F10 down'
Assert-Equal $inputsSent[1].data.keyboard.flags 2 'F10 up'
Assert-Equal $inputsSent[0].data.keyboard.extraInfo.ToUInt64() $tag 'Replay tag'
$inputsSent.Clear()

Assert-Equal (Invoke-AltKeyboard 0x104 $rightAlt) $false 'Pass right Alt'
$script:held = $true
Assert-Equal (Invoke-AltKeyboard 0x104 $alt) $false 'Pass Alt with another modifier held'
$script:held = $false
$script:excel = $false
Assert-Equal (Invoke-AltKeyboard 0x104 $alt) $false 'Pass Alt outside Excel'
$script:excel = $true
Assert-Equal (Invoke-AltKeyboard 0x104 $alt) $true 'Start tap'
$script:foreground = [IntPtr]43
Assert-Equal (Invoke-AltKeyboard 0x105 $alt) $true 'Consume release after focus change'
Assert-Equal $inputsSent.Count 0 'No F10 after focus change'

Assert-Equal (Invoke-AltKeyboard 0x104 $alt) $true 'Start Alt+Tab'
Assert-Equal (Invoke-AltKeyboard 0x104 $tab) $true 'Consume original Tab'
Assert-Equal $inputsSent.Count 2 'Alt+Tab replay length'
Assert-Equal $inputsSent[0].data.keyboard.vk 0xA4 'Alt replay comes first'
Assert-Equal $inputsSent[1].data.keyboard.vk 9 'Tab replay comes second'
Assert-Equal (Invoke-AltKeyboard 0x105 $alt) $false 'Pass physical Alt release'
Assert-Equal $script:forwardedAlt $false 'Release ends Alt+Tab'
$inputsSent.Clear()

Assert-Equal (Invoke-AltKeyboard 0x104 $alt) $true 'Start Alt+wheel'
$mouse = New-Object ExcelAltFix.MouseEvent
$mouse.mouseData = [Convert]::ToUInt32('FF880000', 16) # -120 wheel delta
Assert-Equal (Invoke-AltMouse 0x200 $mouse) $false 'Mouse movement leaves tap pending'
Assert-Equal (Invoke-AltMouse 0x20A $mouse) $true 'Replay wheel with held Alt'
Assert-Equal $inputsSent.Count 2 'Alt+wheel replay length'
Assert-Equal $inputsSent[1].type 0 'Mouse INPUT type'
Assert-Equal $inputsSent[1].data.mouse.mouseData ([Convert]::ToUInt32('FFFFFF88', 16)) 'Signed wheel delta'
Assert-Equal (Invoke-AltKeyboard 0x105 $alt) $false 'Pass Alt release after wheel'
$inputsSent.Clear()

Assert-Equal (Invoke-AltKeyboard 0x104 $alt) $true 'Start partial F10 case'
$script:sendCounts.Enqueue(1)
Assert-Equal (Invoke-AltKeyboard 0x105 $alt) $true 'Consume release on partial F10 replay'
Assert-Equal $inputsSent.Count 3 'Retry the missing F10 release'
Assert-Equal $inputsSent[2].data.keyboard.flags 2 'Retry F10 up'
Assert-Equal $script:enabled $false 'Disable helper after partial replay'
Assert-Equal (Invoke-AltKeyboard 0x104 $alt) $false 'Pass Alt after failure'

$inputsSent.Clear()
$script:enabled = $true
Assert-Equal (Invoke-AltKeyboard 0x104 $alt) $true 'Start failed chord case'
$script:sendCounts.Enqueue(0)
Assert-Equal (Invoke-AltKeyboard 0x104 $tab) $false 'Pass the original Tab if replay fails'
Assert-Equal $inputsSent.Count 3 'Retry the missing Alt down'
Assert-Equal $inputsSent[2].data.keyboard.vk 0xA4 'Retry Alt down before Tab'
Assert-Equal $script:enabled $false 'Disable helper after failed chord'
Assert-Equal (Invoke-AltKeyboard 0x105 $alt) $false 'Release restored Alt'
Assert-Equal $script:forwardedAlt $false 'Clear the restored Alt state'

"Runtime checks passed ($([IntPtr]::Size * 8)-bit host)."
