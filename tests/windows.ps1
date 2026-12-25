# Runs the real helper on a real Windows PC (GitHub's test machines) and checks what it does.
$ErrorActionPreference = 'Stop'
$d = Join-Path $env:TEMP 'pcr'; New-Item -ItemType Directory -Force $d | Out-Null
Copy-Item "$PSScriptRoot\..\main-pc\files\*" $d -Force
$key = 'ab' * 32; [IO.File]::WriteAllText("$d\key.txt", $key)
$app = Get-StartApps | Where-Object { $_.AppID -match 'Explorer|Notepad|Edge|Settings' } | Select-Object -First 1
[IO.File]::WriteAllText("$d\apps.json", (ConvertTo-Json @{ apps=@(@{ id='n'; name='Site'; type='web'; target='https://example.com' }, @{ id='e'; name=$app.Name; type='app'; target=$app.AppID }) } -Depth 4))
$salt = [byte[]](1..16); $k = New-Object Security.Cryptography.Rfc2898DeriveBytes '2468', $salt, 60000
[IO.File]::WriteAllText("$d\pin.txt", [Convert]::ToBase64String($salt) + ':' + [Convert]::ToBase64String($k.GetBytes(32)))
[void](New-Item -Force 'HKCU:\Software\Valve\Steam'); Set-ItemProperty 'HKCU:\Software\Valve\Steam' SteamPath "$env:TEMP\steam"
$p = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$d\helper.ps1`""
$script:bad = 0
function Check($name, $ok, $info = '') { Write-Host ("{0}  {1}  {2}" -f $(if ($ok) { 'PASS' } else { $script:bad++; 'FAIL' }), $name, $info) }
function Api($path, $body) {
  $a = @{ Uri="http://127.0.0.1:8765/api/$path"; Headers=@{ 'X-Key'=$key }; UseBasicParsing=$true; TimeoutSec=15 }
  if ($null -ne $body) { $a.Method = 'POST'; $a.Body = (ConvertTo-Json $body -Depth 5 -Compress) }
  Invoke-WebRequest @a
}
function Code($path, $body) { try { [int](Api $path $body).StatusCode } catch { [int]$_.Exception.Response.StatusCode } }
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
try {
  $st = $null; for ($i = 0; $i -lt 60 -and -not $st; $i++) { Start-Sleep 1; try { $st = (Api 'status').Content | ConvertFrom-Json } catch {} }
  Check 'helper starts' ($null -ne $st) "after about $i s"
  Check 'screen off by default' (-not $st.screen)
  Write-Host "volume reads as: $($st.volume)"
  $t = ((Api 'unlock' @{ pin='2468' }).Content | ConvertFrom-Json).token; Check 'PIN unlocks' ([bool]$t)
  Check 'wrong PIN refused' ((Code 'unlock' @{ pin='1111' }) -eq 400)
  Check 'screen refused until allowed' ((Code 'screen' @{ token=$t; since=0; w=1280; q=50 }) -eq 400)
  [IO.File]::WriteAllText("$d\screen-allowed.txt", 'yes')
  Check 'screen refused without PIN' ((Code 'screen' @{ token='x'; since=0; w=1280; q=50 }) -eq 400)
  $r = Api 'screen' @{ token=$t; since=0; w=1280; q=50 }
  $img = [Drawing.Image]::FromStream((New-Object IO.MemoryStream (,[byte[]]$r.Content))); Check 'screen picture' ($img.Width -gt 400) "$($img.Width)x$($img.Height), $([int]($r.Content.Length/1kb)) KB"
  $f = 0; $id = 0; $sw = [Diagnostics.Stopwatch]::StartNew(); while ($sw.Elapsed.TotalSeconds -lt 4) { $r = Api 'screen' @{ token=$t; since=$id; w=1280; q=50 }; $f++; if ($r.StatusCode -eq 200) { $id = [int]$r.Headers['X-Frame'] } }
  Write-Host "screen requests answered per second: $([int]($f/4))"
  $b = [Windows.Forms.Screen]::PrimaryScreen.Bounds
  [void](Api 'input' @{ token=$t; ev=@(@{ t='a'; x=0.25; y=0.5 }) }); Start-Sleep -Milliseconds 400; $c = [Windows.Forms.Cursor]::Position
  Check 'tap goes to the right spot' ([Math]::Abs($c.X - $b.Width*0.25) -lt 4 -and [Math]::Abs($c.Y - $b.Height*0.5) -lt 4) "$($c.X),$($c.Y) on $($b.Width)x$($b.Height)"
  [void](Api 'input' @{ token=$t; ev=@(@{ t='m'; x=60; y=40 }) }); Start-Sleep -Milliseconds 600; $e = [Windows.Forms.Cursor]::Position
  Check 'trackpad moves the pointer' ($e.X -gt $c.X -and $e.Y -gt $c.Y) "$($e.X),$($e.Y)"
  $w = New-Object Windows.Forms.Form; $w.TopMost = $true; $w.StartPosition = 'Manual'; $w.SetBounds(100, 100, 500, 300); $x = New-Object Windows.Forms.TextBox; $x.Dock = 'Fill'; $x.Multiline = $true; $w.Controls.Add($x); $w.Show(); $w.Activate(); [Windows.Forms.Application]::DoEvents()
  $j = Start-Job { param($k, $t, $bw, $bh) Start-Sleep 1; $h = @{ 'X-Key'=$k }; $o = ConvertTo-Json @{ token=$t; ev=@(@{ t='a'; x=300/$bw; y=250/$bh }, @{ t='c'; b='l' }, @{ t='w'; w='Hi Bob!' }) } -Depth 5; (Invoke-WebRequest 'http://127.0.0.1:8765/api/input' -Method Post -Headers $h -Body $o -UseBasicParsing).StatusCode } -ArgumentList $key, $t, $b.Width, $b.Height
  for ($i = 0; $i -lt 80 -and $x.Text -ne 'Hi Bob!'; $i++) { Start-Sleep -Milliseconds 100; [Windows.Forms.Application]::DoEvents() }
  Check 'click and type into a window' ($x.Text -eq 'Hi Bob!') "'$($x.Text)'"; $w.Close()
  $png = ((Api 'icon' @{ id='e' }).Content | ConvertFrom-Json).png; $ok = $false; $sz = ''
  if ($png) { $im = [Drawing.Bitmap][Drawing.Image]::FromStream((New-Object IO.MemoryStream (,[Convert]::FromBase64String($png)))); $ok = $im.Width -ge 32; $sz = "$($im.Width)x$($im.Height), corner alpha $($im.GetPixel(0,0).A)"; [IO.File]::WriteAllBytes("$env:GITHUB_WORKSPACE\icon-test.png", [Convert]::FromBase64String($png)) }
  Check 'app icon' $ok "$($app.Name) $sz"
  Check 'no icon for a website' (-not ((Api 'icon' @{ id='n' }).Content | ConvertFrom-Json).png)
  # What's open and closing one app
  $np = Start-Process notepad.exe -PassThru; Start-Sleep 3
  function Open-Now { @((Api 'open' @{}).Content | ConvertFrom-Json | ForEach-Object { $_.open }) }
  $o = Open-Now; Write-Host "open: $(($o | ForEach-Object { $_.name }) -join ', ')"; $n = $o | Where-Object { $_.name -match 'Notepad' } | Select-Object -First 1
  Check 'lists open apps' ([bool]$n) $n.id
  if ($n) { [void](Api 'close' @{ id=$n.id }); Start-Sleep 2; Check 'closes one app' (-not (Open-Now | Where-Object { $_.id -eq $n.id })) }
  $np = Start-Process notepad.exe -PassThru; Start-Sleep 2; [void](New-Object -ComObject WScript.Shell).AppActivate($np.Id); Start-Sleep 1; [void](Api 'input' @{ token=$t; ev=@(@{ t='w'; w='unsaved' }) }); Start-Sleep 1
  $n = Open-Now | Where-Object { $_.name -match 'Notepad' } | Select-Object -First 1
  if ($n) { [void](Api 'close' @{ id=$n.id }); Start-Sleep 2; Write-Host "with unsaved text, still open: $([bool](Open-Now | Where-Object { $_.id -eq $n.id }))"; [void](Api 'close' @{ id=$n.id; force=$true }); Start-Sleep 1; Check 'forces an app to close' (-not (Open-Now | Where-Object { $_.id -eq $n.id })) }
  # Send to PC
  $r = (Api 'send' @{ text='Hello "there" & 100%'; copy=$true }).Content | ConvertFrom-Json; Check 'text goes on the clipboard' ((Get-Clipboard -Raw).Trim() -eq 'Hello "there" & 100%') $r.say
  $r = (Api 'send' @{ text='https://example.com/?a=1&b=2' }).Content | ConvertFrom-Json; Check 'opens a link' ($r.say -match 'Opened') $r.say
  $raw = New-Object byte[] 5000000; (New-Object Random 5).NextBytes($raw); $at = 0; $sw = [Diagnostics.Stopwatch]::StartNew()
  while ($at -lt $raw.Length) {
    $c = [Math]::Min(2097152, $raw.Length - $at); $piece = New-Object byte[] $c; [Array]::Copy($raw, $at, $piece, 0, $c)
    $u = (Invoke-WebRequest 'http://127.0.0.1:8765/api/put' -Method Post -Body $piece -ContentType 'application/octet-stream' -UseBasicParsing -TimeoutSec 30 -Headers @{ 'X-Key'=$key; 'X-Id'='00112233aabbccdd'; 'X-Name'='my%20photo%3A1.jpg'; 'X-At'="$at"; 'X-Total'="$($raw.Length)" }).Content | ConvertFrom-Json; $at = $u.at }
  $saved = Get-ChildItem (Join-Path $HOME 'Downloads\From phone') -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq $u.name }
  $sha = [Security.Cryptography.SHA256]::Create(); Check 'saves a file exactly' ($saved -and [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($saved.FullName))) -eq [BitConverter]::ToString($sha.ComputeHash($raw))) "$($u.name), 5 MB in $([int]$sw.ElapsedMilliseconds) ms"
  # Game downloads, using a pretend Steam folder
  $sd = "$env:TEMP\steam"; [void](New-Item -ItemType Directory -Force "$sd\steamapps"); $acf = "$sd\steamapps\appmanifest_620.acf"; $m = '"AppState" { "appid" "620" "name" "Portal 2" "StateFlags" "FLAG" }'
  $was = ((Api 'status').Content | ConvertFrom-Json).downloads; [IO.File]::WriteAllText($acf, $m.Replace('FLAG', '1026')); $hold = [IO.File]::Open((Join-Path $HOME 'Downloads\x.crdownload'), 'Create', 'Write', 'Read'); [IO.File]::WriteAllText((Join-Path $HOME 'Downloads\old.crdownload'), 'left over'); Start-Sleep 13
  $l = @(((Api 'status').Content | ConvertFrom-Json).loading); Check 'sees downloads, not left-overs' ($l.Count -eq 2 -and $l[0].name -eq 'Portal 2' -and $l[1].from -eq 'Browser') (($l | ForEach-Object { $_.name }) -join ', ')
  $hold.Close(); Remove-Item (Join-Path $HOME 'Downloads\*.crdownload'); [IO.File]::WriteAllText($acf, $m.Replace('FLAG', '4')); Start-Sleep 13
  $s2 = (Api 'status').Content | ConvertFrom-Json; Check 'notices a finished game' (@($s2.loading).Count -eq 0 -and $s2.downloads -gt $was) "$was to $($s2.downloads)"
  # Bigger AI control
  function Smart($b) { try { (Api 'do' $b).Content | ConvertFrom-Json } catch { $_.ErrorDetails.Message | ConvertFrom-Json } }
  $docs = [Environment]::GetFolderPath('MyDocuments'); $keep = Join-Path $docs 'keepme.txt'; Set-Content $keep 'KEEP'; [IO.File]::WriteAllText((Join-Path $docs 'maths [1] homework.txt'), 'x'); Set-Content (Join-Path $docs 'danger.bat') "del `"$keep`""
  $al = (Smart @{ do='apps' }).apps; Check 'lists installed apps, minus risky ones' ($al.Count -gt 3 -and -not ($al | Where-Object { $_.name -match 'PowerShell|Command Prompt|Registry|Disk Cleanup|Uninstall' })) "$($al.Count): $((($al | Select-Object -First 5) | ForEach-Object { $_.name }) -join ', ')"
  $f = (Smart @{ do='find'; name='maths homework'; how='any' }).files; Check 'finds a file' ($f.Count -eq 1 -and $f[0].name -eq 'maths [1] homework.txt') $f[0].name
  $r = Smart @{ do='file'; name=$f[0].id }; Start-Sleep 2; Check 'opens a file with odd letters' ($r.say -match '^Opened' -and [bool](Get-Process notepad -ErrorAction SilentlyContinue)) $r.say
  $f = (Smart @{ do='find'; name='danger'; how='any' }).files; $r = Smart @{ do='file'; name=$f[0].id }; Start-Sleep 2; Check 'never runs a script' ($r.say -match 'could run' -and (Test-Path $keep)) $r.say
  $r = Smart @{ do='note'; name='keepme'; text="line 1`nline 2" }; Check 'a note never replaces a file' ((Get-Content $keep) -eq 'KEEP' -and (Test-Path (Join-Path $docs 'keepme (2).txt'))) $r.say
  Start-Sleep 2; $n = Open-Now | Where-Object { $_.name -match 'Notepad' } | Select-Object -First 1
  foreach ($h in 'left','right','maximize','minimize','focus') { $r = Smart @{ do='window'; name=$n.id; how=$h }; Start-Sleep 1; $w = (Get-Process notepad | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1); Write-Host "window $h`: $($r.ok) $($r.error)" ; if (-not $r.ok) { Check "window $h" $false $r.error } }
  Check 'window jobs work' $true
  Add-Type -Namespace T -Name U -MemberDefinition '[DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow(); [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(System.IntPtr h, out uint p);'
  $fp = [uint32]0; [void][T.U]::GetWindowThreadProcessId([T.U]::GetForegroundWindow(), [ref]$fp); Write-Host "window in front: $((Get-Process -Id $fp).ProcessName)"
  $r = Smart @{ do='type'; text='Typed by AI' }; Write-Host "typing into Notepad: $($r.say)$($r.error)"
  Add-Type -AssemblyName System.Windows.Forms; Start-Sleep 1; Check 'types only into a text box' ($r.say -eq 'Typed it.') "$($r.say)$($r.error)"
  function Note-Text { [Windows.Forms.SendKeys]::SendWait('^a^c'); Start-Sleep 1; Get-Clipboard -Raw }
  $t1 = Note-Text; $r = Smart @{ do='type'; text=' more' }; Start-Sleep 1; $t2 = Note-Text
  Check 'selected text is never lost' ($t1 -match 'Typed by AI' -and $t2 -and $t2.Contains($t1.Trim())) "'$t1' then '$t2' $($r.say)$($r.error)"
  $r = Smart @{ do='window'; name='*'; how='minimize' }; Start-Sleep 1; $r = Smart @{ do='type'; text='x' }; Check 'will not type at the desktop' ([bool]$r.error) $r.error
  # A real browser: a text box, then a page with no box selected, then a box that can't be changed
  $edge = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe"
  foreach ($c in @(@('a box', '<textarea autofocus id=a style="width:300px;height:200px"></textarea>', $true), @('a rich box', '<div contenteditable=true id=a style="height:200px">hello</div><script>a.focus()</script>', $true), @('no box', '<h1>Mail</h1><button autofocus>Delete</button>', $false), @('a clickable part', '<div tabindex=0 id=b style="height:90px">Archive</div><script>b.focus()</script>', $false), @('a page', '<h1>Mail</h1>', $false), @('a locked box', '<textarea autofocus readonly>no</textarea>', $false), @('selected text', '<textarea autofocus id=a>important</textarea><script>a.select()</script>', $false))) {
    $h = "$env:TEMP\t$(Get-Random).html"; [IO.File]::WriteAllText($h, "<title>pcrtest</title>$($c[1])<script>setInterval(function(){var e=document.getElementById('a');document.title='pcrtest '+(e?(e.value||e.textContent):'')},200)</script>")
    Start-Process $edge "--no-first-run --user-data-dir=$env:TEMP\edge --app=file:///$($h -replace '\\','/')"; Start-Sleep 6
    $e = Open-Now | Where-Object { $_.name -match 'Edge' } | Select-Object -First 1; [void](Smart @{ do='window'; name=$e.id; how='focus' }); Start-Sleep 1
    $r = Smart @{ do='type'; text='Typed' }; Start-Sleep 1; $ti = (Get-Process msedge | Where-Object { $_.MainWindowTitle -match 'pcrtest' } | Select-Object -First 1).MainWindowTitle
    Check "browser, $($c[0])" (($r.say -eq 'Typed it.') -eq $c[2] -and (-not $c[2] -or $ti -match 'Typed')) "$($r.say)$($r.error) [$ti]"; Get-Process msedge -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 1 }
  $r = Smart @{ do='page'; name='sound' }; Check 'opens a settings page' ($r.say -match 'sound') "$($r.say)$($r.error)"
  $r = Smart @{ do='delete'; name=$keep }; Check 'has no delete' ([bool]$r.error -and (Test-Path $keep)) $r.error
  # How the PC is doing, and opening something again after it closed by hand.
  function Ask($p, $b) { try { (Invoke-WebRequest "http://127.0.0.1:8765/api/$p" -Method Post -Headers @{ 'X-Key'=$key } -Body (ConvertTo-Json $b -Compress) -UseBasicParsing -TimeoutSec 30).Content | ConvertFrom-Json } catch { if ($_.ErrorDetails.Message) { $_.ErrorDetails.Message | ConvertFrom-Json } else { @{ error="$_" } } } }
  $t = Get-Date; $h = Ask 'health' @{}; $ms = ((Get-Date) - $t).TotalMilliseconds; $t = Get-Date; $h = Ask 'health' @{ quick=$true }; Write-Host ("health: {0} | first {1:n0} ms, then {2:n0} ms" -f ($h | ConvertTo-Json -Compress -Depth 5), $ms, ((Get-Date) - $t).TotalMilliseconds)
  $real = [int]((Get-PSDrive C).Free / 1GB); $m = Get-CimInstance Win32_OperatingSystem; $used = 100 * (1 - $m.FreePhysicalMemory / $m.TotalVisibleMemorySize)
  Check 'health: storage is right' ([Math]::Abs(@($h.disks | Where-Object { $_.name -eq 'C:' })[0].free - $real) -le 1) $real; Check 'health: memory is right' ([Math]::Abs($h.mem - $used) -le 6) $used; Check 'health: processor makes sense' ($h.cpu -ge 0 -and $h.cpu -le 100); Check 'health: names what uses memory' (@($h.mem_top).Count -eq 3)
  $busy = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList '-NoProfile -Command "while(1){}"'; Start-Sleep 2; $h = Ask 'health' @{}; Stop-Process -Id $busy.Id -Force; Check 'health: finds what is busy' (@($h.cpu_top | Where-Object { $_.name -match 'PowerShell' }).Count -eq 1) ($h.cpu_top | ConvertTo-Json -Compress)
  $n = Start-Process charmap.exe -PassThru; Start-Sleep 20; $r = Ask 'reopen' @{}; Check 'undo: sees it open' (@($r.up | Where-Object { $_.name -match 'Character Map' }).Count -eq 1) ($r | ConvertTo-Json -Compress -Depth 4)
  Stop-Process -Name charmap -Force; Start-Sleep 7; $r = Ask 'reopen' @{}; $c = @($r.closed | Where-Object { $_.name -match 'Character Map' }); Check 'undo: remembers it closed' ($c.Count -eq 1) ($r | ConvertTo-Json -Compress -Depth 4)
  $r = Ask 'reopen' @{ do='open'; name='C:\Windows\System32\cmd.exe' }; Check 'undo: only from the list' $r.error $r.error
  if ($c) { $r = Ask 'reopen' @{ do='open'; name=$c[0].name }; Start-Sleep 3; Check 'undo: opens it again' ($r.ok -and (Get-Process charmap -ErrorAction SilentlyContinue)) ($r | ConvertTo-Json -Compress); Check 'undo: and forgets it' (@((Ask 'reopen' @{}).closed | Where-Object { $_.name -match 'Character Map' }).Count -eq 0) }
  Stop-Process -Name charmap -Force -ErrorAction SilentlyContinue; $r = Ask 'discord' @{ do='mute' }; Check 'discord: says it is not open' ($r.open -eq $false)
  $l = @(1..15 | ForEach-Object { Start-Sleep -Milliseconds 130; $t = [Diagnostics.Stopwatch]::StartNew(); [void](Ask 'reopen' @{}); $t.Elapsed.TotalMilliseconds } | Sort-Object); Check 'speed: answers straight away' ($l[7] -lt 45) ("middle {0:n0} ms, slowest {1:n0} ms" -f $l[7], $l[14])
  # Rubbish requests must be refused without upsetting anything.
  $odd = @('{', '[]', '"x"', 'null', '{"apps":{"a":1}}', '{"apps":[null,5,{"x":1}]}', '{"level":"abc"}', '{"groups":"x"}', '{"token":[1],"ev":7}', '{"action":["shutdown"]}', '{"action":{"a":"restart"}}', '{"url":null}', '{"id":[1,2]}')
  $worst = 0
  foreach ($q in 'launch','action','volume','groups','unlock','input','play','screen','icon','pair','updatecheck','open','close','send','do','health','reopen','discord') { foreach ($o in $odd) {
    if ($q -eq 'action' -and $o -match 'shutdown|restart') { continue }
    try { $null = Invoke-WebRequest "http://127.0.0.1:8765/api/$q" -Method Post -Headers @{ 'X-Key'=$key } -Body $o -UseBasicParsing -TimeoutSec 15 } catch { if (-not $_.Exception.Response) { $worst++; Write-Host "no answer: $q $o" } } } }
  Check 'odd requests all get an answer' ($worst -eq 0) "$worst without"
  Check 'still running afterwards' ((Code 'status') -eq 200)
  Check 'bad link refused' ((Code 'play' @{ url='https://evil.example/' }) -eq 400)
  $log = Get-Content "$d\log.txt" -Raw; Check 'no errors in the log' ($log -notmatch 'loop error|not available|stopped|icon:|open list:|window list')
  Write-Host "---- log`n$log"
} catch { $script:bad++; Write-Host "STOPPED at line $($_.InvocationInfo.ScriptLineNumber): $_"; Get-Content "$d\log.txt" -Tail 15 | Write-Host
} finally { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
if ($script:bad) { exit 1 }
