# Shows a QR code that connects your phone. Keep the code private.
$Dir = Join-Path $env:LOCALAPPDATA 'PCRemote'
if (-not (Test-Path (Join-Path $Dir 'key.txt'))) { Write-Host 'Run "2 - Install" first.' -ForegroundColor Yellow; return }
$cfg = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' } | Select-Object -First 1
$ip = @($cfg.IPv4Address)[0].IPAddress
if (-not $ip) { Write-Host 'Could not find this PC on your home network.' -ForegroundColor Red; return }
$url = "http://${ip}:8765/#" + (Get-Content (Join-Path $Dir 'key.txt') -Raw).Trim()
$html = [IO.File]::ReadAllText((Join-Path $Dir 'pair-template.html')).Replace('__URL__', $url)
$p = Join-Path $Dir 'pair.html'
[IO.File]::WriteAllText($p, $html)
Start-Process $p
