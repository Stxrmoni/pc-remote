# Fills in Server\config.json with what the server needs to know about this PC.
$Dir = Join-Path $env:LOCALAPPDATA 'PCRemote'
$kf = Join-Path $Dir 'key.txt'
if (-not (Test-Path $kf)) { Write-Host 'PC Remote is not installed on this PC yet.' -ForegroundColor Yellow; return }
$cfg = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' } | Select-Object -First 1
if (-not $cfg) { Write-Host 'This PC is not on your home network.' -ForegroundColor Red; return }
$out = Join-Path $PSScriptRoot 'Server\config.json'
if (Test-Path $out) { $sk = (Get-Content $out -Raw | ConvertFrom-Json).server_key }
else {
  $b = New-Object byte[] 32; $r = [Security.Cryptography.RandomNumberGenerator]::Create(); $r.GetBytes($b); $r.Dispose()
  $sk = ($b | ForEach-Object { $_.ToString('x2') }) -join ''
}
$o = [ordered]@{ main_name=$env:COMPUTERNAME; main_ip=@($cfg.IPv4Address)[0].IPAddress; main_mac=($cfg.NetAdapter.MacAddress -replace '-',':').ToLower(); port=8765
  main_key=(Get-Content $kf -Raw).Trim(); server_key=$sk; nicknames=@{} }
[IO.File]::WriteAllText($out, (ConvertTo-Json -InputObject $o), (New-Object Text.UTF8Encoding $false))
Write-Host 'Done. Copy the whole "Server" folder to your server PC (a USB stick is easiest).' -ForegroundColor Green
Write-Host 'It has your private keys in it, so do not share it.'
