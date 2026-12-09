@echo off
if not exist "%~dp0install.ps1" (
  echo Please extract ALL files from the zip first ^(right-click the zip - Extract All^), then run this again.
  pause
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"
if errorlevel 1 pause
