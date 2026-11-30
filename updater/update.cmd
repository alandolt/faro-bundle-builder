@echo off
rem Started by the self-extracting faro update .exe after unpacking (7zSD runs
rem it via cmd.exe: it cannot start powershell.exe directly). Opens the window.
rem Windows PowerShell 5.1 is needed (Windows 7 has 2.0: install WMF 5.1).
powershell.exe -NoProfile -Command "exit [int]($PSVersionTable.PSVersion.Major -lt 5)" >nul 2>&1
if errorlevel 1 (
    echo The faro update needs Windows PowerShell 5.1. Found:
    powershell.exe -NoProfile -Command "'  PowerShell ' + $PSVersionTable.PSVersion"
    echo On Windows 7: run 1_prerequisites.bat of the bundle as administrator
    echo ^(installs .NET 4.6.2 and WMF 5.1^), REBOOT, then start the update again.
    echo WMF 5.1 only becomes active after the reboot.
    pause
    exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0update.ps1" %*
