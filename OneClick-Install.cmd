@echo off
rem CMP 30HX display unlock - double-click one-click installer.
rem Picks your stock VBIOS (file dialog), builds the EFI + override ROM,
rem installs the boot tasks, and asks whether to reboot now.
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\oneclick_install.ps1" %*
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
  echo.
  echo One-click install did not finish successfully ^(exit %RC%^).
  pause
)
exit /b %RC%
