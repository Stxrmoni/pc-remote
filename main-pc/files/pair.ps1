# Shows a QR code that connects your phone. Keep the code private.
$Dir = Join-Path $env:LOCALAPPDATA 'PCRemote'
if (-not (Test-Path (Join-Path $Dir 'key.txt'))) { Write-Host 'Run "2 - Install" first.' -ForegroundColor Yellow; return }
$cfg = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' } | Select-Object -First 1
$ip = @($cfg.IPv4Address)[0].IPAddress
if (-not $ip) { Write-Host 'Could not find this PC on your home network.' -ForegroundColor Red; return }
Write-Host '1 = connect a phone straight to this PC'
Write-Host '2 = add this PC to a PC Remote server you already have'
if ((Read-Host 'Type a number') -eq '2') {
  $b = New-Object byte[] 4; $r = [Security.Cryptography.RandomNumberGenerator]::Create(); $r.GetBytes($b); $r.Dispose()
  $code = ([BitConverter]::ToUInt32($b, 0) % 100000000).ToString('00000000')
  [IO.File]::WriteAllText((Join-Path $Dir 'pair-code.txt'), "${code}:$([DateTime]::UtcNow.AddMinutes(10).Ticks):5")
  Write-Host "`nIn PC Remote on the phone, tap Add a PC and enter:" -ForegroundColor Cyan
  Write-Host "  Address: $ip`n  Code:    $($code.Substring(0,4)) $($code.Substring(4))" -ForegroundColor Green
  Write-Host 'The code works once and runs out in 10 minutes. Whoever adds this PC can open its approved apps and shut it down.'
  Write-Host 'To stop them, right-click the PC Remote icon near the clock and pause it, or run Uninstall.'
  return
}
$url = "http://${ip}:8765/#" + (Get-Content (Join-Path $Dir 'key.txt') -Raw).Trim()
$html = [IO.File]::ReadAllText((Join-Path $Dir 'pair-template.html')).Replace('__URL__', $url)
$p = Join-Path $Dir 'pair.html'
[IO.File]::WriteAllText($p, $html)
Start-Process $p
