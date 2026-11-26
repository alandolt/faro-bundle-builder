@echo off
rem Double-click to build an update .exe for faro bundles (runs make-update.ps1).
rem Parameters are passed on, e.g.  make-update.bat -Bundle faro-aoki-offline-cpu -Target D:\faro
set "FARO_BUILD_BAT=1"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0make-update.ps1" %*
echo.
pause
