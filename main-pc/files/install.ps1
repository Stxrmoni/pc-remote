$ErrorActionPreference = 'Stop'
$Dir = Join-Path $env:LOCALAPPDATA 'PCRemote'
New-Item -ItemType Directory -Force $Dir | Out-Null
foreach ($n in 'helper.ps1','page.html','icon.png','pair-template.html','addapps.ps1','games.ps1','pair.ps1','pin.ps1','restart.ps1','version.txt') {
  Copy-Item (Join-Path $PSScriptRoot $n) $Dir -Force
  Unblock-File (Join-Path $Dir $n)
}
$k = Join-Path $Dir 'key.txt'
if (-not (Test-Path $k)) {
  $b = New-Object byte[] 32
  $r = [Security.Cryptography.RandomNumberGenerator]::Create(); $r.GetBytes($b); $r.Dispose()
  [IO.File]::WriteAllText($k, (($b | ForEach-Object { $_.ToString('x2') }) -join ''))
}
if (-not (Test-Path (Join-Path $Dir 'apps.json'))) {
  '{"apps":[{"id":"youtube","name":"YouTube","type":"web","target":"https://www.youtube.com"}]}' | Set-Content (Join-Path $Dir 'apps.json') -Encoding ASCII
}
Write-Host 'Windows will ask for permission to let your phone reach this PC on your home network.' -ForegroundColor Cyan
$wake = Read-Host 'Also turn off Fast Startup and turn on wake-by-network in Windows? This is needed for remote turn-on. (y/n)'
$adm = Join-Path $PSScriptRoot 'admin.ps1'
$flag = if ($wake -match '^y') { ' -Wake' } else { '' }
try {
  $p = Start-Process powershell.exe -Verb RunAs -Wait -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$adm`"$flag"
  if ($p.ExitCode -ne 0) { Write-Host 'The permission step had a problem, so your phone may not connect.' -ForegroundColor Yellow }
} catch { Write-Host 'Permission was not given, so your phone will not be able to connect yet.' -ForegroundColor Yellow }

$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$arg = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$Dir\helper.ps1`""
$l = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Startup')) 'PC Remote.lnk'))
$l.TargetPath = $ps; $l.Arguments = $arg; $l.WorkingDirectory = $Dir; $l.WindowStyle = 7; $l.Save()

. (Join-Path $PSScriptRoot 'stop.ps1')
Start-Process $ps -ArgumentList $arg -WindowStyle Hidden
$ok = $false
for ($i = 0; $i -lt 20 -and -not $ok; $i++) {
  Start-Sleep -Milliseconds 500
  try { $ok = (Invoke-WebRequest 'http://127.0.0.1:8765/' -UseBasicParsing -TimeoutSec 2).StatusCode -eq 200 } catch {}
}
if ($ok) { Write-Host "`nInstalled and running. Next: 3 - Choose apps, then 4 - Connect phone." -ForegroundColor Green }
else { Write-Host "`nIt did not start. Look in $Dir\log.txt and send me what it says." -ForegroundColor Red }
