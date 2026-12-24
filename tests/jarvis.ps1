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
  Mine | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep 2; $r = Wait-For 90 { param($r) $r.on -and $r.state -match '^ready' }; Check 'comes back after a crash' ($r.on -and $r.state -match '^ready') $r.state
  Check 'only one of him' ((Mine | Where-Object { $_.ProcessName -match 'python' }).Count -le 2) ((Mine | ForEach-Object { $_.ProcessName }) -join ' ')
  Write-Host '---- his log'; Get-Content "$d\jarvis\jarvis-log.txt" -Tail 8 -ErrorAction SilentlyContinue | Write-Host
  $r = J @{ do='remove' }; Check 'removed' ($r -and -not $r.ready -and -not $r.on); Start-Sleep 25; Check 'files gone' (@(Get-ChildItem $d -Directory -Filter 'jarvis*').Count -eq 0) ((Get-ChildItem $d -Directory).Name -join ' '); Check 'nothing left running' ((Mine).Count -eq 0)
  Stop-Process -Id $note.Id -Force -ErrorAction SilentlyContinue
} catch { $script:bad++; Write-Host "STOPPED at line $($_.InvocationInfo.ScriptLineNumber): $_"
} finally { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; Write-Host '---- helper log'; Get-Content "$d\log.txt" -Tail 15 -ErrorAction SilentlyContinue | Write-Host }
if ($script:bad) { exit 1 }

