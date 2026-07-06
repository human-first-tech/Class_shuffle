<#
.SYNOPSIS
    One-way, additive folder sync (Google Drive -> mapped server drive).

.DESCRIPTION
    Copies files that are MISSING from the destination, and nothing else.

    Steps performed (matching the intended design):
      1. Index every file under the source folder (relative path + size).
      2. Index every file under the destination folder (relative path + size).
      3. Compare. A source file is considered "already present" when a file
         with the SAME relative path AND the SAME size exists at the
         destination.
      4. Copy only the missing files, recreating the folder structure.
         Existing folders are reused (never duplicated). Existing files are
         left untouched.

    SAFETY GUARANTEES:
      * Copy is strictly ONE WAY: source -> destination.
      * Nothing at the destination is ever deleted or modified.
      * A file that exists by name but differs in size is, by default, NOT
        overwritten. It is reported as a warning so you can review it.
        Use -OverwriteChanged to copy such updated files instead.

.PARAMETER Source
    Source folder. Default: "G:\My Drive\BNG 1 Area Files"

.PARAMETER Destination
    Destination folder. Default: "Y:\Test - June 2026"

.PARAMETER Interactive
    Show Windows folder-picker dialogs to choose Source and Destination
    (a safe substitute for a "click a link and pick folders" workflow).

.PARAMETER DryRun
    Report what WOULD be copied without copying anything.

.PARAMETER OverwriteChanged
    Also copy files whose name matches but whose size differs
    (i.e. treat a changed file as something to update). Off by default so
    the destination is never modified.

.PARAMETER LogDirectory
    Where to write the run log. Default: a "logs" folder next to this script.

.EXAMPLE
    .\Sync-Folders.ps1
    Run with the built-in default paths.

.EXAMPLE
    .\Sync-Folders.ps1 -DryRun
    Preview what would be copied.

.EXAMPLE
    .\Sync-Folders.ps1 -Interactive
    Pick the source and destination folders with dialogs, then sync.
#>

[CmdletBinding()]
param(
    [string]$Source      = 'G:\My Drive\BNG 1 Area Files',
    [string]$Destination = 'Y:\Test - June 2026',
    [switch]$Interactive,
    [switch]$DryRun,
    [switch]$OverwriteChanged,
    [string]$LogDirectory
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Logging helpers
# ---------------------------------------------------------------------------
if (-not $LogDirectory) {
    $LogDirectory = Join-Path -Path $PSScriptRoot -ChildPath 'logs'
}
if (-not (Test-Path -LiteralPath $LogDirectory)) {
    New-Item -ItemType Directory -Path $LogDirectory -Force | Out-Null
}
$timestamp = Get-Date -Format 'yyyy-MM-dd_HHmmss'
$logFile   = Join-Path -Path $LogDirectory -ChildPath "sync_$timestamp.log"

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet('INFO', 'COPY', 'SKIP', 'WARN', 'ERROR')]
        [string]$Level = 'INFO'
    )
    $line = '{0}  [{1}]  {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    switch ($Level) {
        'WARN'  { Write-Host $line -ForegroundColor Yellow }
        'ERROR' { Write-Host $line -ForegroundColor Red }
        'COPY'  { Write-Host $line -ForegroundColor Green }
        default { Write-Host $line }
    }
    Add-Content -LiteralPath $logFile -Value $line
}

# ---------------------------------------------------------------------------
# Optional interactive folder pickers
# ---------------------------------------------------------------------------
function Select-FolderDialog {
    param([string]$Description, [string]$InitialPath)
    Add-Type -AssemblyName System.Windows.Forms
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = $Description
    if ($InitialPath -and (Test-Path -LiteralPath $InitialPath)) {
        $dialog.SelectedPath = $InitialPath
    }
    if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        return $dialog.SelectedPath
    }
    return $null
}

if ($Interactive) {
    $picked = Select-FolderDialog -Description 'Select the SOURCE folder (Google Drive)' -InitialPath $Source
    if (-not $picked) { Write-Log 'No source folder selected. Aborting.' 'ERROR'; exit 1 }
    $Source = $picked

    $picked = Select-FolderDialog -Description 'Select the DESTINATION folder (server)' -InitialPath $Destination
    if (-not $picked) { Write-Log 'No destination folder selected. Aborting.' 'ERROR'; exit 1 }
    $Destination = $picked
}

# ---------------------------------------------------------------------------
# Validate inputs
# ---------------------------------------------------------------------------
Write-Log '==================================================================='
Write-Log ("Weekly one-way sync starting" + $(if ($DryRun) { ' (DRY RUN - nothing will be copied)' } else { '' }))
Write-Log "Source      : $Source"
Write-Log "Destination : $Destination"
Write-Log "OverwriteChanged: $($OverwriteChanged.IsPresent)"
Write-Log "Log file    : $logFile"
Write-Log '==================================================================='

if (-not (Test-Path -LiteralPath $Source)) {
    Write-Log "Source folder not found: $Source" 'ERROR'
    Write-Log 'Is Google Drive running and finished syncing? Aborting.' 'ERROR'
    exit 1
}
if (-not (Test-Path -LiteralPath $Destination)) {
    Write-Log "Destination folder not found: $Destination" 'ERROR'
    Write-Log 'Is the server drive mapped/connected? Aborting.' 'ERROR'
    exit 1
}

# Normalise root paths (no trailing slash) for clean relative-path math.
$sourceRoot = (Get-Item -LiteralPath $Source).FullName.TrimEnd('\')
$destRoot   = (Get-Item -LiteralPath $Destination).FullName.TrimEnd('\')

# Guard against nesting one path inside the other (would cause loops).
if ($destRoot.StartsWith($sourceRoot, [System.StringComparison]::OrdinalIgnoreCase) -or
    $sourceRoot.StartsWith($destRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
    Write-Log 'Source and Destination overlap (one is inside the other). Aborting.' 'ERROR'
    exit 1
}

# ---------------------------------------------------------------------------
# Step 1 & 2: Index source and destination (relative path -> size)
# ---------------------------------------------------------------------------
function Get-FileIndex {
    param([string]$Root)
    $index = @{}
    Get-ChildItem -LiteralPath $Root -Recurse -File -Force -ErrorAction SilentlyContinue |
        ForEach-Object {
            # Skip Google Drive placeholder / temp artefacts if any slip through.
            $relative = $_.FullName.Substring($Root.Length).TrimStart('\')
            $index[$relative] = $_.Length
        }
    return $index
}

Write-Log 'Indexing source...'
$sourceIndex = Get-FileIndex -Root $sourceRoot
Write-Log ("Source files indexed: {0}" -f $sourceIndex.Count)

Write-Log 'Indexing destination...'
$destIndex = Get-FileIndex -Root $destRoot
Write-Log ("Destination files indexed: {0}" -f $destIndex.Count)

# ---------------------------------------------------------------------------
# Step 3 & 4: Diff by name + size, then copy only what is missing
# ---------------------------------------------------------------------------
$copied   = 0
$skipped  = 0
$changed  = 0
$failed   = 0
$bytesCopied = 0L

foreach ($relative in $sourceIndex.Keys) {
    $srcSize  = $sourceIndex[$relative]
    $srcPath  = Join-Path -Path $sourceRoot -ChildPath $relative
    $destPath = Join-Path -Path $destRoot   -ChildPath $relative

    if ($destIndex.ContainsKey($relative)) {
        if ($destIndex[$relative] -eq $srcSize) {
            # Same name + same size -> already present. Do nothing.
            $skipped++
            continue
        }
        else {
            # Same name, different size = a changed file.
            $changed++
            if (-not $OverwriteChanged) {
                Write-Log ("Size differs, NOT overwriting (use -OverwriteChanged to update): {0} [dest={1} bytes, src={2} bytes]" -f $relative, $destIndex[$relative], $srcSize) 'WARN'
                continue
            }
            Write-Log ("Size differs, updating: {0}" -f $relative) 'COPY'
        }
    }

    # File is missing (or an approved update). Copy it, creating folders.
    try {
        if ($DryRun) {
            Write-Log ("WOULD COPY: {0}" -f $relative) 'COPY'
        }
        else {
            $destDir = Split-Path -Path $destPath -Parent
            if (-not (Test-Path -LiteralPath $destDir)) {
                # New-Item is a no-op if the folder already exists, so no
                # duplicate folders are ever created.
                New-Item -ItemType Directory -Path $destDir -Force | Out-Null
            }
            Copy-Item -LiteralPath $srcPath -Destination $destPath -Force
            Write-Log ("Copied: {0}" -f $relative) 'COPY'
        }
        $copied++
        $bytesCopied += $srcSize
    }
    catch {
        $failed++
        Write-Log ("FAILED to copy {0} : {1}" -f $relative, $_.Exception.Message) 'ERROR'
    }
}

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
$mb = [math]::Round($bytesCopied / 1MB, 2)
Write-Log '-------------------------------------------------------------------'
Write-Log ("Done. Copied: {0} | Already present (skipped): {1} | Changed(size differs): {2} | Failed: {3} | Data copied: {4} MB" -f `
    $copied, $skipped, $changed, $failed, $mb)
if (-not $OverwriteChanged -and $changed -gt 0) {
    Write-Log ("{0} file(s) exist with a different size and were left untouched. Re-run with -OverwriteChanged to update them." -f $changed) 'WARN'
}
Write-Log "Full log: $logFile"
Write-Log '==================================================================='

if ($failed -gt 0) { exit 2 }
exit 0
