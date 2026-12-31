@echo off
rem CMP 30HX display unlock: uninstall old version + clean conflicting 30HX tool leftovers
net session >nul 2>&1
if %errorlevel% neq 0 (
  powershell -NoProfile -Command "Start-Process -FilePath 'cmd.exe' -Verb RunAs -ArgumentList '/c','\"%~f0\" %*'"
  exit /b
)
chcp 65001 >nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\clean_old_tools.ps1" %*
echo.
pause