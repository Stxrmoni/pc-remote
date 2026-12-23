param([switch]$Wake, [switch]$Remove)
$ErrorActionPreference = 'Stop'
try {
  Get-NetFirewallRule -DisplayName 'PC Remote' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
  if (-not $Remove) {
    # Home network and Tailscale addresses only, never the wider internet.
    New-NetFirewallRule -DisplayName 'PC Remote' -Direction Inbound -Action Allow -Protocol TCP -LocalPort 8765 -RemoteAddress LocalSubnet,'100.64.0.0/10' | Out-Null
  }
  if ($Wake) {
    Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' HiberbootEnabled 0 -Type DWord
    foreach ($a in Get-NetAdapter -Physical | Where-Object { $_.Status -eq 'Up' -and "$($_.PhysicalMediaType)" -eq '802.3' }) {
      try { Set-NetAdapterPowerManagement -Name $a.Name -WakeOnMagicPacket Enabled } catch { Write-Host "Could not set wake on $($a.Name): $_" -ForegroundColor Yellow; Start-Sleep 5 }
    }
  }
  exit 0
} catch { Write-Host $_ -ForegroundColor Red; Start-Sleep 8; exit 1 }
