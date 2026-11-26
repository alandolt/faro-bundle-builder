@echo off
rem Started by the self-extracting faro update .exe after unpacking (7zSD runs
rem it via cmd.exe: it cannot start powershell.exe directly). Opens the window.
powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0update.ps1" %*
