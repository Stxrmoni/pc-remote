# Starts the updated helper. If it does not answer, puts the previous version back.
param([int]$OldPid, [string]$Version, [int]$Port = 8765)
$Dir = $PSScriptRoot; $Back = Join-Path $Dir 'previous'; $Failed = Join-Path $Dir 'update-failed.txt'
$exe = (Get-Process -Id $PID).Path
function Start-Helper {
  $a = @{ FilePath=$exe; PassThru=$true; ArgumentList="-NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $Dir 'helper.ps1')`"" }
  if ($env:OS -eq 'Windows_NT') { $a.WindowStyle = 'Hidden' }
  Start-Process @a
}
function Test-Helper($p) {
  for ($i = 0; $i -lt 40; $i++) {
    Start-Sleep -Milliseconds 500
    if ($p.HasExited) { return $false }
    try { if ((Invoke-WebRequest "http://127.0.0.1:$Port/" -UseBasicParsing -TimeoutSec 2).StatusCode -eq 200) { return $true } } catch {}
  }
  return $false
}
Start-Sleep 1
Stop-Process -Id $OldPid -Force -ErrorAction SilentlyContinue
Start-Sleep 1
$p = Start-Helper
if (Test-Helper $p) { if (Test-Path $Failed) { Remove-Item $Failed }; exit 0 }
Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
Copy-Item (Join-Path $Back '*') $Dir -Force
[IO.File]::WriteAllText($Failed, $Version)
Start-Sleep 1
[void](Start-Helper)
