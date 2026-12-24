@echo off
rem Uses the installed copy, so phone updates apply here too.
set "F=%LOCALAPPDATA%\PCRemote\addapps.ps1"
if not exist "%F%" set "F=%~dp0files\addapps.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%F%"
echo.
pause
