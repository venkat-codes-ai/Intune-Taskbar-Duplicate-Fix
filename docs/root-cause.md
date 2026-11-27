# Root Cause - Why the Duplicate Taskbar Icon Appears

## Symptom

- Users see two icons for the same web app on the taskbar, for example `MyWebApp` and `MyWebApp (2)`.
- Both icons open the same website in Microsoft Edge "app mode" (`msedge.exe --app=https://...`).
- If the user unpins the second icon, it comes back after the next restart or sign-in.

## Setup that causes it

A common Intune setup for pinning an internal web app:

1. A **remediation / script** creates a Start Menu shortcut (`.lnk`) that runs
   `msedge.exe --app=https://yourcompany.example.com/`
2. A **taskbar layout policy** (Start/Taskbar layout XML) pins that Start Menu shortcut.

## What goes wrong

| Step | What happens |
|---|---|
| 1 | The taskbar policy pins the Start Menu shortcut. That shortcut has **no App ID** (AppUserModelID). |
| 2 | The user opens the app from the taskbar. Edge starts the web app and gives the running window its own App ID, for example `MSEdge.yourcompany.example.com_/`. |
| 3 | Windows groups the taskbar icon by App ID and updates the pinned icon to carry Edge's App ID. |
| 4 | At the next sign-in, Windows checks the layout policy: "is the Start Menu shortcut pinned?" It compares App IDs. The pinned icon has Edge's App ID, the Start Menu shortcut has none - **no match**. |
| 5 | Windows thinks the pin is missing and pins the shortcut again, creating `MyWebApp (2)`. |

In short: **Windows sees two different apps because one shortcut has an App ID and the other does not.**

## How it was found

1. Listed the pinned taskbar shortcuts - saw the original and a `(2)` copy created later.
2. Unpinned the copy and restarted - it came back at sign-in, so Windows (not the user) creates it.
3. Compared all shortcuts - same website, target and arguments.
4. Checked the taskbar policy - it asks for only one icon, so the policy is fine.
5. Checked the remediation logs - the scripts did not run when the copy appeared.
6. Compared the hidden shortcut properties (AppUserModelID) - **the pinned icon had Edge's App ID, the Start Menu shortcut had none.** Root cause.

## The fix

Write the same App ID into the Start Menu shortcut. Now the pinned icon and the
Start Menu shortcut match, Windows sees one app, and no second pin is created.

Nothing else changes: the website, target, arguments and icon stay the same.
