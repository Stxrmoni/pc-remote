# Choose what the phone is allowed to open.
$Dir = Join-Path $env:LOCALAPPDATA 'PCRemote'
if (-not (Test-Path (Join-Path $Dir 'helper.ps1'))) { Write-Host 'Run "2 - Install" first.' -ForegroundColor Yellow; return }
$f = Join-Path $Dir 'apps.json'
. (Join-Path $PSScriptRoot 'games.ps1')
function Load { if (Test-Path $f) { $j = Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json; foreach ($x in $j.apps) { if ($x) { $x } } } }
function Save($l) { [IO.File]::WriteAllText($f, (ConvertTo-Json -InputObject @{ apps=[object[]]$l } -Depth 5), (New-Object Text.UTF8Encoding $false)) }
function New-Entry($n, $t, $g) { [pscustomobject]@{ id=[guid]::NewGuid().ToString('N').Substring(0,12); name=$n; type=$t; target=$g } }
while ($true) {
  $list = @(Load)
  Write-Host "`nApproved now:" -ForegroundColor Cyan
  foreach ($a in $list) { Write-Host "  $($a.name)" }
  Write-Host "`n1 = add apps`n2 = add a website`n3 = remove some`n4 = add games (Steam, Ubisoft, Epic)`n5 = add a Discord channel"
  $c = Read-Host "Type a number, or press Enter to finish"
  if ($c -eq '1') {
    $pick = @(Get-StartApps | Sort-Object Name | Out-GridView -Title 'Hold Ctrl to pick several, then click OK' -PassThru)
    foreach ($p in $pick) { if (@($list | ForEach-Object { $_.target }) -notcontains $p.AppID) { $list += New-Entry $p.Name 'app' $p.AppID } }
    Save $list
  } elseif ($c -eq '2') {
    $n = (Read-Host 'Name (e.g. YouTube)').Trim(); $u = (Read-Host 'Address (starts with https://)').Trim()
    if ($n -and $u -match '^https?://\S+$') { $list += New-Entry $n 'web' $u; Save $list } else { Write-Host 'That did not look right, nothing added.' -ForegroundColor Yellow }
  } elseif ($c -eq '3') {
    $gone = @($list | Out-GridView -Title 'Pick what to remove, then click OK' -PassThru | ForEach-Object { $_.id })
    Save @($list | Where-Object { $gone -notcontains $_.id })
  } elseif ($c -eq '4') {
    $games = @(Get-Games | Sort-Object Name)
    if (-not $games) { Write-Host 'No Steam, Ubisoft or Epic games found. Try 1 instead.' -ForegroundColor Yellow; continue }
    foreach ($p in @($games | Out-GridView -Title 'Hold Ctrl to pick several, then click OK' -PassThru)) {
      if (@($list | ForEach-Object { $_.target }) -notcontains $p.Link) { $list += New-Entry $p.Name 'link' $p.Link }
    }
    Save $list
  } elseif ($c -eq '5') {
    Write-Host 'In Discord, right-click the channel and choose Copy Link.'
    $u = Convert-DiscordLink (Read-Host 'Paste the link here'); $n = (Read-Host 'Name it (e.g. Squad VC)').Trim()
    if ($n -and $u) { $list += New-Entry $n 'link' $u; Save $list } else { Write-Host 'That did not look right, nothing added.' -ForegroundColor Yellow }
  } else { break }
}
