#!/usr/bin/env python3
"""Make a release: python3 tools/release.py "What changed" "Another change". Then commit and push."""
import hashlib, json, subprocess, sys
MAIN = ['helper.ps1', 'page.html', 'icon.png', 'addapps.ps1', 'games.ps1', 'pair.ps1', 'pair-template.html', 'pin.ps1', 'version.txt']
SERVER = ['server.py', 'page.html', 'icon.png', 'version.txt']
EXTRA = ['jarvis.py', 'jarvis-setup.ps1', 'jarvis-requirements.txt']  # fetched only by PCs that use Jarvis
git = lambda *a: subprocess.run(['git', *a], check=True, capture_output=True).stdout
if len(sys.argv) < 2: sys.exit(__doc__)
try: v = json.load(open('version.json'))['version'] + 1
except FileNotFoundError: v = 1
for d in ('main-pc/files/', 'server-pc/Server/'): open(d + 'version.txt', 'w').write(f'{v}\n')
git('add', '-A')
# Hash what GitHub will serve, which is the copy in git, not the file on disk (line endings can differ).
h = lambda p: hashlib.sha256(git('show', ':' + p)).hexdigest()
json.dump({'version': v, 'notes': sys.argv[1:], 'main': {n: h('main-pc/files/' + n) for n in MAIN}, 'server': {n: h('server-pc/Server/' + n) for n in SERVER}, 'extra': {n: h('main-pc/files/' + n) for n in EXTRA}}, open('version.json', 'w'), indent=1)
git('add', 'version.json'); print('Version', v)
