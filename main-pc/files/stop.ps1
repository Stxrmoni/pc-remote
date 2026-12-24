$h = Join-Path $env:LOCALAPPDATA 'PCRemote\helper.ps1'
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -and $_.CommandLine.Contains($h) } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
$j = Join-Path $env:LOCALAPPDATA 'PCRemote\jarvis'
Get-CimInstance Win32_Process | Where-Object { ($_.ExecutablePath -and $_.ExecutablePath.StartsWith("$j\", 'OrdinalIgnoreCase')) -or ($_.Name -eq 'powershell.exe' -and $_.CommandLine -and $_.CommandLine.Contains("$j-setup.ps1")) } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
