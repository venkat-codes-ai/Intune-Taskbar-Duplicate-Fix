<#
.SYNOPSIS
    Intune DETECTION script - checks that a Start Menu shortcut has the correct App ID.

.DESCRIPTION
    Read-only. It never changes anything.

    Exit codes (read by Intune):
      0 = OK (App ID is correct, or there is nothing to check)
      1 = App ID missing or wrong -> Intune runs the remediation script

    Fail-safe: if the check itself hits an error, the script exits 0,
    so nothing is changed when we are not sure.

.NOTES
    Run as      : SYSTEM (Intune default), 64-bit PowerShell
    PowerShell  : Windows PowerShell 5.1
    Author      : Venkat Sai Pusuluri
#>

# ======================= SETTINGS (edit these) =======================

# The App ID Edge puts on the pinned web-app icon.
# Find it on an affected PC with TaskbarAppIdFix.ps1 -Action List (look at the taskbar pinned icon).
$AppUserModelId = 'MSEdge.yourcompany.example.com_/'

# The Start Menu shortcut that your taskbar policy pins
$ShortcutPath   = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\MyWebApp.lnk'

# ======================================================================

# ---------- C# helper to READ the App ID from a .lnk file ----------
$Code = @'
using System;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;

public static class ShortcutAppIdReader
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
            ((IPersistFile)link).Load(path, 0);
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
}
'@

try {
    # If the shortcut does not exist yet, there is nothing for this fix to do.
    # (Another script or policy is responsible for creating it.)
    if (-not (Test-Path -LiteralPath $ShortcutPath -PathType Leaf)) {
        Write-Output "OK: $ShortcutPath not found, skipping."
        exit 0
    }

    if (-not ('ShortcutAppIdReader' -as [type])) { Add-Type -TypeDefinition $Code }

    $CurrentAppId = [ShortcutAppIdReader]::Get($ShortcutPath)

    if ($CurrentAppId -eq $AppUserModelId) {
        Write-Output "OK: AppUserModelID is '$CurrentAppId'."
        exit 0
    }

    Write-Output "Needs fix: AppUserModelID is '$CurrentAppId', expected '$AppUserModelId'."
    exit 1
}
catch {
    # Fail-safe: do not trigger remediation if we could not check properly
    Write-Output "OK (check skipped, error: $($_.Exception.Message))"
    exit 0
}
