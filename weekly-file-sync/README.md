# Weekly one-way folder sync

Copies **only the files that are missing** from a source folder into a
destination folder, on a schedule. Built for:

- **Source:** a synced Google Drive folder — `G:\My Drive\BNG 1 Area Files`
- **Destination:** a mapped server drive — `Y:\Test - June 2026`

## What it does

1. Indexes every file under the **source** (relative path + size).
2. Indexes every file under the **destination** (relative path + size).
3. Compares them. A file is "already there" when the **same relative path
   AND the same file size** exist at the destination.
4. Copies **only the missing files**, recreating the folder structure.
   Existing folders are reused — **no duplicate folders are created**.

### Safety guarantees

- The copy is **strictly one way**: source → destination.
- Nothing at the destination is ever **deleted or modified**.
- A file that exists **by name but with a different size** is, by default,
  **left untouched** and logged as a warning (so you can review it). It is
  *not* overwritten unless you pass `-OverwriteChanged`.
- Every run writes a timestamped log to the `logs\` folder.

## Files

| File | Purpose |
|------|---------|
| `Sync-Folders.ps1` | The sync script. |
| `Run-Sync.bat` | Double-click launcher (runs the script with default paths). |
| `logs\` | Created automatically; one log file per run. |

## How to run it

### Option A — double-click
Double-click **`Run-Sync.bat`**.

### Option B — PowerShell
Open PowerShell in this folder and run:

```powershell
# Use the built-in default paths
.\Sync-Folders.ps1

# Preview what WOULD be copied, without copying anything
.\Sync-Folders.ps1 -DryRun

# Pick the source & destination folders with pop-up dialogs
.\Sync-Folders.ps1 -Interactive

# Use custom paths
.\Sync-Folders.ps1 -Source "G:\My Drive\BNG 1 Area Files" -Destination "Y:\Test - June 2026"

# Also update files whose name matches but size changed
.\Sync-Folders.ps1 -OverwriteChanged
```

> **First run tip:** start with `-DryRun` to confirm it sees the right files
> and nothing unexpected gets copied.

### If PowerShell blocks the script
If you see an execution-policy error when running `.ps1` directly, either use
`Run-Sync.bat` (it already bypasses the policy) or run once:

```powershell
powershell -ExecutionPolicy Bypass -File .\Sync-Folders.ps1
```

## Run it automatically every week (Task Scheduler)

Run this **once** in an elevated PowerShell to register a weekly task
(Monday 7:00 AM — change to taste). Update the path if you place the folder
elsewhere.

```powershell
$script = "C:\Path\To\weekly-file-sync\Sync-Folders.ps1"

$action  = New-ScheduledTaskAction -Execute "powershell.exe" `
            -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$script`""
$trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Monday -At 7:00AM
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -RunOnlyIfNetworkAvailable

Register-ScheduledTask -TaskName "Weekly BNG Folder Sync" `
    -Action $action -Trigger $trigger -Settings $settings `
    -Description "One-way weekly copy of missing files from Google Drive to server" `
    -RunLevel Highest
```

**Important scheduling notes**

- `G:` and `Y:` are per-user mapped drives, so the task must run **as your
  logged-in user** while you're signed in (the settings above use
  `-StartWhenAvailable` and network-available so a missed run catches up).
- Make sure **Google Drive for desktop is running and finished syncing**
  before the copy runs, otherwise files may still be cloud-only placeholders.
- To remove the task later:
  `Unregister-ScheduledTask -TaskName "Weekly BNG Folder Sync"`

## Fallback: the built-in `robocopy` equivalent

If you'd rather use Windows' built-in tool instead of the script, this does a
similar additive one-way copy (it never deletes at the destination). Note it
compares by name/size/**timestamp** rather than name+size only, and its
exclusions mean it won't overwrite existing files:

```bat
robocopy "G:\My Drive\BNG 1 Area Files" "Y:\Test - June 2026" /E /XC /XN /XO /R:2 /W:5 /LOG+:"%USERPROFILE%\bng-sync.log" /TEE
```

- `/E` copy subfolders including empty ones (keeps structure)
- `/XC /XN /XO` don't overwrite changed/newer/older existing files (additive only)
- `/R:2 /W:5` retry twice, wait 5s (handles brief network drops)
- `/LOG+ /TEE` append to a log and show progress

The PowerShell script is preferred because it matches your exact
"index → compare by name **and** size → copy missing only" rule and gives you
the `-DryRun`, `-Interactive`, and `-OverwriteChanged` controls.
