<#
.SYNOPSIS
    Intune REMEDIATION script - adds the Edge App ID to a Start Menu shortcut
    so Windows stops pinning a duplicate taskbar icon.

.DESCRIPTION
    What it does:
      1. Checks the shortcut exists
      2. If the App ID is already correct, does nothing
      3. Makes a backup copy of the shortcut (only the first time)
      4. Writes the App ID into the shortcut
      5. Reads it back to verify
      6. If anything fails, puts the backup back

    What it does NOT change:
      - The shortcut's target, arguments, website or icon
      - Desktop shortcuts, taskbar pins, or any other script / policy

    Exit codes:
      0 = SUCCESS or already fixed
      1 = FAILED (original shortcut has been restored)

    Log: C:\ProgramData\ShortcutAppIdFix\Remediation.log

.NOTES
    Run as      : SYSTEM (Intune default), 64-bit PowerShell
    PowerShell  : Windows PowerShell 5.1
    Manual run  : powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Remediation.ps1
                  (from an elevated / Run as Administrator window)
    Author      : Venkat Sai Pusuluri
#>

$ErrorActionPreference = 'Stop'   # turn every error into a catchable error

# ======================= SETTINGS (edit these) =======================

# Must be the SAME value as in Detection.ps1
$AppUserModelId = 'MSEdge.yourcompany.example.com_/'

# The Start Menu shortcut that your taskbar policy pins
$ShortcutPath   = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\MyWebApp.lnk'

# Where backups and the log are kept
$WorkFolder     = Join-Path $env:ProgramData 'ShortcutAppIdFix'

# ======================================================================

$BackupFolder = Join-Path $WorkFolder 'Backup'
$LogFile      = Join-Path $WorkFolder 'Remediation.log'
$BackupFile   = Join-Path $BackupFolder ((Split-Path $ShortcutPath -Leaf) -replace '\.lnk$', '_before_AppId.lnk')

# ---------- Logging helper ----------
function Write-Log {
    param([string]$Message)
    if (-not (Test-Path $WorkFolder)) { New-Item -Path $WorkFolder -ItemType Directory -Force | Out-Null }
    Add-Content -Path $LogFile -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message)
}

# ---------- C# helper to READ and WRITE the App ID on a .lnk file ----------
$Code = @'
using System;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;

public static class ShortcutAppIdWriter
{
    [StructLayout(LayoutKind.Sequential)]
    public struct PROPERTYKEY { public Guid fmtid; public uint pid; }

    [StructLayout(LayoutKind.Explicit)]
    public struct PROPVARIANT
    {
        [FieldOffset(0)]  public ushort vt;
        [FieldOffset(8)]  public IntPtr pointerValue;
        [FieldOffset(16)] public IntPtr reserved;
    }

    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"),
     InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IPropertyStore
    {
        [PreserveSig] int GetCount(out uint count);
        [PreserveSig] int GetAt(uint index, out PROPERTYKEY key);
        [PreserveSig] int GetValue(ref PROPERTYKEY key, out PROPVARIANT value);
        [PreserveSig] int SetValue(ref PROPERTYKEY key, ref PROPVARIANT value);
        [PreserveSig] int Commit();
    }

    [ComImport, Guid("00021401-0000-0000-C000-000000000046")]
    internal class CShellLink { }

    [DllImport("ole32.dll")]
    private static extern int PropVariantClear(ref PROPVARIANT value);

    private const ushort VT_LPWSTR = 31;
    private const int STGM_READ = 0;
    private const int STGM_READWRITE = 2;

    // PKEY_AppUserModel_ID = {9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3}, 5
    private static PROPERTYKEY AppIdKey()
    {
        PROPERTYKEY key;
        key.fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");
        key.pid = 5;
        return key;
    }

    public static string Get(string path)
    {
        object link = new CShellLink();
        try
        {
            ((IPersistFile)link).Load(path, STGM_READ);
            IPropertyStore store = (IPropertyStore)link;
            PROPERTYKEY key = AppIdKey();
            PROPVARIANT value;
            Marshal.ThrowExceptionForHR(store.GetValue(ref key, out value));
            try
            {
                if (value.vt == VT_LPWSTR && value.pointerValue != IntPtr.Zero)
                    return Marshal.PtrToStringUni(value.pointerValue);
                return string.Empty;
            }
            finally { PropVariantClear(ref value); }
        }
        finally { Marshal.ReleaseComObject(link); }
    }

    public static void Set(string path, string appId)
    {
        object link = new CShellLink();
        try
        {
            IPersistFile file = (IPersistFile)link;
            file.Load(path, STGM_READWRITE);
            IPropertyStore store = (IPropertyStore)link;
            PROPERTYKEY key = AppIdKey();

            PROPVARIANT value = new PROPVARIANT();
            value.vt = VT_LPWSTR;
            value.pointerValue = Marshal.StringToCoTaskMemUni(appId);
            try
            {
                Marshal.ThrowExceptionForHR(store.SetValue(ref key, ref value));
                Marshal.ThrowExceptionForHR(store.Commit());
            }
            finally { PropVariantClear(ref value); }   // frees the string memory

            file.Save(path, true);   // write the change back to the .lnk file
        }
        finally { Marshal.ReleaseComObject(link); }
    }
}
'@

Write-Log "===== Remediation started on $env:COMPUTERNAME ====="

try {
    # ---------- Step 1: shortcut must exist ----------
    if (-not (Test-Path -LiteralPath $ShortcutPath -PathType Leaf)) {
        Write-Log "Shortcut not found: $ShortcutPath. Nothing to do."
        Write-Output "Already fixed: shortcut not found, nothing to do."
        exit 0
    }

    if (-not ('ShortcutAppIdWriter' -as [type])) { Add-Type -TypeDefinition $Code }

    # ---------- Step 2: already correct? ----------
    $Before = [ShortcutAppIdWriter]::Get($ShortcutPath)
    Write-Log "Current App ID: '$Before'"
    if ($Before -eq $AppUserModelId) {
        Write-Log "App ID already correct. No change."
        Write-Output "Already fixed: AppUserModelID is '$Before'."
        exit 0
    }

    # ---------- Step 3: backup (keep the very first original only) ----------
    if (-not (Test-Path $BackupFolder)) { New-Item -Path $BackupFolder -ItemType Directory -Force | Out-Null }
    if (-not (Test-Path -LiteralPath $BackupFile)) {
        Copy-Item -LiteralPath $ShortcutPath -Destination $BackupFile -Force
        Write-Log "Backup created: $BackupFile"
    }
    else {
        Write-Log "Backup already exists, keeping original: $BackupFile"
    }

    # Save target/arguments/icon so we can prove they did not change
    $Shell     = New-Object -ComObject WScript.Shell
    $LnkBefore = $Shell.CreateShortcut($ShortcutPath)
    $Snapshot  = "$($LnkBefore.TargetPath)|$($LnkBefore.Arguments)|$($LnkBefore.IconLocation)"

    # ---------- Step 4: write the App ID ----------
    [ShortcutAppIdWriter]::Set($ShortcutPath, $AppUserModelId)
    Write-Log "App ID written."

    # ---------- Step 5: verify ----------
    $After     = [ShortcutAppIdWriter]::Get($ShortcutPath)
    $LnkAfter  = $Shell.CreateShortcut($ShortcutPath)
    $Snapshot2 = "$($LnkAfter.TargetPath)|$($LnkAfter.Arguments)|$($LnkAfter.IconLocation)"

    if ($After -ne $AppUserModelId) { throw "Verify failed: App ID is '$After' after write." }
    if ($Snapshot -ne $Snapshot2)   { throw "Verify failed: target/arguments/icon changed." }

    Write-Log "SUCCESS - App ID is '$After'. Target, arguments and icon unchanged."
    Write-Output "SUCCESS: AppUserModelID set to '$After'."
    exit 0
}
catch {
    # ---------- Step 6: roll back on any error ----------
    $ErrorText = $_.Exception.Message
    Write-Log "ERROR - $ErrorText"
    if (Test-Path -LiteralPath $BackupFile) {
        try {
            Copy-Item -LiteralPath $BackupFile -Destination $ShortcutPath -Force
            Write-Log "Original shortcut restored from backup."
        }
        catch {
            Write-Log "Restore FAILED - $($_.Exception.Message)"
        }
    }
    Write-Output "FAILED: $ErrorText (original shortcut restored)"
    exit 1
}
