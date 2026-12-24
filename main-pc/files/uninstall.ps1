. (Join-Path $PSScriptRoot 'stop.ps1')
$s = Join-Path ([Environment]::GetFolderPath('Startup')) 'PC Remote.lnk'
if (Test-Path $s) { Remove-Item $s }
$d = Join-Path $env:LOCALAPPDATA 'PCRemote'
if (Test-Path $d) { Start-Sleep 1; Remove-Item $d -Recurse -Force }
try { Start-Process powershell.exe -Verb RunAs -Wait -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSScriptRoot\admin.ps1`" -Remove" } catch { Write-Host 'The firewall rule was left in place.' -ForegroundColor Yellow }
Write-Host 'PC Remote removed. Fast Startup and wake settings were left as they are.' -ForegroundColor Green
