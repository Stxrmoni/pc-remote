# Sets the PIN your phone needs before it can use the trackpad and keyboard.
$Dir = Join-Path $env:LOCALAPPDATA 'PCRemote'
if (-not (Test-Path (Join-Path $Dir 'helper.ps1'))) { Write-Host 'Run "2 - Install" first.' -ForegroundColor Yellow; return }
$f = Join-Path $Dir 'pin.txt'
$p = (Read-Host 'New trackpad PIN, 4 to 12 numbers (or type off to turn the trackpad off)').Trim()
if ($p -eq 'off') { if (Test-Path $f) { Remove-Item $f }; Write-Host 'Trackpad turned off.' -ForegroundColor Green; return }
if ($p -notmatch '^[0-9]{4,12}$') { Write-Host 'It needs to be 4 to 12 numbers. Nothing changed.' -ForegroundColor Yellow; return }
$salt = New-Object byte[] 16; $r = [Security.Cryptography.RandomNumberGenerator]::Create(); $r.GetBytes($salt); $r.Dispose()
$d = New-Object Security.Cryptography.Rfc2898DeriveBytes $p, $salt, 60000
[IO.File]::WriteAllText($f, [Convert]::ToBase64String($salt) + ':' + [Convert]::ToBase64String($d.GetBytes(32)))
Write-Host 'PIN saved. Open Trackpad on your phone to use it.' -ForegroundColor Green
$v = Join-Path $Dir 'screen-allowed.txt'
$a = Read-Host "`nLet phones with this PIN also see this PC's screen? Anything open will be visible to them. (y/n)"
if ($a -match '^y') { [IO.File]::WriteAllText($v, 'yes'); Write-Host 'Screen viewing is on. A message shows here whenever someone starts watching.' -ForegroundColor Green }
else { if (Test-Path $v) { Remove-Item $v }; Write-Host 'Screen viewing is off.' }
