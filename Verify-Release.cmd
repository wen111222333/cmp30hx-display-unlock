@echo off
rem CMP 30HX display unlock: verify a release zip against SHA256SUMS.txt
chcp 65001 >nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\verify_release.ps1" %*
echo.
pause
