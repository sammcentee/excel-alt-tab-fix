# Excel Alt+Tab fix

Excel can ignore the first Alt tap after you use Alt+Tab to return to it.
This helper makes **one left-Alt tap** show the ribbon KeyTips (shortcut letters) again.

It sends F10 when you tap left Alt by itself in Excel. Alt combinations pass through.
You can also press [F10 directly](https://support.microsoft.com/en-us/accessibility/excel/keyboard-shortcuts-in-excel) without this helper.

## Install

1. [Download the ZIP](https://github.com/sammcentee/excel-alt-tab-fix/archive/refs/heads/main.zip) and extract it.
2. In File Explorer, open the folder that contains `Install.ps1`.
3. Press **Alt+D**, type `powershell`, then press **Enter**.
4. Run one of the two commands below.

**PowerShell only.** Choose this option to run the fix with Windows PowerShell 5.1. All helper code for this option is PowerShell. It uses the Windows APIs directly and needs no C# compiler or separate helper executable.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -Mode PowerShell
```

**Compiled helper (default).** Choose this option on x64 Windows to build the helper with the .NET Framework C# compiler.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1
```

Both options install for the current user in `%USERPROFILE%\.local\share\ExcelAltFix`. The installer starts the helper and adds one Startup shortcut. Neither option requires administrator rights or an Office add-in.

To switch options or update the helper, extract the latest ZIP and run the command for the option you want.

## Use

Return to Excel with Alt+Tab, then tap left Alt. Tap it again to hide the KeyTips.
The helper runs in the background. It does not record, save, or transmit keystrokes.

## Stop or remove

For a temporary stop, right-click the helper's icon in the notification area and select **Exit**.
It starts again at your next sign-in.

To stop it and remove the Startup shortcut, run this command in PowerShell:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.local\share\ExcelAltFix\Disable.ps1"
```

The files stay in the install folder. To enable the same option again, run its install command from that folder. To switch options, use the extracted ZIP.
For full removal, delete the install folder after you run `Disable.ps1`.

## Compatibility and limits

- Both options require desktop Excel on Windows. The PowerShell option requires Windows PowerShell 5.1 in Full Language mode.
- Tests of the PowerShell option used 32-bit and 64-bit PowerShell on one x64 Windows PC. They covered simulated input, startup, mode changes, and shutdown. The tests did not use live Excel, 32-bit Windows, or Windows on Arm.
- The compiled option requires x64 Windows and the 64-bit .NET Framework 4.x compiler. Tests of that helper used Windows 11 Home 25H2 and Microsoft 365 Excel x64.
- Only normal Excel main windows receive the fix. It excludes Excel dialogs, Excel that runs as administrator, and other apps.
- Right Alt and AltGr keep their normal behavior.
- Physical keyboard use in Excel remains untested. This includes Alt+mouse and Alt+Shift+Tab. Remote Desktop also remains untested.
- Company policies or security software can block the scripts or helper. `-ExecutionPolicy Bypass` does not override Group Policy.

If the tooltip shows `Excel Alt helper disabled after input failure`, run the install command for your chosen option again.
For other problems, [open an issue](https://github.com/sammcentee/excel-alt-tab-fix/issues) with your Windows version, Excel version, and steps to reproduce.

## Why it happens and how the fix works

Alt has two roles: Windows uses Alt+Tab to change windows, while Excel uses an Alt tap to show ribbon KeyTips.
After Alt+Tab, Excel can ignore the next Alt tap even though the worksheet already has keyboard focus.
[Other users report the same behavior](https://learn.microsoft.com/en-us/answers/questions/4879388/excel-ignoring-first-keypress-of-alt-after-task-sw).
This appears to be an input-state problem after a focus change. The exact internal cause is unconfirmed.

The helper uses [F10, Excel's alternative key for ribbon access](https://support.microsoft.com/en-us/accessibility/excel/keyboard-shortcuts-in-excel), to avoid the problem.
It briefly holds the left-Alt press until it knows whether you tapped it alone or pressed another key.
A tap sends F10 to Excel. A combination forwards Alt and the other key, so shortcuts such as Alt+Tab still work.
This applies only while a normal Excel main window is active.

## License

[MIT](LICENSE). This project is not affiliated with Microsoft.
