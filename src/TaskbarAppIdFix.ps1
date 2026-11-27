<#
.SYNOPSIS
    All-in-one tool to find and fix duplicate Edge web-app icons on the Windows taskbar.

.DESCRIPTION
    One script, four actions:

      List     - Show taskbar / Start Menu / Desktop shortcuts and their hidden App ID
                 (AppUserModelID). Read-only. Use this first to find the App ID.
      Check    - Check if one shortcut has the expected App ID. Read-only.
      Fix      - Back up the shortcut, write the App ID, verify, and roll back on failure.
      Restore  - Put the original (backed-up) shortcut back.

    For Intune, use the two scripts in the \intune folder instead
    (Intune needs a separate detection and remediation file).

.PARAMETER Action
    List, Check, Fix or Restore.

.PARAMETER AppId
    The App ID to write / check. Example: MSEdge.yourcompany.example.com_/
    Get it from the pinned taskbar icon with -Action List.

.PARAMETER ShortcutPath
    Full path of the Start Menu shortcut that the taskbar policy pins.

.PARAMETER Filter
    (List only) Show only shortcuts whose name contains this text.

.EXAMPLE
    # 1. Find the App ID (normal PowerShell window, as the user)
    .\TaskbarAppIdFix.ps1 -Action List -Filter MyWebApp

.EXAMPLE
    # 2. Check the Start Menu shortcut
    .\TaskbarAppIdFix.ps1 -Action Check -AppId 'MSEdge.yourcompany.example.com_/' `
        -ShortcutPath 'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\MyWebApp.lnk'

.EXAMPLE
    # 3. Fix it (elevated PowerShell window)
    .\TaskbarAppIdFix.ps1 -Action Fix -AppId 'MSEdge.yourcompany.example.com_/' `
        -ShortcutPath 'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\MyWebApp.lnk'

.EXAMPLE
    # 4. Undo
    .\TaskbarAppIdFix.ps1 -Action Restore `
        -ShortcutPath 'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\MyWebApp.lnk'

.NOTES
    PowerShell : Windows PowerShell 5.1
    Rights     : List/Check = normal user. Fix/Restore on an all-users Start Menu shortcut = Administrator.
    Author     : Venkat Sai Pusuluri
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('List', 'Check', 'Fix', 'Restore')]
    [string]$Action,

    [string]$AppId = '',

    [string]$ShortcutPath = '',

    [string]$Filter = ''
)

# ---------- Where backups and the log are kept ----------
$WorkFolder   = Join-Path $env:ProgramData 'ShortcutAppIdFix'
$BackupFolder = Join-Path $WorkFolder 'Backup'
$LogFile      = Join-Path $WorkFolder 'TaskbarAppIdFix.log'

# ---------- Logging helper: writes to screen AND to the log file ----------
function Write-Log {
    param([string]$Message, [string]$Color = 'Gray')
    Write-Host $Message -ForegroundColor $Color
    try {
        if (-not (Test-Path $WorkFolder)) { New-Item -Path $WorkFolder -ItemType Directory -Force | Out-Null }
        Add-Content -Path $LogFile -Value ("{0}  [{1}] {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Action, $Message)
    }
    catch { }   # logging must never stop the script (normal users cannot write to ProgramData sometimes)
}

# ---------- Helper: backup file name for a shortcut ----------
function Get-BackupPath {
    param([string]$Path)
    Join-Path $BackupFolder ((Split-Path $Path -Leaf) -replace '\.lnk$', '_before_AppId.lnk')
}

# ---------- Helper: check that a parameter was given ----------
function Assert-Param {
    param([string]$Value, [string]$Name)
    if (-not $Value) {
        Write-Log "-$Name is required for -Action $Action." 'Red'
        exit 1
    }
}

# ---------- C# helper: READ and WRITE the App ID on a .lnk file ----------
# PowerShell has no built-in command for this, so we call the Windows Shell
# IPropertyStore COM interface and the PKEY_AppUserModel_ID property.
$Code = @'
using System;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;

public static class TaskbarAppId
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
            finally { PropVariantClear(ref value); }

            file.Save(path, true);
        }
        finally { Marshal.ReleaseComObject(link); }
    }
}
'@

# Load the C# class once per PowerShell session
if (-not ('TaskbarAppId' -as [type])) { Add-Type -TypeDefinition $Code }

# WScript.Shell reads the normal shortcut details (target, arguments, icon)
$Shell = New-Object -ComObject WScript.Shell

# =============================== ACTIONS ===============================

switch ($Action) {

    # ---------------- LIST ----------------
    'List' {
        $Folders = @(
            @{ Name = 'Taskbar (pinned)';       Path = "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar" },
            @{ Name = 'Start Menu (all users)'; Path = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs" },
            @{ Name = 'Start Menu (user)';      Path = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs" },
            @{ Name = 'Desktop (public)';       Path = "$env:PUBLIC\Desktop" },
            @{ Name = 'Desktop (user)';         Path = [Environment]::GetFolderPath('Desktop') }
        )

        $Results = foreach ($Folder in $Folders) {
            if (-not (Test-Path -LiteralPath $Folder.Path)) { continue }
            Get-ChildItem -LiteralPath $Folder.Path -Filter *.lnk -Recurse -File -ErrorAction SilentlyContinue |
                Where-Object { -not $Filter -or $_.Name -like "*$Filter*" } |
                ForEach-Object {
                    $Lnk = $Shell.CreateShortcut($_.FullName)
                    try   { $Id = [TaskbarAppId]::Get($_.FullName) }
                    catch { $Id = "ERROR: $($_.Exception.Message)" }
                    [PSCustomObject]@{
                        Location  = $Folder.Name
                        Shortcut  = $_.Name
                        AppId     = $(if ($Id) { $Id } else { '(none)' })
                        Created   = $_.CreationTime.ToString('yyyy-MM-dd HH:mm')
                        Target    = $Lnk.TargetPath
                        Arguments = $Lnk.Arguments
                        FullPath  = $_.FullName
                    }
                }
        }

        if (-not $Results) { Write-Host 'No shortcuts found.' -ForegroundColor Yellow; exit 0 }

        $Results | Format-Table Location, Shortcut, AppId, Created -AutoSize -Wrap
        Write-Host 'Tip: copy the AppId of the "Taskbar (pinned)" web-app icon and use it with -Action Fix.' -ForegroundColor Cyan
        Write-Host '     A Start Menu shortcut for the same app showing (none) = duplicate icon cause.' -ForegroundColor Cyan
        exit 0
    }

    # ---------------- CHECK ----------------
    'Check' {
        Assert-Param $AppId 'AppId'
        Assert-Param $ShortcutPath 'ShortcutPath'

        if (-not (Test-Path -LiteralPath $ShortcutPath -PathType Leaf)) {
            Write-Log "Shortcut not found: $ShortcutPath" 'Yellow'
            exit 0
        }
        $Current = [TaskbarAppId]::Get($ShortcutPath)
        if ($Current -eq $AppId) {
            Write-Log "OK: App ID is '$Current'." 'Green'
            exit 0
        }
        Write-Log "NEEDS FIX: App ID is '$Current', expected '$AppId'." 'Yellow'
        exit 1
    }

    # ---------------- FIX ----------------
    'Fix' {
        Assert-Param $AppId 'AppId'
        Assert-Param $ShortcutPath 'ShortcutPath'

        if (-not (Test-Path -LiteralPath $ShortcutPath -PathType Leaf)) {
            Write-Log "Shortcut not found: $ShortcutPath. Nothing to do." 'Yellow'
            exit 0
        }

        $BackupFile = Get-BackupPath $ShortcutPath
        try {
            # Already correct?
            $Before = [TaskbarAppId]::Get($ShortcutPath)
            if ($Before -eq $AppId) {
                Write-Log "Already fixed: App ID is '$Before'." 'Green'
                exit 0
            }

            # Backup (keep the very first original only)
            if (-not (Test-Path $BackupFolder)) { New-Item -Path $BackupFolder -ItemType Directory -Force | Out-Null }
            if (-not (Test-Path -LiteralPath $BackupFile)) {
                Copy-Item -LiteralPath $ShortcutPath -Destination $BackupFile -Force -ErrorAction Stop
                Write-Log "Backup created: $BackupFile"
            }

            # Snapshot of target/arguments/icon to prove nothing else changes
            $L1 = $Shell.CreateShortcut($ShortcutPath)
            $Snap1 = "$($L1.TargetPath)|$($L1.Arguments)|$($L1.IconLocation)"

            # Write the App ID
            [TaskbarAppId]::Set($ShortcutPath, $AppId)

            # Verify
            $After = [TaskbarAppId]::Get($ShortcutPath)
            $L2 = $Shell.CreateShortcut($ShortcutPath)
            $Snap2 = "$($L2.TargetPath)|$($L2.Arguments)|$($L2.IconLocation)"
            if ($After -ne $AppId) { throw "Verify failed: App ID is '$After'." }
            if ($Snap1 -ne $Snap2) { throw 'Verify failed: target/arguments/icon changed.' }

            Write-Log "SUCCESS: App ID set to '$After'. Now unpin the '(2)' icon once and restart." 'Green'
            exit 0
        }
        catch {
            Write-Log "FAILED: $($_.Exception.Message)" 'Red'
            if (Test-Path -LiteralPath $BackupFile) {
                Copy-Item -LiteralPath $BackupFile -Destination $ShortcutPath -Force
                Write-Log 'Original shortcut restored from backup.' 'Yellow'
            }
            exit 1
        }
    }

    # ---------------- RESTORE ----------------
    'Restore' {
        Assert-Param $ShortcutPath 'ShortcutPath'
        $BackupFile = Get-BackupPath $ShortcutPath
        if (-not (Test-Path -LiteralPath $BackupFile)) {
            Write-Log "No backup found at $BackupFile" 'Red'
            exit 1
        }
        Copy-Item -LiteralPath $BackupFile -Destination $ShortcutPath -Force
        Write-Log "RESTORED: $ShortcutPath from $BackupFile" 'Green'
        Write-Log 'Remember to unassign the Intune remediation first, or it will add the App ID again.' 'Yellow'
        exit 0
    }
}
