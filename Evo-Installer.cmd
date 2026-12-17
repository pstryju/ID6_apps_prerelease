@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0source\tools\evo-installer\build.ps1"
if errorlevel 1 exit /b %errorlevel%
start "" "%~dp0.local\installer\EvoInstaller.exe" --repo "%~dp0."
