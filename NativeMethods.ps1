# Define the Win32 types in memory. All structures use the current process's pointer size.
if ('ExcelAltFix.Native' -as [type]) { return }

& {
    $assemblyName = [Reflection.AssemblyName]::new('ExcelAltFix.Interop')
    $assembly = [AppDomain]::CurrentDomain.DefineDynamicAssembly($assemblyName, 'Run')
    $module = $assembly.DefineDynamicModule($assemblyName.Name)

    function New-StructType($name, $fields, [switch]$Union) {
        $layout = if ($Union) { 'ExplicitLayout' } else { 'SequentialLayout' }
        $builder = $module.DefineType("ExcelAltFix.$name", "Public, Sealed, $layout", [ValueType])
        foreach ($field in $fields.GetEnumerator()) {
            $member = $builder.DefineField($field.Key, $field.Value, 'Public')
            if ($Union) { $member.SetOffset(0) }
        }
        $builder.CreateType()
    }

    $point = New-StructType Point ([ordered]@{ x = [int]; y = [int] })
    $null = New-StructType KeyboardEvent ([ordered]@{
        vk = [uint32]; scan = [uint32]; flags = [uint32]; time = [uint32]; extraInfo = [UIntPtr]
    })
    $null = New-StructType MouseEvent ([ordered]@{
        point = $point; mouseData = [uint32]; flags = [uint32]; time = [uint32]; extraInfo = [UIntPtr]
    })
    $keyboard = New-StructType KeyboardInput ([ordered]@{
        vk = [uint16]; scan = [uint16]; flags = [uint32]; time = [uint32]; extraInfo = [UIntPtr]
    })
    $mouse = New-StructType MouseInput ([ordered]@{
        x = [int]; y = [int]; mouseData = [uint32]; flags = [uint32]; time = [uint32]; extraInfo = [UIntPtr]
    })
    $union = New-StructType InputData ([ordered]@{ mouse = $mouse; keyboard = $keyboard }) -Union
    $inputType = New-StructType Input ([ordered]@{ type = [uint32]; data = $union })

    $delegate = $module.DefineType('ExcelAltFix.HookProc', 'Public, Sealed', [MulticastDelegate])
    $ctor = $delegate.DefineConstructor('Public, HideBySig, RTSpecialName', 'Standard', @([object], [IntPtr]))
    $ctor.SetImplementationFlags('Runtime, Managed')
    $invoke = $delegate.DefineMethod('Invoke', 'Public, Virtual, HideBySig, NewSlot', [IntPtr],
        @([int], [IntPtr], [IntPtr]))
    $invoke.SetImplementationFlags('Runtime, Managed')
    $hook = $delegate.CreateType()

    $native = $module.DefineType('ExcelAltFix.Native', 'Public, Abstract, Sealed')
    $import = [Runtime.InteropServices.DllImportAttribute]
    $importCtor = $import.GetConstructor(@([string]))
    $fields = [Reflection.FieldInfo[]]@($import.GetField('EntryPoint'), $import.GetField('CharSet'),
        $import.GetField('ExactSpelling'), $import.GetField('SetLastError'))
    function Add-NativeMethod($dll, $name, [type]$returns, [type[]]$parameters, $entry = $name, [switch]$LastError) {
        $method = $native.DefineMethod($name, 'Public, Static, PinvokeImpl', $returns, $parameters)
        $values = @($entry, [Runtime.InteropServices.CharSet]::Unicode, $true, $LastError.IsPresent)
        $method.SetCustomAttribute([Reflection.Emit.CustomAttributeBuilder]::new($importCtor, @($dll), $fields, $values))
        $method.SetImplementationFlags('PreserveSig')
    }

    $intRef = [int].MakeByRefType()
    Add-NativeMethod user32.dll SetWindowsHookEx ([IntPtr]) @([int], $hook, [IntPtr], [uint32]) SetWindowsHookExW -LastError
    Add-NativeMethod user32.dll UnhookWindowsHookEx ([bool]) @([IntPtr])
    Add-NativeMethod user32.dll CallNextHookEx ([IntPtr]) @([IntPtr], [int], [IntPtr], [IntPtr])
    Add-NativeMethod user32.dll SendInput ([uint32]) @([uint32], $inputType.MakeArrayType(), [int]) -LastError
    Add-NativeMethod user32.dll GetForegroundWindow ([IntPtr]) @()
    Add-NativeMethod user32.dll GetClassName ([int]) @([IntPtr], [Text.StringBuilder], [int]) GetClassNameW
    Add-NativeMethod user32.dll GetWindowThreadProcessId ([uint32]) @([IntPtr], [uint32].MakeByRefType())
    Add-NativeMethod user32.dll GetAsyncKeyState ([int16]) @([int])
    Add-NativeMethod user32.dll GetSystemMetrics ([int]) @([int])
    Add-NativeMethod user32.dll SetProcessDpiAwarenessContext ([bool]) @([IntPtr])
    Add-NativeMethod user32.dll SetProcessDPIAware ([bool]) @()
    Add-NativeMethod kernel32.dll GetModuleHandle ([IntPtr]) @([IntPtr]) GetModuleHandleW
    Add-NativeMethod kernel32.dll OpenProcess ([IntPtr]) @([uint32], [bool], [uint32]) -LastError
    Add-NativeMethod kernel32.dll CloseHandle ([bool]) @([IntPtr])
    Add-NativeMethod advapi32.dll OpenProcessToken ([bool]) @([IntPtr], [uint32], [IntPtr].MakeByRefType()) -LastError
    Add-NativeMethod advapi32.dll GetTokenInformation ([bool]) @([IntPtr], [int], $intRef, [int], $intRef) -LastError
    $null = $native.CreateType()
}
