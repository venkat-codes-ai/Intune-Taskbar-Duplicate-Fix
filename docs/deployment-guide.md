# Deploying the Fix with Microsoft Intune

## Rules

- **Do not edit** your existing shortcut script or taskbar policy. Create a new, separate remediation.
- **Pilot first** on 3 to 5 affected devices.
- **Order matters:** apply the fix first, then remove the second icon. If the icon is removed before the fix, it comes back.

## Step 1 - Find the App ID

On an affected PC, open a normal PowerShell window (as the user) and run:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\src\TaskbarAppIdFix.ps1 -Action List -Filter MyWebApp
```

Copy the `AppId` shown for the **Taskbar (pinned)** icon, for example `MSEdge.yourcompany.example.com_/`.

## Step 2 - Edit the settings

In **both** `Detection.ps1` and `Remediation.ps1`:

| Setting | Value |
|---|---|
| `$AppUserModelId` | The App ID from Step 1 |
| `$ShortcutPath` | Full path of the Start Menu shortcut your taskbar policy pins |

## Step 3 - Create a pilot group

1. **Intune admin center** > **Groups** > **New group**
2. Type: **Security**, Membership: **Assigned**
3. Add 3 to 5 affected devices

## Step 4 - Create the remediation

1. **Devices** > **Scripts and remediations** > **Remediations** > **Create**
2. Detection script: `Detection.ps1`
3. Remediation script: `Remediation.ps1`
4. Run this script using the logged-on credentials: **No**
5. Enforce script signature check: **No**
6. Run script in 64-bit PowerShell: **Yes**
7. Assign to the pilot group, schedule **Daily**

To run it right away on one device: **Devices** > **All devices** > device > **...** > **Run remediation**.

## Step 5 - Check results

Open the remediation > **Device status** (results can take 15-60 minutes).

| Output | Meaning |
|---|---|
| `SUCCESS: ...` | Fixed. Continue to Step 6 for that device. |
| `OK: ...` / Without issues | App ID was already correct. |
| `FAILED: ...` | Investigate. The original shortcut has already been restored. |

## Step 6 - Remove the second icon (once per user)

After the device shows fixed: right-click the `(2)` icon > **Unpin from taskbar** > restart.
Check after restart, after the next daily run, and after one more restart - there should be only one icon.

## Step 7 - Roll out in stages

If the pilot passes for about 2 days, add more devices in stages (for example 10, 25, then the rest).

## Rollback

1. Remove the group assignment from the remediation first (otherwise it re-applies).
2. Restore the original shortcut on a device (admin PowerShell):

```powershell
Copy-Item "C:\ProgramData\ShortcutAppIdFix\Backup\MyWebApp_before_AppId.lnk" `
          "C:\ProgramData\Microsoft\Windows\Start Menu\Programs\MyWebApp.lnk" -Force
```

## Known notes

| Note | Handling |
|---|---|
| If another script deletes and recreates the shortcut, the new one has no App ID | The daily remediation adds it back. One extra icon may appear in between. |
| The App ID matches the default Edge profile | Users opening the app from another Edge profile may get a different App ID. The pilot will show this. |
| Existing duplicate icons are not removed automatically | Users unpin them once, after the fix. |
