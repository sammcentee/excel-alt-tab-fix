#requires -Version 5.1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'NativeMethods.ps1')

$script:pending = $false
$script:forwardedAlt = $false
$script:enabled = $true
$script:tray = $null
$script:injectionTag = [UIntPtr]::new([uint32]0xCE1A17F0L)
$script:inputSize = [Runtime.InteropServices.Marshal]::SizeOf([type][ExcelAltFix.Input])
# Left, right, and middle buttons; vertical wheel; X buttons; horizontal wheel.
$script:mouseFlags = @{
    0x201 = 0x2;   0x202 = 0x4;   0x204 = 0x8;   0x205 = 0x10
    0x207 = 0x20;  0x208 = 0x40;  0x20A = 0x800; 0x20B = 0x80
    0x20C = 0x100; 0x20E = 0x1000
}

function Get-AltForeground {
    [ExcelAltFix.Native]::GetForegroundWindow()
}

function Test-ExcelWindow ([IntPtr]$window) {
    if ($window -eq [IntPtr]::Zero) { return $false }
    $name = [Text.StringBuilder]::new(64)
    if (![ExcelAltFix.Native]::GetClassName($window, $name, $name.Capacity) -or $name.ToString() -cne 'XLMAIN') {
        return $false
    }

    [uint32]$processId = 0
    [void][ExcelAltFix.Native]::GetWindowThreadProcessId($window, [ref]$processId)
    $handle = [ExcelAltFix.Native]::OpenProcess(0x1000, $false, $processId)
    if ($handle -eq [IntPtr]::Zero) { return $false }
    $token = [IntPtr]::Zero
    try {
        if (![ExcelAltFix.Native]::OpenProcessToken($handle, 8, [ref]$token)) { return $false }
        $elevated = 0
        $length = 0
        if (![ExcelAltFix.Native]::GetTokenInformation($token, 20, [ref]$elevated, 4, [ref]$length) -or $elevated) {
            return $false
        }
        $process = [Diagnostics.Process]::GetProcessById($processId)
        try { return $process.ProcessName -eq 'EXCEL' }
        finally { $process.Dispose() }
    }
    finally {
        if ($token -ne [IntPtr]::Zero) { [void][ExcelAltFix.Native]::CloseHandle($token) }
        [void][ExcelAltFix.Native]::CloseHandle($handle)
    }
}

function Test-AltModifierHeld {
    # Shift, Ctrl, right Alt, Windows keys, mouse buttons, and an existing left Alt press.
    foreach ($vk in 0x10,0x11,0xA5,0x5B,0x5C,1,2,4,5,6,0xA4) {
        if ([ExcelAltFix.Native]::GetAsyncKeyState($vk) -band 0x8000) { return $true }
    }
    return $false
}

function New-AltKeyInput ($vk, $scan, $flags, [bool]$up) {
    $keyboard = [ExcelAltFix.KeyboardInput]::new()
    $keyboard.vk = $vk
    $keyboard.scan = $scan
    $keyboard.flags = $flags -band 1
    if ($up) { $keyboard.flags += 2 }
    $keyboard.extraInfo = $script:injectionTag
    $union = [ExcelAltFix.InputData]::new()
    $union.keyboard = $keyboard
    $event = [ExcelAltFix.Input]::new()
    $event.type = 1
    $event.data = $union
    return $event
}

function New-AltMouseInput ($mouse, $flags) {
    $left = [ExcelAltFix.Native]::GetSystemMetrics(76)
    $top = [ExcelAltFix.Native]::GetSystemMetrics(77)
    $width = [ExcelAltFix.Native]::GetSystemMetrics(78)
    $height = [ExcelAltFix.Native]::GetSystemMetrics(79)
    $x = [int][Math]::Round(($mouse.point.x - $left) * 65535.0 / [Math]::Max(1, $width - 1))
    $y = [int][Math]::Round(($mouse.point.y - $top) * 65535.0 / [Math]::Max(1, $height - 1))
    $button = $mouse.mouseData -shr 16
    if (($flags -band 0x1800) -and ($button -band 0x8000)) {
        $button = $button -bor 0xFFFF0000L  # Sign-extend a negative wheel delta.
    }
    $replay = [ExcelAltFix.MouseInput]::new()
    $replay.x = [Math]::Max(0, [Math]::Min(65535, $x))
    $replay.y = [Math]::Max(0, [Math]::Min(65535, $y))
    $replay.mouseData = $button
    $replay.flags = $flags -bor 0xC001
    $replay.extraInfo = $script:injectionTag
    $union = [ExcelAltFix.InputData]::new()
    $union.mouse = $replay
    $event = [ExcelAltFix.Input]::new()
    $event.data = $union
    return $event
}

function Send-AltInput ([ExcelAltFix.Input[]]$inputs) {
    [ExcelAltFix.Native]::SendInput($inputs.Length, $inputs, $script:inputSize)
}

function Disable-AltFix {
    $script:enabled = $false
    if ($script:pending) {
        $script:pending = $false
        $script:forwardedAlt = (Send-AltInput $script:bufferedAlt) -eq 1
    }
    if ($script:tray) { $script:tray.Text = 'Excel Alt helper disabled after input failure' }
}

function Send-AltCombination ($event) {
    $script:pending = $false
    $sent = Send-AltInput @($script:bufferedAlt, $event)
    $script:forwardedAlt = $sent -gt 0
    if ($sent -eq 2) { return $true }
    if ($sent -eq 0) { $script:forwardedAlt = (Send-AltInput $script:bufferedAlt) -eq 1 }
    Disable-AltFix
    return $false
}

function Invoke-AltKeyboard ([int]$message, [ExcelAltFix.KeyboardEvent]$key) {
    if ($key.extraInfo -eq $script:injectionTag) { return $false }
    $up = $message -eq 0x101 -or $message -eq 0x105
    $leftAlt = $key.vk -eq 0xA4 -or ($key.vk -eq 0x12 -and !($key.flags -band 1))
    if ($script:forwardedAlt) {
        if ($leftAlt -and $up) { $script:forwardedAlt = $false }
        return $false
    }
    if ($script:pending) {
        if (!$leftAlt) {
            return Send-AltCombination (New-AltKeyInput $key.vk $key.scan $key.flags $up)
        }
        if ($up) {
            $script:pending = $false
            if ($script:enabled -and (Get-AltForeground) -eq $script:origin) {
                $down = New-AltKeyInput 0x79 0x44 0 $false
                $release = New-AltKeyInput 0x79 0x44 0 $true
                $sent = Send-AltInput @($down, $release)
                if ($sent -ne 2) {
                    if ($sent -eq 1) { [void](Send-AltInput $release) }
                    Disable-AltFix
                }
            }
        }
        return $true
    }
    if ($script:enabled -and $leftAlt -and !$up -and !(Test-AltModifierHeld)) {
        $window = Get-AltForeground
        if (Test-ExcelWindow $window) {
            $script:origin = $window
            $script:bufferedAlt = New-AltKeyInput $key.vk $key.scan $key.flags $false
            $script:pending = $true
            return $true
        }
    }
    return $false
}

function Invoke-AltMouse ([int]$message, [ExcelAltFix.MouseEvent]$mouse) {
    $flags = $script:mouseFlags[$message]
    if (!$script:pending -or !$flags -or $mouse.extraInfo -eq $script:injectionTag) { return $false }
    return Send-AltCombination (New-AltMouseInput $mouse $flags)
}

# Dot-sourcing loads the functions for tests without connecting them to the desktop.
if ($MyInvocation.InvocationName -eq '.') { return }

$created = $false
$mutex = [Threading.Mutex]::new($true, 'Local\NativeExcelAltRibbonFix', [ref]$created)
if (!$created) { $mutex.Dispose(); return }
$script:keyboardHook = [IntPtr]::Zero
$script:mouseHook = [IntPtr]::Zero
try {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    try { [void][ExcelAltFix.Native]::SetProcessDpiAwarenessContext([IntPtr](-4)) }
    catch [EntryPointNotFoundException] { [void][ExcelAltFix.Native]::SetProcessDPIAware() }

    $keyboardProc = [ExcelAltFix.HookProc]{
        param($code, $message, $data)
        try {
            if ($code -ge 0) {
                $vk = [Runtime.InteropServices.Marshal]::ReadInt32($data)
                if ($script:pending -or $vk -eq 0xA4 -or $vk -eq 0x12) {
                    $key = [Runtime.InteropServices.Marshal]::PtrToStructure($data, [type][ExcelAltFix.KeyboardEvent])
                    if (Invoke-AltKeyboard $message.ToInt32() $key) { return [IntPtr]1 }
                }
            }
        }
        catch { Disable-AltFix }
        return [ExcelAltFix.Native]::CallNextHookEx($script:keyboardHook, $code, $message, $data)
    }
    $mouseProc = [ExcelAltFix.HookProc]{
        param($code, $message, $data)
        try {
            if ($code -ge 0 -and $script:pending -and $script:mouseFlags.ContainsKey($message.ToInt32())) {
                $mouse = [Runtime.InteropServices.Marshal]::PtrToStructure($data, [type][ExcelAltFix.MouseEvent])
                if (Invoke-AltMouse $message.ToInt32() $mouse) { return [IntPtr]1 }
            }
        }
        catch { Disable-AltFix }
        return [ExcelAltFix.Native]::CallNextHookEx($script:mouseHook, $code, $message, $data)
    }

    [Windows.Forms.Application]::SetUnhandledExceptionMode([Windows.Forms.UnhandledExceptionMode]::ThrowException)
    $context = [Windows.Forms.ApplicationContext]::new()
    $menu = [Windows.Forms.ContextMenuStrip]::new()
    $exitItem = $menu.Items.Add('Exit')
    $exitItem.add_Click({ $context.ExitThread() })
    $script:tray = [Windows.Forms.NotifyIcon]::new()
    $script:tray.Icon = [Drawing.SystemIcons]::Application
    $script:tray.Text = 'Excel Alt shortcut helper'
    $script:tray.ContextMenuStrip = $menu

    $stop = [Threading.EventWaitHandle]::new($false, 'ManualReset', "Local\ExcelAltFix.PowerShell.Stop.$PID")
    $ready = [Threading.EventWaitHandle]::new($false, 'ManualReset', "Local\ExcelAltFix.PowerShell.Ready.$PID")
    $timer = [Windows.Forms.Timer]::new()
    $timer.Interval = 200
    $timer.add_Tick({ if ($stop.WaitOne(0)) { $context.ExitThread() } })

    $module = [ExcelAltFix.Native]::GetModuleHandle([IntPtr]::Zero)
    $script:keyboardHook = [ExcelAltFix.Native]::SetWindowsHookEx(13, $keyboardProc, $module, 0)
    if ($script:keyboardHook -eq [IntPtr]::Zero) { throw 'Windows could not install the keyboard hook.' }
    $script:mouseHook = [ExcelAltFix.Native]::SetWindowsHookEx(14, $mouseProc, $module, 0)
    if ($script:mouseHook -eq [IntPtr]::Zero) { throw 'Windows could not install the mouse hook.' }
    $script:tray.Visible = $true
    $timer.Start()
    [void]$ready.Set()
    [Windows.Forms.Application]::Run($context)
}
finally {
    if ($script:keyboardHook -ne [IntPtr]::Zero) { [void][ExcelAltFix.Native]::UnhookWindowsHookEx($script:keyboardHook) }
    if ($script:mouseHook -ne [IntPtr]::Zero) { [void][ExcelAltFix.Native]::UnhookWindowsHookEx($script:mouseHook) }
    if ($script:forwardedAlt) { [void](Send-AltInput (New-AltKeyInput 0xA4 0x38 0 $true)) }
    if ($script:tray) { $script:tray.Visible = $false; $script:tray.Dispose() }
    if ($menu) { $menu.Dispose() }
    if ($timer) { $timer.Dispose() }
    if ($context) { $context.Dispose() }
    if ($ready) { $ready.Dispose() }
    if ($stop) { $stop.Dispose() }
    $mutex.Dispose()
    # The hooks keep unmanaged pointers to these delegates until UnhookWindowsHookEx.
    [GC]::KeepAlive($keyboardProc)
    [GC]::KeepAlive($mouseProc)
}
