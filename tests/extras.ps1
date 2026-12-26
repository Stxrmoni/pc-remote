# Checks the newer sound, song, Discord call, storage and game parts on real Windows, with a pretend sound card, a pretend Discord and a page that plays a tone.
$ErrorActionPreference = 'Stop'
$d = [IO.Path]::GetFullPath((Join-Path $env:TEMP 'pcx')); New-Item -ItemType Directory -Force $d | Out-Null; Copy-Item "$PSScriptRoot\..\main-pc\files\*" $d -Force
$key = 'ab' * 32; [IO.File]::WriteAllText("$d\key.txt", $key); [IO.File]::WriteAllText("$d\apps.json", '{"apps":[]}'); $script:bad = 0
function Check($name, $ok, $info = '') { Write-Host ("{0}  {1}  {2}" -f $(if ($ok) { 'PASS' } else { $script:bad++; 'FAIL' }), $name, $info) }
function Ask($p, $b) { try { (Invoke-WebRequest "http://127.0.0.1:8765/api/$p" -Method Post -Headers @{ 'X-Key'=$key } -Body (ConvertTo-Json $b -Compress) -UseBasicParsing -TimeoutSec 40).Content | ConvertFrom-Json } catch { if ($_.ErrorDetails.Message) { $_.ErrorDetails.Message | ConvertFrom-Json } else { @{ error="$_" } } } }
function Until($s, $t) { $end = (Get-Date).AddSeconds($s); while ((Get-Date) -lt $end) { $r = & $t; if ($r) { return $r }; Start-Sleep -Milliseconds 150 }; $null }
Add-Type -AssemblyName System.Security, System.Web.Extensions, System.Windows.Forms, System.Drawing
# A pretend Discord: the same pipe and messages as the real one, and its sign-in address.
Add-Type -ReferencedAssemblies System.Web.Extensions, System.Core, System -TypeDefinition @'
using System; using System.Collections.Generic; using System.IO; using System.IO.Pipes; using System.Net; using System.Text; using System.Threading; using System.Web.Script.Serialization;
public static class Fake {
  public static List<string> Log = new List<string>(); public static string Channel = "77", Others = "", Refuse = ""; static JavaScriptSerializer J = new JavaScriptSerializer(); static NamedPipeServerStream p; static object L = new object(); static HashSet<string> subs = new HashSet<string>();
  static void Fill(byte[] b) { int n = 0; while (n < b.Length) { int k = p.Read(b, n, b.Length - n); if (k <= 0) throw new IOException(); n += k; } }
  static void Put(int op, string s) { lock (L) { byte[] b = Encoding.UTF8.GetBytes(s); p.Write(BitConverter.GetBytes(op), 0, 4); p.Write(BitConverter.GetBytes(b.Length), 0, 4); p.Write(b, 0, b.Length); p.Flush(); } }
  public static void Speak(string id, bool on) { string e = on ? "SPEAKING_START" : "SPEAKING_STOP"; if (subs.Contains(e + Channel)) Put(1, "{\"cmd\":\"DISPATCH\",\"evt\":\"" + e + "\",\"data\":{\"user_id\":\"" + id + "\"}}"); }
  public static void Drop() { try { p.Dispose(); } catch { } }
  public static void Go() {
    Thread t = new Thread(delegate() { while (true) { try { p = new NamedPipeServerStream("fake-discord-0", PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous); p.WaitForConnection(); subs.Clear();
      while (true) { byte[] h = new byte[8]; Fill(h); byte[] b = new byte[BitConverter.ToInt32(h, 4)]; Fill(b); string s = Encoding.UTF8.GetString(b); int op = BitConverter.ToInt32(h, 0);
        if (op == 0) { Log.Add("hello"); Put(3, "{\"ping\":1}"); Put(1, "{\"cmd\":\"DISPATCH\",\"evt\":\"READY\",\"data\":{\"v\":1}}"); continue; } if (op == 4) { Log.Add("pong"); continue; }
        Dictionary<string, object> d = (Dictionary<string, object>)J.DeserializeObject(s), a = (Dictionary<string, object>)d["args"]; string c = (string)d["cmd"], n = (string)d["nonce"], evt = d.ContainsKey("evt") ? (string)d["evt"] : ""; if (c != "GET_SELECTED_VOICE_CHANNEL") Log.Add(c + (evt != "" ? " " + evt + " " + a["channel_id"] : ""));
        string data = "null"; if (c == "AUTHORIZE") data = "{\"code\":\"CODE1\"}"; if (c == "AUTHENTICATE") data = "{\"user\":{\"id\":\"1\",\"username\":\"matt\"}}"; if (c == "SUBSCRIBE") { subs.Add(evt + a["channel_id"]); data = "{}"; } if (c == "UNSUBSCRIBE") { subs.Remove(evt + a["channel_id"]); data = "{}"; }
        if (c == "GET_SELECTED_VOICE_CHANNEL" && Channel != "") data = "{\"id\":\"" + Channel + "\",\"name\":\"VC1\",\"voice_states\":[{\"nick\":\"Matt\",\"mute\":false,\"voice_state\":{\"mute\":false,\"deaf\":false,\"self_mute\":false,\"self_deaf\":false},\"user\":{\"id\":\"1\",\"username\":\"matt\"}},{\"nick\":\"Zo\u00eb\",\"voice_state\":{\"self_mute\":false},\"user\":{\"id\":\"2\",\"username\":\"zoe\"}},{\"nick\":\"\",\"voice_state\":{\"self_mute\":true,\"self_deaf\":true},\"user\":{\"id\":\"3\",\"username\":\"alex\",\"global_name\":\"Alex\"}}]}";
        if (c == Refuse) Put(1, "{\"cmd\":\"" + c + "\",\"evt\":\"ERROR\",\"nonce\":\"" + n + "\",\"data\":{\"code\":4006}}"); else Put(1, "{\"cmd\":\"" + c + "\",\"nonce\":\"" + n + "\",\"data\":" + data + "}"); } } catch (Exception x) { Log.Add("END " + x.GetType().Name + " " + x.Message); } finally { try { p.Dispose(); } catch { } } Thread.Sleep(200); } }); t.IsBackground = true; t.Start();
    HttpListener w = new HttpListener(); w.Prefixes.Add("http://127.0.0.1:9333/"); w.Start();
    Thread u = new Thread(delegate() { while (true) { HttpListenerContext c = w.GetContext(); string s = new StreamReader(c.Request.InputStream).ReadToEnd(); Log.Add("token " + s); byte[] b = Encoding.UTF8.GetBytes("{\"access_token\":\"AT\",\"refresh_token\":\"RT2\",\"expires_in\":600}"); c.Response.OutputStream.Write(b, 0, b.Length); c.Response.Close(); } }); u.IsBackground = true; u.Start();
  }
}
'@
[Fake]::Go()
$lock = { param($s) [Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($s), $null, 'CurrentUser')) }
[IO.File]::WriteAllLines("$d\discord-keys.txt", [string[]]@('123456789012345678', (& $lock 'pretend-secret-pretend-secret'), ''))
# Two tones: one stands in for music in a browser, the other for a friend talking on Discord.
function Tone($f, $hz, $s, $vol) { $n = 22050 * $s; $m = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $m; $w.Write([Text.Encoding]::ASCII.GetBytes('RIFF')); $w.Write([int](36 + $n * 2)); $w.Write([Text.Encoding]::ASCII.GetBytes('WAVEfmt ')); $w.Write(16); $w.Write([int16]1); $w.Write([int16]1); $w.Write(22050); $w.Write(44100); $w.Write([int16]2); $w.Write([int16]16); $w.Write([Text.Encoding]::ASCII.GetBytes('data')); $w.Write([int]($n * 2)); for ($i = 0; $i -lt $n; $i++) { $w.Write([int16]($vol * 32000 * [Math]::Sin(6.28318 * $hz * $i / 22050))) }; [IO.File]::WriteAllBytes($f, $m.ToArray()) }
Tone "$d\music.wav" 330 20 0.4; Tone "$d\talk.wav" 200 4 0.5; Tone "$d\ping.wav" 900 1 0.0
$b = New-Object Drawing.Bitmap 300, 300; [Drawing.Graphics]::FromImage($b).Clear([Drawing.Color]::Tomato); $ms = New-Object IO.MemoryStream; $b.Save($ms, [Drawing.Imaging.ImageFormat]::Png); $art = [Convert]::ToBase64String($ms.ToArray())
[IO.File]::WriteAllText("$d\song.html", "<title>Song page</title><audio id=a src=music.wav loop autoplay></audio><script>navigator.mediaSession.metadata=new MediaMetadata({title:'Pretend Song',artist:'Test Band',artwork:[{src:'data:image/png;base64,$art',sizes:'300x300',type:'image/png'}]});a.play()</script>")
New-Item 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' -Force | New-ItemProperty -Name HideFirstRunExperience -Value 1 -PropertyType DWord -Force | Out-Null
$env:PCREMOTE_DISCORD_PIPE = 'fake-discord-'; $env:PCREMOTE_DISCORD_TOKEN = 'http://127.0.0.1:9333/token'; $env:PCREMOTE_TALKER = 'pwsh'
try {
  $start = { Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$d\helper.ps1`"" }
  $p = & $start; Start-Sleep 14
  # Discord call
  $r = Until 25 { $x = Ask 'call' @{}; if ($x.state -eq 'ok' -and @($x.people).Count) { $x } }; Check 'call: connects and sees who is in it' ($r.room -eq 'VC1' -and (($r.people | ForEach-Object name) -join ',') -eq "Matt,Zo$([char]0xEB),Alex") "$(Ask 'call' @{} | ConvertTo-Json -Compress -Depth 4)  $(Get-Content "$d\log.txt" -Tail 3)  $([Fake]::Log -join ' | ')"
  if ($r) {
  Check 'call: knows you, and who is muted' ($r.people[0].you -and -not $r.people[1].you -and $r.people[2].mute -and $r.people[2].deaf -and -not $r.people[1].mute)
  [Fake]::Speak('2', $true); $t = Get-Date; $r = Until 5 { $x = Ask 'call' @{}; if ($x.people[1].talking) { $x } }; Check 'call: sees someone start talking' $r ("{0:n0} ms" -f ((Get-Date) - $t).TotalMilliseconds); Start-Sleep 5; Check 'call: still talking' ((Ask 'call' @{}).people[1].talking)
  [Fake]::Speak('2', $false); $r = Until 5 { $x = Ask 'call' @{}; if (-not $x.people[1].talking) { $x } }; Check 'call: and stop' $r
  $log = [Fake]::Log -join ' | '; Check 'call: signs in properly' ($log -match 'AUTHORIZE \| token .*grant_type=authorization_code&code=CODE1&redirect_uri=http%3A%2F%2Flocalhost' -and $log -match 'pong') $log
  $k = [IO.File]::ReadAllText("$d\discord-keys.txt"); Check 'call: keys are locked on disk' ($k -notmatch 'pretend-secret|RT2' -and ($k -split "`n").Count -ge 3)
  [Fake]::Channel = '88'; Start-Sleep 5; [Fake]::Speak('1', $true); $r = Until 4 { $x = Ask 'call' @{}; if ($x.people[0].talking) { $x } }; Check 'call: follows you to another channel' $r; [Fake]::Channel = ''; $r = Until 8 { $x = Ask 'call' @{}; if (-not @($x.people).Count) { $x } }; Check 'call: empty after leaving' ($r -and $r.state -eq 'ok')
  [Fake]::Channel = '77'; [Fake]::Log.Clear(); [Fake]::Drop(); $r = Until 40 { $x = Ask 'call' @{}; if ($x.state -eq 'ok' -and @($x.people).Count) { $x } }; $log = [Fake]::Log -join ' | '; Check 'call: reconnects without asking again' ($r -and $log -notmatch 'AUTHORIZE' -and $log -match 'grant_type=refresh_token&refresh_token=RT2') $log
  }
  # Storage
  $r = Ask 'storage' @{}; Check 'storage: answers straight away' ($null -ne $r.busy) ($r | ConvertTo-Json -Compress -Depth 4); $t = Get-Date; $r = Until 330 { $x = Ask 'storage' @{}; if (-not $x.busy) { $x } }; Check 'storage: finishes' (@($r.list).Count -ge 1) ("{0:n0} s {1}" -f ((Get-Date) - $t).TotalSeconds, ($r | ConvertTo-Json -Compress -Depth 4))
  $r = Ask 'storage' @{ do='open'; name='C:\Windows' }; Check 'storage: only opens what it listed' $r.error $r.error
  # PC to phone: finds the newest files, makes small pictures, and sends exact copies without holding anything up
  $vid = Join-Path ([Environment]::GetFolderPath('MyVideos')) 'Captures'; New-Item -ItemType Directory -Force $vid | Out-Null; $sh = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Screenshots'; New-Item -ItemType Directory -Force $sh | Out-Null
  $rnd = New-Object byte[] 60000000; (New-Object Random 5).NextBytes($rnd); [IO.File]::WriteAllBytes("$vid\Big clip & co.mp4", $rnd); $b.Save("$sh\Screenshot (1).png"); $hid = "$sh\hidden.png"; $b.Save($hid); (Get-Item $hid).Attributes = 'Hidden'
  $r = Ask 'out' @{ do='list'; places=@('videos','screenshots','downloads') }; $names = @($r.files | ForEach-Object name); Check 'phone files: found' ($names -contains 'Big clip & co.mp4' -and $names -contains 'Screenshot (1).png' -and $names -notcontains 'hidden.png') ($names -join ', ')
  Check 'phone files: only folders asked for' (@((Ask 'out' @{ do='list'; places=@('downloads','..\..','C:\Windows') }).files | Where-Object { $_.name -match 'clip|Screenshot' }).Count -eq 0); Check 'phone files: only listed ones' ((Ask 'out' @{ do='stat'; id='C:\Windows\win.ini' }).error)
  $vi = @($r.files | Where-Object { $_.kind -eq 'video' })[0].id; $pi = @($r.files | Where-Object { $_.kind -eq 'picture' })[0].id
  $w = Invoke-WebRequest 'http://127.0.0.1:8765/api/out' -Method Post -Headers @{ 'X-Key'=$key } -Body "{`"do`":`"pic`",`"id`":`"$pi`"}" -UseBasicParsing -TimeoutSec 20; $im = [Drawing.Image]::FromStream((New-Object IO.MemoryStream (, [byte[]]$w.Content))); $c = ([Drawing.Bitmap]$im).GetPixel([int]($im.Width / 2), [int]($im.Height / 2)); Check 'phone files: small picture' ($im.Width -ge 40 -and $im.Width -le 300 -and $c.R -gt 200 -and $c.G -lt 140) "$($im.Width)x$($im.Height) $c, $($w.Content.Length) bytes"
  $job = Start-Job { param($k, $i, $o) $t = [Diagnostics.Stopwatch]::StartNew(); $ProgressPreference = 'SilentlyContinue'; Invoke-WebRequest 'http://127.0.0.1:8765/api/out' -Method Post -Headers @{ 'X-Key'=$k } -Body "{`"do`":`"file`",`"id`":`"$i`"}" -UseBasicParsing -OutFile $o; $t.Elapsed.TotalSeconds } -ArgumentList $key, $vi, "$d\copy.mp4"
  $slow = 0; $end = (Get-Date).AddSeconds(60); while ($job.State -eq 'Running' -and (Get-Date) -lt $end) { $t = [Diagnostics.Stopwatch]::StartNew(); [void](Ask 'reopen' @{}); $slow = [Math]::Max($slow, $t.Elapsed.TotalMilliseconds); Start-Sleep -Milliseconds 100 }; $sec = Receive-Job $job -Wait
  Check 'phone files: exact copy' ((Get-FileHash "$d\copy.mp4").Hash -eq (Get-FileHash "$vid\Big clip & co.mp4").Hash) ("60 MB in {0:n1} s" -f $sec); Check 'phone files: buttons still answer' ($slow -lt 900) ("slowest {0:n0} ms" -f $slow)
  $lock = [IO.File]::Open("$vid\Big clip & co.mp4", 'Open', 'ReadWrite', 'ReadWrite'); $w = Invoke-WebRequest 'http://127.0.0.1:8765/api/out' -Method Post -Headers @{ 'X-Key'=$key } -Body "{`"do`":`"file`",`"id`":`"$vi`",`"from`":10,`"to`":19}" -UseBasicParsing -TimeoutSec 20; $lock.Close(); Check 'phone files: a part, while it is still open elsewhere' (($w.Content -join ',') -eq ($rnd[10..19] -join ','))
  # Which game is open
  $g = 'C:\Fake\steamapps\common\Pretend Game'; New-Item -ItemType Directory -Force $g | Out-Null; Copy-Item "$env:WINDIR\System32\notepad.exe" "$g\game.exe"; Copy-Item "$env:WINDIR\System32\en-US\notepad.exe.mui" (New-Item -ItemType Directory -Force "$g\en-US").FullName -ErrorAction SilentlyContinue; Rename-Item "$g\en-US\notepad.exe.mui" 'game.exe.mui' -ErrorAction SilentlyContinue; $q = Start-Process "$g\game.exe" -PassThru; $r = Until 15 { $x = Ask 'health' @{ quick=$true }; if ($x.game) { $x } }; Check 'game: noticed' ($r.game -eq 'Pretend Game') $r.game; Stop-Process -Id $q.Id -Force -ErrorAction SilentlyContinue; Start-Sleep 5; Check 'game: gone' (-not (Ask 'health' @{ quick=$true }).game)
  # Song
  Check 'song: nothing yet' (-not (Ask 'now' @{}).title)
  $e = Start-Process msedge -PassThru -ArgumentList "--no-first-run --autoplay-policy=no-user-gesture-required --user-data-dir=`"$d\edge`" --window-size=700,500 --app=`"file:///$($d -replace '\\', '/')/song.html`""
  $r = Until 25 { $x = Ask 'now' @{ pic=$true }; if ($x.title) { $x } }; Check 'song: name and band' ($r.title -eq 'Pretend Song' -and $r.artist -eq 'Test Band' -and $r.playing) "$($r.title) / $($r.artist) / $($r.playing)"; Start-Sleep 3; $r = Ask 'now' @{ pic=$true }; Check 'song: cover' ("$($r.pic)".Length -gt 200) "$("$($r.pic)".Length) characters"; $t = Get-Date; $r = Ask 'now' @{ pic=$true; have=$r.key }; Check 'song: cover only sent once' (-not $r.pic) ("{0:n0} ms" -f ((Get-Date) - $t).TotalMilliseconds)
  # Auto quiet, watched from outside the helper through its own list and the file it keeps
  $app = Until 15 { @((Ask 'sound' @{ do='list' }).apps | Where-Object { $_.name -match 'Edge' })[0] }; Check 'sound: sees the music' $app ($app | ConvertTo-Json -Compress)
  if ($app) {
    Add-Type -TypeDefinition ([regex]::Match([IO.File]::ReadAllText("$d\helper.ps1"), "(?s)\`$SndCode = @'\r?\n(.*?)\r?\n'@").Groups[1].Value)
    function Lv { $x = @([PCR.Snd]::Apps() | Where-Object { $_.name -match 'Edge' })[0]; if ($x) { $x.level } }
    [void](Ask 'sound' @{ do='app'; name=$app.name; level=80 }); Start-Sleep 1; Check 'quiet: starts at 80' ((Lv) -eq 80) (Lv)
    $talk = { param($s) Start-Process pwsh -PassThru -WindowStyle Hidden -ArgumentList "-NoProfile -Command `"(New-Object Media.SoundPlayer '$d\$s').PlaySync()`"" }
    $x = & $talk 'talk.wav'; $x.WaitForExit(); Start-Sleep 1; Check 'quiet: does nothing while off' ((Lv) -eq 80) (Lv)
    [void](Ask 'sound' @{ do='quiet'; on=$true }); Check 'quiet: on' ((Ask 'sound' @{ do='list' }).quiet)
    $x = & $talk 'talk.wav'; $r = Until 15 { if ((Lv) -le 26) { Lv } }; Check 'quiet: music goes down when someone talks' $r (Lv); $r = @((Ask 'sound' @{ do='list' }).apps | Where-Object { $_.name -eq $app.name })[0].level; Check 'quiet: your phone still shows the real level' ($r -eq 80) $r; Check 'quiet: keeps a note of it' (Test-Path "$d\quiet-levels.txt")
    $x.WaitForExit(); $r = Until 6 { if ((Lv) -eq 80) { Lv } }; Check 'quiet: and back up after' $r (Lv); Start-Sleep 1; Check 'quiet: note cleared' (-not (Test-Path "$d\quiet-levels.txt"))
    $x = & $talk 'ping.wav'; $x.WaitForExit(); Start-Sleep 1; Check 'quiet: silence is not talking' ((Lv) -eq 80) (Lv)
    $x = & $talk 'talk.wav'; [void](Until 15 { if ((Lv) -le 26) { 1 } }); [void](Ask 'sound' @{ do='app'; name=$app.name; level=55 }); $x.WaitForExit(); Start-Sleep 4; Check 'quiet: a level you set part way through stays' ((Lv) -eq 55) (Lv)
    [void](Ask 'sound' @{ do='app'; name=$app.name; level=70 }); Start-Sleep 1; $x = & $talk 'talk.wav'; [void](Until 15 { if ((Lv) -le 22) { 1 } }); $was = Lv; Stop-Process -Id $p.Id -Force; $x.WaitForExit(); Start-Sleep 1; $mid = Lv; $p = & $start; $r = Until 40 { if ((Lv) -eq 70) { Lv } }; Check 'quiet: put right after a crash' ($r -and $mid -lt 30) "was $was, left at $mid, now $(Lv)"
  }
  # The little window for the Discord keys
  $src = [IO.File]::ReadAllText("$d\helper.ps1"); Invoke-Expression ([regex]::Match($src, '(?s)function Show-DiscordSetup \{.*?\r?\n\}').Value); Show-DiscordSetup; [Windows.Forms.Application]::DoEvents(); $f = $script:RpcForm; $m = New-Object Drawing.Bitmap $f.Width, $f.Height; $f.DrawToBitmap($m, (New-Object Drawing.Rectangle 0, 0, $f.Width, $f.Height)); $m.Save("$PWD\discord-setup.png"); $f.Close(); Check 'setup window opens' $true
} catch { $script:bad++; Write-Host "STOPPED at line $($_.InvocationInfo.ScriptLineNumber): $_"
} finally { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; Get-Process msedge -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue; Write-Host '---- helper log'; Get-Content "$d\log.txt" -Tail 25 -ErrorAction SilentlyContinue | Write-Host }
if ($script:bad) { exit 1 }
