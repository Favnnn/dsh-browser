@echo off
setlocal
rem uninstall.bat - remove the DSH browser plugin (dsh-builtin-browser) from a DSH profile.
rem The plugin's working copy lives inside the profile, so this folder can be
rem moved or deleted afterwards without breaking anything already installed.
rem To pick another profile, run uninstall.ps1 directly, e.g.:
rem   powershell -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1" -Profile web
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1"
echo.
pause
