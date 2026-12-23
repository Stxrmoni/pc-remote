# Only reads information. Changes nothing except saving "My PC info.txt" next to the scripts.
$out = New-Object Collections.ArrayList
function Say($t, $c = 'Gray') { Write-Host $t -ForegroundColor $c; [void]$out.Add($t) }
Say 'PC REMOTE - MAIN PC CHECK' Cyan
Say "PC name: $env:COMPUTERNAME"
Say ''
$cards = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up')
if (-not $cards) { Say 'No connected network adapter found.' Red }
$wired = $false
foreach ($a in $cards) {
  $ip = (Get-NetIPAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -First 1).IPAddress
  $isWire = "$($a.PhysicalMediaType)" -eq '802.3'
  if ($isWire) { $wired = $true }
  Say "$($a.Name)  ($($a.InterfaceDescription))"
  Say ("  Type: " + $(if ($isWire) { 'Ethernet cable - good' } else { "$($a.PhysicalMediaType) - not ethernet" }))
  Say "  IP address:  $ip"
  Say "  MAC address: $($a.MacAddress)   <- the wake signal needs this"
  $pm = Get-NetAdapterPowerManagement -Name $a.Name -ErrorAction SilentlyContinue
  Say ("  Wake on Magic Packet: " + $(if ($pm) { $pm.WakeOnMagicPacket } else { 'could not read' }))
}
Say ''
if ($wired) { Say 'ETHERNET: yes' Green } else { Say 'ETHERNET: no. Waking from fully off probably will not work over Wi-Fi.' Yellow }
$fs = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -ErrorAction SilentlyContinue).HiberbootEnabled
if ($fs -eq 1) { Say 'FAST STARTUP: on. Install can turn this off.' Yellow } else { Say 'FAST STARTUP: off - good' Green }
$b = Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue
Say "MOTHERBOARD: $($b.Manufacturer) $($b.Product)"
Say 'BIOS WAKE SETTING: Windows cannot read this. You need to check it yourself.' Yellow
$f = Join-Path (Split-Path $PSScriptRoot) 'My PC info.txt'
$out | Set-Content $f
Write-Host "`nSaved to $f"
