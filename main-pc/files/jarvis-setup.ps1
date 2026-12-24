# Sets Jarvis up in his own folder. Needs no admin rights and changes nothing outside that folder.
# Safe to run again: finished steps are skipped, and a broken download carries on where it stopped.
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
$Dir = $PSScriptRoot; $Base = Join-Path $Dir 'jarvis'; $Down = Join-Path $Base 'downloads'; $Models = Join-Path $Base 'models'; $Venv = Join-Path $Base 'env'
$Py = Join-Path $Venv 'Scripts\python.exe'; $Me = Join-Path $Dir 'jarvis.py'; $Reqs = Join-Path $Dir 'jarvis-requirements.txt'
[void](New-Item -ItemType Directory -Force $Down); [void](New-Item -ItemType Directory -Force $Models)
[IO.File]::WriteAllText((Join-Path $Base 'setup-pid.txt'), "$PID")
function Step([int]$pct, [string]$text) { try { [IO.File]::WriteAllText((Join-Path $Base 'setup.txt'), "$pct|$text") } catch {} }
function Note([string]$t) { Add-Content (Join-Path $Base 'setup-log.txt') ("{0:yyyy-MM-dd HH:mm:ss}  {1}" -f (Get-Date), $t) }
function Test-Sum($file, $want) {
  $sha = [Security.Cryptography.SHA256]::Create(); $s = [IO.File]::OpenRead($file)
  try { ([BitConverter]::ToString($sha.ComputeHash($s)) -replace '-', '') -eq $want } finally { $s.Dispose(); $sha.Dispose() }
}
function Get-Big([string]$url, [string]$file, [string]$want, [int]$from, [int]$to, [string]$text) {
  if (Test-Path $file) { if (Test-Sum $file $want) { return }; Remove-Item $file -Force }
  $part = "$file.part"
  for ($try = 1; ; $try++) {
    try {
      $have = [long]0; if ((Test-Path $part) -and $want) { $have = (Get-Item $part).Length; if (Test-Sum $part $want) { Move-Item $part $file -Force; return } }
      $r = [Net.WebRequest]::Create($url); $r.UserAgent = 'pc-remote'; $r.Timeout = 30000; $r.ReadWriteTimeout = 60000
      if ($have -gt 0) { $r.AddRange($have) }
      $w = $r.GetResponse()
      try {
        $more = [int]$w.StatusCode -eq 206; if (-not $more) { $have = 0 }
        $all = $have + $w.ContentLength; $mode = $(if ($more) { [IO.FileMode]::Append } else { [IO.FileMode]::Create })
        $out = New-Object IO.FileStream $part, $mode
        try {
          $in = $w.GetResponseStream(); $buf = New-Object byte[] 262144; $next = Get-Date
          while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
            $out.Write($buf, 0, $n); $have += $n
            if ((Get-Date) -ge $next) { $next = (Get-Date).AddSeconds(1); Step ($from + ($to - $from) * $have / $all) "$text, $([int]($have / 1MB)) of $([int]($all / 1MB)) MB" }
          }
        } finally { $out.Dispose() }
      } finally { $w.Close() }
      if ($all -gt 0 -and $have -ne $all) { throw 'It ended early.' }
      if (-not $want -or (Test-Sum $part $want)) { Move-Item $part $file -Force; return }
      Remove-Item $part -Force; throw 'It did not match its checksum.'
    } catch {
      Note "$url, try ${try}: $($_.Exception.Message)"
      if ("$($_.Exception.Message)" -match '416' -and (Test-Path $part)) { Remove-Item $part -Force }
      if ($try -ge 4) { throw 'A download stopped. Check the internet, then set him up again. It carries on where it stopped.' }
      Start-Sleep (4 * $try)
    }
  }
}
function Run([string]$exe, [string[]]$words, [int]$minutes, [string]$wrong) {
  $o = Join-Path $Base 'setup-out.txt'; $e = Join-Path $Base 'setup-err.txt'
  $line = ($words | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
  $q = Start-Process $exe $line -WindowStyle Hidden -PassThru -WorkingDirectory $Base -RedirectStandardOutput $o -RedirectStandardError $e
  $null = $q.Handle  # without this the exit code can't be read afterwards
  $ok = $q.WaitForExit($minutes * 60000); if ($ok) { $q.WaitForExit(); $ok = $q.ExitCode -eq 0 } else { Stop-Process -Id $q.Id -Force -ErrorAction SilentlyContinue }
  Note "$([IO.Path]::GetFileName($exe)) $($words[0..1] -join ' '): $(if ($ok) { 'ok' } else { 'failed' }) $((@(Get-Content $o, $e -Tail $(if ($ok) { 1 } else { 12 }) -ErrorAction SilentlyContinue)) -join ' | ')"
  if (-not $ok) { throw $wrong }
}
function Get-WakeWord([string]$url, [hashtable]$sums) {
  # The packing of this file can change, so what counts is that every file inside matches its checksum.
  $made = Join-Path $Models 'kws'; if (Test-Path $made) { return }
  $f = Join-Path $Down 'kws.tar.bz2'; $new = "$made.new"; foreach ($x in $f, "$f.part", $new) { if (Test-Path $x) { Remove-Item $x -Recurse -Force } }
  Get-Big $url $f '' 28 32 'Getting his wake word'; Step 32 'Unpacking'
  Run $Py @($Me, '--unpack', $f, $new) 20 'Jarvis could not unpack a file. Set him up again.'
  foreach ($n in $sums.Keys) { if (-not (Test-Path "$new\$n") -or -not (Test-Sum "$new\$n" $sums[$n])) { Note "$n does not match"; throw 'Jarvis got a file that has been changed, so he stopped. PC Remote needs an update to fix this.' } }
  Move-Item $new $made; Remove-Item $f -Force
}
try {
  Step 0 'Checking this PC'; [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  if ($env:PROCESSOR_ARCHITECTURE -ne 'AMD64') { throw 'Jarvis only works on normal 64-bit Windows PCs.' }
  foreach ($n in 'msvcp140.dll', 'vcruntime140_1.dll') { if (-not (Test-Path "$env:SystemRoot\System32\$n")) { throw 'This PC is missing a free Microsoft add-on. At the PC, install it from aka.ms/vs/17/release/vc_redist.x64.exe, then set him up again.' } }
  if ((New-Object IO.DriveInfo $Base.Substring(0, 1)).AvailableFreeSpace -lt 4GB) { throw "Jarvis needs about 4 GB free on drive $($Base.Substring(0, 1))." }
  # Everything uv does stays inside this folder.
  $env:UV_PYTHON_INSTALL_DIR = Join-Path $Base 'python'; $env:UV_CACHE_DIR = Join-Path $Base 'cache'; $env:UV_NO_CONFIG = '1'; $env:UV_PYTHON_INSTALL_BIN = '0'; $env:UV_PYTHON_INSTALL_REGISTRY = '0'
  foreach ($n in 'PYTHONPATH', 'PYTHONHOME', 'VIRTUAL_ENV', 'UV_INDEX_URL', 'UV_EXTRA_INDEX_URL', 'UV_DEFAULT_INDEX', 'UV_INDEX', 'UV_FIND_LINKS') { [Environment]::SetEnvironmentVariable($n, $null) }
  $mark = Join-Path $Base 'packages.txt'; $sum = (Get-FileHash $Reqs).Hash + ' py3.13'
  if (-not (Test-Path $Py) -or -not (Test-Path $mark) -or [IO.File]::ReadAllText($mark) -ne $sum) {
    $zip = Join-Path $Down 'uv.zip'; Get-Big 'https://github.com/astral-sh/uv/releases/download/0.14.0/uv-x86_64-pc-windows-msvc.zip' $zip '4599e5fcab7f4eb1c1524c2ead0a95f825971b5d32015cdc22477193b4b7e27f' 1 3 'Getting the installer'
    $uvd = Join-Path $Down 'uv'; if (Test-Path $uvd) { Remove-Item $uvd -Recurse -Force }; Expand-Archive $zip $uvd; $uv = Join-Path $uvd 'uv.exe'
    Step 3 'Getting Python, just for him'; if (Test-Path $Venv) { Remove-Item $Venv -Recurse -Force }
    Run $uv @('venv', '--python', '3.13', '--python-preference', 'only-managed', $Venv) 15 'Jarvis could not get Python. Check the internet, then set him up again.'
    Step 6 'Getting his parts, about 220 MB'
    Run $uv @('pip', 'install', '--python', $Py, '--require-hashes', '--only-binary', ':all:', '--default-index', 'https://pypi.org/simple', '-r', $Reqs) 45 'Jarvis could not get his parts. Check the internet, then set him up again.'
    [IO.File]::WriteAllText($mark, $sum)
  }
  $gh = 'https://github.com/k2-fsa/sherpa-onnx/releases/download'
  Get-WakeWord "$gh/kws-models/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01.tar.bz2" @{
    'encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx'='1e721676515bcd42a186979733981213c66c80db680e1cc582dfedf3be76e678'; 'decoder-epoch-12-avg-2-chunk-16-left-64.onnx'='f61ebd3eed3773a44d088d53dfae92dbb6aec4839f4dcaee2d402414741663a3'
    'joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx'='eae9da0c7e1e6c6a3f4cc42d167899c388f6c6701b94cb96320e4f55df79624c'; 'tokens.txt'='fd2ded4050a55d2b1578870ba8697d02371980217806b7558bd0a5cc60f3ba53' }
  Get-Big "$gh/asr-models/silero_vad.onnx" (Join-Path $Models 'silero_vad.onnx') '9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6' 33 34 'Getting his ears'
  # A fixed revision, so these can never change after they were tested.
  $asr = Join-Path $Models 'asr'; $new = "$asr.new"; $hf = 'https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8/resolve/84b478d541cdbf0c296a7ab5f1e20a6f8f998114'
  if (-not (Test-Path $asr)) {
    [void](New-Item -ItemType Directory -Force $new)
    Get-Big "$hf/encoder.int8.onnx" "$new\encoder.int8.onnx" '92a10bd9c23936ea0566c29f963bc57c2a5df4261b6a8921c39abea66557ca8b' 34 79 'Getting his ears'
    Get-Big "$hf/decoder.int8.onnx" "$new\decoder.int8.onnx" '4d097bae3bac5c96018d5293ba39f1b657296102b142affda40378f38b020f41' 79 80 'Getting his ears'
    Get-Big "$hf/joiner.int8.onnx" "$new\joiner.int8.onnx" '77a29f3e5ac7d37074e0af465391b80f314015d5b97f0f90c6c7767f1d56f428' 79 80 'Getting his ears'
    Get-Big "$hf/tokens.txt" "$new\tokens.txt" 'ec182b70dd42113aff6c5372c75cac58c952443eb22322f57bbd7f53977d497d' 79 80 'Getting his ears'
    Move-Item $new $asr
  }
  Step 80 'Getting his voice and testing it'
  Run $Py @($Me, '--setup') 40 'Jarvis did not pass his own test. Set him up again.'
  Copy-Item (Join-Path $Base 'setup-out.txt') (Join-Path $Base 'self-check.txt') -Force
  foreach ($d in $Down, (Join-Path $Base 'cache')) { if (Test-Path $d) { Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue } }
  Copy-Item (Join-Path $Dir 'version.txt') (Join-Path $Base 'ready.txt') -Force
  Note 'finished'; [IO.File]::WriteAllText((Join-Path $Base 'setup.txt'), 'done|')
} catch {
  $m = [string]$_.Exception.Message; Note "stopped at line $($_.InvocationInfo.ScriptLineNumber): $m"
  [IO.File]::WriteAllText((Join-Path $Base 'setup.txt'), "failed|$(if ($m -match '^(Jarvis|This PC|A download) ') { $m } else { 'Something went wrong. Set him up again. If it keeps happening, send Claude jarvis\setup-log.txt.' })")
} finally { Remove-Item (Join-Path $Base 'setup-pid.txt') -Force -ErrorAction SilentlyContinue }
