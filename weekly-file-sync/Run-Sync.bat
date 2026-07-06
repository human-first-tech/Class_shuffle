@echo off
REM ==========================================================================
REM  Double-click launcher for the weekly one-way folder sync.
REM  Runs Sync-Folders.ps1 with the default source/destination paths.
REM
REM  Tips:
REM    - To preview without copying, add:  -DryRun
REM    - To pick folders with dialogs, add: -Interactive
REM  e.g.  powershell ... -File "%~dp0Sync-Folders.ps1" -DryRun
REM ==========================================================================

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Sync-Folders.ps1"

echo.
echo Sync finished. Press any key to close.
pause >nul
