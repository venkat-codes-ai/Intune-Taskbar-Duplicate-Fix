<div align="center">

# 📌 Intune Taskbar Duplicate Fix

**Stop Windows from pinning a second copy of an Edge web app to the taskbar on Intune-managed devices.**

![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE?logo=powershell&logoColor=white)
![Windows](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6?logo=windows&logoColor=white)
![Intune](https://img.shields.io/badge/Microsoft%20Intune-Remediations-0078D4?logo=microsoft&logoColor=white)
![Edge](https://img.shields.io/badge/Microsoft%20Edge-App%20Mode-0C59A4?logo=microsoftedge&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-green)

</div>

---

## 📖 Contents

- [The Problem](#-the-problem)
- [Root Cause](#-root-cause)
- [The Fix](#-the-fix)
- [Repository Layout](#-repository-layout)
- [Quick Start](#-quick-start)
- [Deploy with Intune](#-deploy-with-intune)
- [Safety](#-safety)
- [Results](#-results)
- [Skills Demonstrated](#-skills-demonstrated)

---

## ❗ The Problem

An internal web app is pinned to the taskbar through Intune: a script creates a Start Menu shortcut that opens the site in **Edge app mode**, and a **taskbar layout policy** pins it.

After users open the app, a second icon appears, and it **comes back after every restart**, even when users unpin it.

| Before | After |
|---|---|
| `MyWebApp` + `MyWebApp (2)` on the taskbar | `MyWebApp` only |
| Second icon returns at every sign-in | Stays fixed after restarts and daily Intune runs |
| Users raise tickets | No user action after a one-time unpin |

---

## 🔍 Root Cause

Windows groups and matches taskbar icons by a hidden property called the **App ID** (`AppUserModelID`).

```mermaid
sequenceDiagram
    participant P as Taskbar Policy
    participant S as Start Menu Shortcut<br/>(no App ID)
    participant T as Pinned Taskbar Icon
    participant E as Microsoft Edge
    participant W as Windows (next sign-in)

    P->>T: Pin the Start Menu shortcut
    Note over T: User opens the app
    E->>T: Stamps Edge App ID<br/>MSEdge.yourcompany.example.com_/
    W->>S: Is this shortcut pinned?
    W->>T: Compare App IDs
    Note over W: (none) ≠ MSEdge... → "not pinned"
    W->>T: Pins it again → MyWebApp (2) ❌
```

**In short:** one shortcut has an App ID and the other does not, so Windows thinks they are two different apps.

➡️ Full investigation, step by step: [docs/root-cause.md](docs/root-cause.md)

---

## ✅ The Fix

Write the **same App ID** into the Start Menu shortcut. Both now match, so Windows sees one app.

```mermaid
flowchart LR
    A[Start Menu shortcut<br/>App ID: none] -->|TaskbarAppIdFix| B[Start Menu shortcut<br/>App ID: MSEdge...]
    B --> C{Windows compares<br/>at sign-in}
    C -->|Match| D[One icon ✅]
```

The website, target, arguments and icon are **not changed**.

---

## 📁 Repository Layout

```
Intune-Taskbar-Duplicate-Fix/
├── src/
│   └── TaskbarAppIdFix.ps1      # All-in-one tool: List | Check | Fix | Restore
├── intune/
│   ├── Detection.ps1            # Intune detection script (read-only, fail-safe)
│   └── Remediation.ps1          # Intune remediation (backup → write → verify → rollback)
├── docs/
│   ├── root-cause.md            # How the cause was found
│   └── deployment-guide.md      # Pilot, rollout and rollback in Intune
├── LICENSE
└── README.md
```

| Folder | Use it when |
|---|---|
| `src/` | You are working on **one PC** - investigating, testing, or fixing by hand |
| `intune/` | You are fixing **many devices** through Intune Remediations |

---

## 🚀 Quick Start

```powershell
# Allow scripts in this window only
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass

# 1. LIST - find the App ID Edge put on the pinned icon (normal window)
.\src\TaskbarAppIdFix.ps1 -Action List -Filter MyWebApp

# 2. CHECK - does the Start Menu shortcut have it?
.\src\TaskbarAppIdFix.ps1 -Action Check `
    -AppId 'MSEdge.yourcompany.example.com_/' `
    -ShortcutPath 'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\MyWebApp.lnk'

# 3. FIX - write it (elevated window)
.\src\TaskbarAppIdFix.ps1 -Action Fix `
    -AppId 'MSEdge.yourcompany.example.com_/' `
    -ShortcutPath 'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\MyWebApp.lnk'

# 4. Unpin the "(2)" icon once and restart - it will not come back

# Undo at any time
.\src\TaskbarAppIdFix.ps1 -Action Restore `
    -ShortcutPath 'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\MyWebApp.lnk'
```

---

## ☁️ Deploy with Intune

1. Set `$AppUserModelId` and `$ShortcutPath` at the top of both scripts in `intune/`
2. **Devices → Scripts and remediations → Remediations → Create**
3. Upload `Detection.ps1` and `Remediation.ps1`
4. Run as SYSTEM · 64-bit PowerShell · Daily
5. Assign to a **pilot group of 3-5 devices** first, then roll out in stages

➡️ Full guide: [docs/deployment-guide.md](docs/deployment-guide.md)

---

## 🛡️ Safety

| Protection | How |
|---|---|
| Small change | Touches **one shortcut only**. Desktop shortcuts, taskbar pins, other scripts and policies are left alone |
| Backup | Original shortcut is saved before the first change |
| Verify | Reads the App ID back and confirms target / arguments / icon are unchanged |
| Rollback | Any failure → original shortcut restored automatically |
| Fail-safe detection | If the check itself errors, detection exits 0 so nothing is changed |
| Logging | Every action logged under `C:\ProgramData\ShortcutAppIdFix\` |

---

## 📊 Results

- Duplicate icon **did not return** after multiple restarts
- Fix **survived the daily run** of the existing shortcut-creation script
- **No change** to the existing taskbar policy or shortcut script was needed
- Rollout planned as **pilot → staged rollout** with a documented rollback

---

## 🧠 Skills Demonstrated

`Root Cause Analysis` · `Windows Shell Internals (AppUserModelID)` · `PowerShell` · `C# / COM Interop` · `Microsoft Intune Remediations` · `Microsoft Edge` · `Change Management (pilot, backup, rollback)` · `Technical Documentation`

---

<div align="center">

**Venkat Sai Pusuluri** · Systems Engineer · [LinkedIn](https://www.linkedin.com/in/venkat-pusuluri-5509101a5)

MIT License

</div>
