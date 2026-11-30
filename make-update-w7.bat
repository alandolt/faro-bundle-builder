@echo off
rem Double-click to build a code update .exe for the Windows 7 bundle (runs make-update-w7.ps1).
rem Parameters are passed on, e.g.  make-update-w7.bat -LabRef main -Target C:\faro-aoki-w7
set "FARO_BUILD_BAT=1"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0make-update-w7.ps1" %*
echo.
pause
