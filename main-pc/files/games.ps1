# Finds installed games. Only reads; used by "3 - Choose apps".
function Get-SteamGames($root) {
  if (-not $root -or -not (Test-Path $root)) { return }
  $libs = @($root)
  $vdf = Join-Path $root 'steamapps/libraryfolders.vdf'
  if (Test-Path $vdf) { $libs += [regex]::Matches((Get-Content $vdf -Raw), '"path"\s+"([^"]+)"') | ForEach-Object { $_.Groups[1].Value -replace '\\\\', '\' } }
  $seen = @{}
  foreach ($l in $libs) {
    foreach ($f in @(Get-ChildItem (Join-Path $l 'steamapps') -Filter 'appmanifest_*.acf' -File -ErrorAction SilentlyContinue)) {
      $t = Get-Content $f.FullName -Raw -Encoding UTF8
      if ($t -notmatch '"appid"\s+"(\d+)"') { continue }; $id = $Matches[1]
      if ($t -notmatch '"name"\s+"([^"]+)"') { continue }; $n = $Matches[1]
      if ($seen[$id] -or $id -eq '228980') { continue }; $seen[$id] = 1
      [pscustomobject]@{ Name=$n; Store='Steam'; Link="steam://rungameid/$id" }
    }
  }
}
function Get-UbisoftGames {
  foreach ($k in @(Get-ChildItem 'HKLM:\SOFTWARE\WOW6432Node\Ubisoft\Launcher\Installs' -ErrorAction SilentlyContinue)) {
    $d = "$($k.GetValue('InstallDir'))".TrimEnd('/', '\')
    if ($d -and $k.PSChildName -match '^\d+$') { [pscustomobject]@{ Name=($d -split '[\\/]')[-1]; Store='Ubisoft'; Link="uplay://launch/$($k.PSChildName)/0" } }
  }
}
function Get-EpicGames($dir) {
  if (-not (Test-Path $dir)) { return }
  foreach ($f in @(Get-ChildItem $dir -Filter '*.item' -File)) {
    try { $j = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
    if ($j.DisplayName -and $j.AppName -and $j.LaunchExecutable) {
      [pscustomobject]@{ Name=$j.DisplayName; Store='Epic'; Link="com.epicgames.launcher://apps/$($j.CatalogNamespace)%3A$($j.CatalogItemId)%3A$($j.AppName)?action=launch&silent=true" }
    }
  }
}
function Get-Games {
  Get-SteamGames (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
  Get-UbisoftGames
  Get-EpicGames (Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests')
}
function Convert-DiscordLink($u) {
  if ("$u".Trim() -match '^https://(?:\w+\.)?discord(?:app)?\.com/channels/(\d+|@me)/(\d+)/?$') { "discord://-/channels/$($Matches[1])/$($Matches[2])" }
}
