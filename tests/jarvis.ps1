# Sets Jarvis up for real on a Windows PC (GitHub's test machines have no microphone or speakers) and checks that he starts, copes and goes away again.
$ErrorActionPreference = 'Stop'
$d = [IO.Path]::GetFullPath((Join-Path $env:TEMP 'pcj')); New-Item -ItemType Directory -Force "$d\jarvis" | Out-Null; Copy-Item "$PSScriptRoot\..\main-pc\files\*" $d -Force
$key = 'ab' * 32; [IO.File]::WriteAllText("$d\key.txt", $key); [IO.File]::WriteAllText("$d\apps.json", '{"apps":[]}')
$script:bad = 0
function Check($name, $ok, $info = '') { Write-Host ("{0}  {1}  {2}" -f $(if ($ok) { 'PASS' } else { $script:bad++; 'FAIL' }), $name, $info) }
function J($body) { try { (Invoke-WebRequest 'http://127.0.0.1:8765/api/jarvis' -Method Post -Headers @{ 'X-Key'=$key } -Body (ConvertTo-Json $body -Compress) -UseBasicParsing -TimeoutSec 60).Content | ConvertFrom-Json } catch { $null } }
function Wait-For($seconds, $test) { $end = (Get-Date).AddSeconds($seconds); while ((Get-Date) -lt $end) { $r = J @{ do='state' }; if ($r -and (& $test $r)) { return $r }; Start-Sleep 1 }; J @{ do='state' } }
Add-Type -Namespace T -Name W -MemberDefinition '[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow(); [DllImport("user32.dll")] public static extern void keybd_event(byte k, byte s, uint f, UIntPtr e); [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h); public delegate bool P(IntPtr h, IntPtr l); [DllImport("user32.dll")] public static extern bool EnumWindows(P p, IntPtr l); [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint p); [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, int[] r); public static string Seen(uint pid) { string s = ""; EnumWindows(delegate(IntPtr h, IntPtr l) { uint q; GetWindowThreadProcessId(h, out q); if (q == pid && IsWindowVisible(h)) { int[] r = new int[4]; GetWindowRect(h, r); s += string.Join(",", r) + " "; } return true; }, IntPtr.Zero); return s; }'
function Seen { [T.W]::Seen([uint32](Get-Content "$d\jarvis\pid.txt")) }
function Shot { Add-Type -AssemblyName System.Windows.Forms, System.Drawing; $b = [Windows.Forms.Screen]::PrimaryScreen.Bounds; $m = New-Object Drawing.Bitmap $b.Width, $b.Height; $g = [Drawing.Graphics]::FromImage($m); $g.CopyFromScreen(0, 0, 0, 0, $m.Size); $m.Save("$PWD\jarvis-window.png"); "$($b.Width)x$($b.Height)" }
function Press { foreach ($k in 0x11, 0x12, 0x4A) { [T.W]::keybd_event($k, 0, 0, [UIntPtr]::Zero) }; foreach ($k in 0x4A, 0x12, 0x11) { [T.W]::keybd_event($k, 0, 2, [UIntPtr]::Zero) } }
function Mine { @(Get-Process | Where-Object { $_.Path -and $_.Path.StartsWith("$d\jarvis\", 'OrdinalIgnoreCase') }) }
try {
  # As if the PC had been turned off part way through setting up: the helper should carry on by itself.
  [IO.File]::WriteAllText("$d\jarvis.json", '{"url":"http://127.0.0.1:8770","key":"' + ('cd' * 16) + '"}'); [IO.File]::WriteAllText("$d\jarvis\setup.txt", '10|Part way')
  $t = Get-Date; $p = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$d\helper.ps1`""
  $r = Wait-For 60 { param($r) $r.busy }; Check 'carries on setting up by itself' $r.busy $r.step
  $r = Wait-For 1300 { param($r) $r.ready -or $r.failed }; Check 'set up' $r.ready ("{0:n0} s  {1}" -f ((Get-Date) - $t).TotalSeconds, $r.failed)
  Write-Host "---- setup log"; Get-Content "$d\jarvis\setup-log.txt" | Write-Host; Get-Content "$d\jarvis\self-check.txt" -ErrorAction SilentlyContinue | Write-Host
  if (-not $r.ready) { throw 'not set up' }
  Write-Host ("size on disk: {0:n1} GB" -f ((Get-ChildItem "$d\jarvis" -Recurse -File | Measure-Object Length -Sum).Sum / 1GB))
  $t = Get-Date; $r = Wait-For 120 { param($r) $r.on -and $r.state -match '^ready' }; Check 'started by the helper' ($r.on -and $r.state -match '^ready') ("{0:n0} s  {1}" -f ((Get-Date) - $t).TotalSeconds, $r.state)
  Write-Host ("memory: {0:n0} MB" -f ((Mine | Measure-Object WorkingSet64 -Sum).Sum / 1MB)); Check 'not listening to begin with' (-not $r.listen)
  $note = Start-Process notepad.exe -PassThru; Start-Sleep 4; $front = [T.W]::GetForegroundWindow(); Press; for ($i = 0; $i -lt 50 -and -not (Seen); $i++) { Start-Sleep -Milliseconds 100 }; Write-Host "window after about $($i * 100) ms"; Start-Sleep -Milliseconds 300
  $w = Seen; $size = Shot; Check 'shortcut shows his window' ([bool]$w) "$w on $size"; Check 'without taking over the keyboard' ($front -eq [T.W]::GetForegroundWindow())
  Start-Sleep 8; $r = J @{ do='state' }; Check 'copes with no microphone' $r.on $r.state; Check 'and hides again' (-not (Seen))
  [IO.File]::WriteAllText("$d\jarvis-wake.txt", 'yes'); Start-Sleep 12; $r = J @{ do='state' }; Check 'copes when listening is on too' ($r.on -and $r.listen) $r.state
  $r = J @{ do='deaf' }; Check 'listening turned off remotely' (-not $r.listen)
  # With a pretend sound card, say something to him for real and check that it comes back out as a request.
  $snd = (Invoke-WebRequest 'http://127.0.0.1:8765/api/sound' -Method Post -Headers @{ 'X-Key'=$key } -Body '{"do":"list"}' -UseBasicParsing).Content | ConvertFrom-Json
  Write-Host "speakers: $(($snd.devices | ForEach-Object { $_.name }) -join ', ')"
  if (@($snd.devices).Count) {
    $py = "$d\jarvis\env\Scripts\python.exe"
    [IO.File]::WriteAllText("$d\srv.py", @"
import http.server, json, sys, time
sent = []; told = [0]
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(s):
        b = s.rfile.read(int(s.headers['Content-Length'])); r = {'say': 'Opened Siege.'}
        if s.path == '/api/news': told[0] += 1; r = {'news': ['Your download is done.'] if told[0] == 3 else [], 'follow': True}
        elif s.path == '/api/task' and b'where' in b: r = {'id': 'a', 'done': True, 'box': [300, 500, 180, 40], 'say': 'It is right here.'}; open(r'$d\task.txt', 'wb').write(b)
        elif s.path == '/api/look': r = {'say': 'It is a test.'}; open(r'$d\look.png', 'wb').write(b)
        else: open(r'$d\asked.txt', 'a').write(s.path + ' ' + b.decode() + '\n')
        o = json.dumps(r).encode(); s.send_response(200); s.send_header('Content-Length', str(len(o))); s.end_headers(); s.wfile.write(o)
    def log_message(s, *a): pass
http.server.ThreadingHTTPServer(('127.0.0.1', 8770), H).serve_forever()
"@)
    [IO.File]::WriteAllText("$d\say.py", @"
import sys, wave, numpy as np; sys.path.insert(0, r'$d'); import jarvis as J
v = J.Voice()
for i, t in enumerate(('Jarvis, open Siege.', 'Jarvis, what does this error mean?', 'Jarvis, show me where the settings button is.')):
    a = np.concatenate([np.zeros(v.rate), v.make(t), np.zeros(v.rate)]); w = wave.open(rf'$d\say{i}.wav', 'wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(v.rate); w.writeframes((np.clip(a, -1, 1) * 30000).astype('int16').tobytes()); w.close()
p = J.screen_png(); open(r'$d\mine.png', 'wb').write(p); print('screen picture', len(p))
"@)
    $sv = Start-Process $py "`"$d\srv.py`"" -PassThru -WindowStyle Hidden; $ErrorActionPreference = 'Continue'; & $py "$d\say.py" 2>&1 | Where-Object { "$_" -match 'screen picture|Error' } | ForEach-Object { Write-Host "$_" }; $ErrorActionPreference = 'Stop'
    Copy-Item "$d\mine.png" "$PWD\screen.png" -ErrorAction SilentlyContinue
    [IO.File]::WriteAllText("$d\jarvis-wake.txt", 'yes'); [IO.File]::WriteAllText("$d\jarvis-look.txt", 'yes'); Start-Sleep 25; $r = J @{ do='state' }; Check 'uses the pretend microphone' ($r.state -eq 'ready') $r.state
    $pl = New-Object Media.SoundPlayer "$d\say0.wav"; $t = Get-Date; $pl.PlaySync(); for ($i = 0; $i -lt 60 -and -not (Test-Path "$d\asked.txt"); $i++) { Start-Sleep -Milliseconds 200 }
    Check 'heard "Jarvis, open Siege" through the microphone' ((Test-Path "$d\asked.txt") -and (Get-Content "$d\asked.txt" -Raw) -match '(?i)open siege') "$(Get-Content "$d\asked.txt" -ErrorAction SilentlyContinue)"
    Start-Sleep 12; $pl = New-Object Media.SoundPlayer "$d\say1.wav"; $pl.PlaySync(); for ($i = 0; $i -lt 80 -and -not (Test-Path "$d\look.png"); $i++) { Start-Sleep -Milliseconds 200 }; Check 'sent a picture when asked about the screen' (Test-Path "$d\look.png")
    # hold Ctrl+Alt+D and talk, with a text box in front
    [IO.File]::WriteAllText("$d\box.ps1", "Add-Type -AssemblyName System.Windows.Forms; `$w = New-Object Windows.Forms.Form; `$w.Text = 'Notes test'; `$w.TopMost = `$true; `$t = New-Object Windows.Forms.TextBox; `$t.Multiline = `$true; `$t.Dock = 'Fill'; `$t.Add_TextChanged({ [IO.File]::WriteAllText('$d\box.txt', `$t.Text) }); `$w.Controls.Add(`$t); `$w.Add_Shown({ `$w.Activate(); `$t.Focus() }); [void]`$w.ShowDialog()")
    Copy-Item "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" "$d\noteapp.exe" -Force; Start-Sleep 12; $nn = Start-Process "$d\noteapp.exe" -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$d\box.ps1`""; Start-Sleep 7
    Add-Type -Namespace T -Name Fg -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h); [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string c, string t);'
    [T.W]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero); [T.W]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero); $hb = [T.Fg]::FindWindow([NullString]::Value, 'Notes test'); [void][T.Fg]::SetForegroundWindow($hb); Start-Sleep 1; $asked = "$(Get-Content "$d\asked.txt" -Raw -ErrorAction SilentlyContinue)"
    foreach ($k in 0x11, 0x12, 0x44) { [T.W]::keybd_event($k, 0, 0, [UIntPtr]::Zero) }; Start-Sleep -Milliseconds 900; (New-Object Media.SoundPlayer "$d\say1.wav").PlaySync(); Copy-Item "$PWD\jarvis-window.png" "$PWD\keep.png"; [void](Shot); Move-Item "$PWD\jarvis-window.png" "$PWD\dictate.png" -Force; Move-Item "$PWD\keep.png" "$PWD\jarvis-window.png"; foreach ($k in 0x44, 0x12, 0x11) { [T.W]::keybd_event($k, 0, 2, [UIntPtr]::Zero) }; Start-Sleep 7
    $txt = "$(Get-Content "$d\box.txt" -Raw -ErrorAction SilentlyContinue)"; Check 'dictation typed what was said' ($txt -match '(?i)what does this error mean') "[$txt] in front: $([T.W]::GetForegroundWindow() -eq $hb)"; Check 'and sent it nowhere' ("$(Get-Content "$d\asked.txt" -Raw -ErrorAction SilentlyContinue)" -eq $asked)
    Stop-Process -Id $nn.Id -Force; Get-Content "$d\jarvis\jarvis-log.txt" -Tail 4 -ErrorAction SilentlyContinue | Write-Host
    # the ring around the thing to press
    [IO.File]::WriteAllText("$d\jarvis-click.txt", 'yes'); Start-Sleep 14; $front = [T.W]::GetForegroundWindow(); $pl = New-Object Media.SoundPlayer "$d\say2.wav"; $pl.PlaySync(); for ($i = 0; $i -lt 80 -and -not (Test-Path "$d\task.txt"); $i++) { Start-Sleep -Milliseconds 100 }
    Copy-Item "$PWD\jarvis-window.png" "$PWD\first.png"; Start-Sleep -Milliseconds 1500; [void](Shot); Move-Item "$PWD\jarvis-window.png" "$PWD\ring.png" -Force; Move-Item "$PWD\first.png" "$PWD\jarvis-window.png" -Force
    $m = New-Object Drawing.Bitmap "$PWD\ring.png"; $c = $m.GetPixel(390, 495); $c2 = $m.GetPixel(390, 520); $m.Dispose(); Check 'draws a ring around the button' ($c.G -gt 150 -and $c.G -gt $c.R + 30) "edge $c middle $c2"; Check 'without taking over the keyboard' ($front -eq [T.W]::GetForegroundWindow())
    # can he press something that is under his own panel?
    Start-Sleep 6; Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase; Press; for ($i = 0; $i -lt 50 -and -not (Seen); $i++) { Start-Sleep -Milliseconds 100 }; Start-Sleep -Milliseconds 900
    $under = [Windows.Automation.AutomationElement]::FromPoint((New-Object Windows.Point 512, 60)); $mine2 = [int](Get-Content "$d\jarvis\pid.txt"); Check 'things under his panel can still be found' ($under.Current.ProcessId -ne $mine2) "$($under.Current.ClassName) $($under.Current.Name)"; Start-Sleep 8
    # one app's volume
    Start-Sleep 6; $loop = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList '-NoProfile -Command "$p = New-Object Media.SoundPlayer C:\Windows\Media\Alarm01.wav; $p.PlayLooping(); Start-Sleep 40"'; Start-Sleep 6
    function Snd($b) { try { (Invoke-WebRequest 'http://127.0.0.1:8765/api/sound' -Method Post -Headers @{ 'X-Key'=$key } -Body (ConvertTo-Json $b -Compress) -UseBasicParsing).Content | ConvertFrom-Json } catch { Write-Host "sound: $_" } }
    $a = (Snd @{ do='list' }).apps; Write-Host "apps with sound: $(($a | ForEach-Object { "$($_.name) $($_.level)" }) -join ', ')"; $n = ($a | Where-Object { $_.name -match 'PowerShell' } | Select-Object -First 1).name
    [void](Snd @{ do='app'; name=$n; level=40 }); $x = (Snd @{ do='list' }).apps | Where-Object { $_.name -eq $n }; Check 'turned one app down' ($x.level -eq 40) "$n $($x.level)"
    [void](Snd @{ do='app'; name=$n; mute=$true }); $x = (Snd @{ do='list' }).apps | Where-Object { $_.name -eq $n }; Check 'muted one app' ($x.muted -eq $true)
    $dv = (Snd @{ do='list' }).devices; Check 'switched speakers' ((Snd @{ do='device'; id=$dv[-1].id }).ok -eq $true -and ((Snd @{ do='list' }).devices | Where-Object { $_.on }).id -eq $dv[-1].id) $dv[-1].name
    Stop-Process -Id $loop.Id, $sv.Id -Force -ErrorAction SilentlyContinue; Remove-Item "$d\jarvis-wake.txt" -ErrorAction SilentlyContinue
    New-Item 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' -Force | New-ItemProperty -Name HideFirstRunExperience -Value 1 -PropertyType DWord -Force | Out-Null; Stop-Process -Name notepad -ErrorAction SilentlyContinue
    try { $s1 = (Invoke-WebRequest 'http://127.0.0.1:8765/api/site' -Method Post -Headers @{ 'X-Key'=$key } -Body '{"url":"https://claude.ai/","how":"left"}' -UseBasicParsing).Content; $s2 = (Invoke-WebRequest 'http://127.0.0.1:8765/api/site' -Method Post -Headers @{ 'X-Key'=$key } -Body '{"url":"https://gemini.google.com/","how":"right"}' -UseBasicParsing).Content; Write-Host "sites: $s1 $s2" } catch { Write-Host "sites: $_" }
    Start-Sleep 20; Copy-Item "$PWD\jarvis-window.png" "$PWD\first.png"; [void](Shot); Move-Item "$PWD\jarvis-window.png" "$PWD\sides.png" -Force; Move-Item "$PWD\first.png" "$PWD\jarvis-window.png"
    Get-Process msedge, chrome -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  }
  Mine | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep 2; $r = Wait-For 90 { param($r) $r.on -and $r.state -match '^ready' }; Check 'comes back after a crash' ($r.on -and $r.state -match '^ready') $r.state
  Check 'only one of him' ((Mine | Where-Object { $_.ProcessName -match 'python' }).Count -le 2) ((Mine | ForEach-Object { $_.ProcessName }) -join ' ')
  Write-Host '---- his log'; Get-Content "$d\jarvis\jarvis-log.txt" -Tail 8 -ErrorAction SilentlyContinue | Write-Host
  $r = J @{ do='remove' }; Check 'removed' ($r -and -not $r.ready -and -not $r.on); Start-Sleep 25; Check 'files gone' (@(Get-ChildItem $d -Directory -Filter 'jarvis*').Count -eq 0) ((Get-ChildItem $d -Directory).Name -join ' '); Check 'nothing left running' ((Mine).Count -eq 0)
  Stop-Process -Id $note.Id -Force -ErrorAction SilentlyContinue
} catch { $script:bad++; Write-Host "STOPPED at line $($_.InvocationInfo.ScriptLineNumber): $_"
} finally { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; Write-Host '---- helper log'; Get-Content "$d\log.txt" -Tail 15 -ErrorAction SilentlyContinue | Write-Host }
if ($script:bad) { exit 1 }

