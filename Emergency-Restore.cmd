@echo off
rem CMP 30HX display unlock: emergency rollback (no EFI/driver/Python needed; also usable from WinRE)
net session >nul 2>&1
if %errorlevel% neq 0 (
  powershell -NoProfile -Command "Start-Process -FilePath 'cmd.exe' -Verb RunAs -ArgumentList '/c','\"%~f0\" %*'"
  exit /b
)
chcp 65001 >nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\emergency_restore.ps1" %*
echo.
pause
