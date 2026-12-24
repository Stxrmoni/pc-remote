@echo off
rem Uses the installed copy, so phone updates apply here too.
set "F=%LOCALAPPDATA%\PCRemote\pin.ps1"
if not exist "%F%" set "F=%~dp0files\pin.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%F%"
echo.
pause
