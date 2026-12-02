@echo off
setlocal
rem install.bat - BUILD dsh-builtin-browser from THIS FOLDER and install it into
rem a DSH profile. Nothing plugin-related is fetched from npm: the tarball is
rem packed from these sources (only the build toolchain may be downloaded once,
rem and only what the harness checkout does not already provide).
rem Double-click or run from a terminal. Needs PowerShell, pnpm and Node.
rem To pick another profile, run install.ps1 directly, e.g.:
rem   powershell -ExecutionPolicy Bypass -File "%~dp0install.ps1" -Profile web
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"
if errorlevel 1 (
  echo.
  echo Install FAILED - see the message above.
)
echo.
pause
