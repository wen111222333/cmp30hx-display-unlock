@echo off
rem CMP 30HX display unlock - double-click one-click installer.
rem Auto-finds your stock VBIOS (or captures it from the card after one
rem reboot), builds the EFI + override ROM, installs the boot tasks, and asks
rem whether to reboot now.
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\oneclick_install.ps1" %*
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
  echo.
  echo One-click install did not finish successfully ^(exit %RC%^).
  pause
)
exit /b %RC%
