#!/usr/bin/env python3
"""PC Remote server. Wakes the main PC, passes button presses to its helper, looks after this PC. Standard library only."""
import hashlib, http.server, ipaddress, json, os, re, secrets, shutil, socket, subprocess, threading, time, urllib.error, urllib.request, hmac

DIR = os.path.dirname(os.path.abspath(__file__))
CFG = os.path.join(DIR, 'config.json')
TEST = bool(os.environ.get('PCREMOTE_TEST'))
NETS = [ipaddress.ip_network(n) for n in ('127.0.0.0/8', '10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', '100.64.0.0/10')]
lock = threading.RLock()
cfg = json.load(open(CFG))
KEY = cfg['server_key']
WAIT = int(os.environ.get('PCREMOTE_WAIT', 600))
job = {'id': 0, 'text': '', 'busy': False}
seen = {'at': 0, 'data': None}

if not cfg.get('ntfy'): cfg['ntfy'] = 'pcremote-' + secrets.token_hex(12)

def save():
    with lock:
        tmp = CFG + '.tmp'
        with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), 'w') as f:
            json.dump(cfg, f, indent=1)
        os.replace(tmp, CFG)

class Offline(Exception): pass
class Refused(Exception): pass

UPDATE_URL = os.environ.get('PCREMOTE_UPDATE_URL', 'https://raw.githubusercontent.com/Stxrmoni/pc-remote/main')
UPDATABLE = {'server.py', 'page.html', 'icon.png', 'version.txt'}
latest = {'at': 0, 'data': None}
def number(name):
    try: return int(open(os.path.join(DIR, name)).read())
    except (OSError, ValueError): return 0
VERSION = number('version.txt')

def fetch(path):
    with urllib.request.urlopen(f'{UPDATE_URL}/{path}', timeout=10) as r: return r.read(5_000_000)

def check(fresh=False):
    if fresh or not latest['data'] or time.time() - latest['at'] > 3600:
        try: latest.update(data=json.loads(fetch('version.json')), at=time.time())
        except (OSError, ValueError): raise ValueError('Could not check for updates.')
    return latest['data']

def update_info(fresh=False):
    l, main = check(fresh), (seen['data'] or {}).get('version')
    old = l['version'] > VERSION or (main is not None and l['version'] > main and cfg.get('approved') != l['version'])
    return {'current': VERSION, 'latest': l['version'], 'available': old, 'notes': l.get('notes', [])}

def update():
    """Only from the fixed GitHub address, only when asked, and only if every file matches its listed hash."""
    l = check(True); v = l['version']
    if v > VERSION:
        files = {}
        if not {'server.py', 'version.txt'} <= set(l['server']) <= UPDATABLE: raise ValueError('Unexpected files in the update.')
        for n, h in l['server'].items():
            try: files[n] = fetch('server-pc/Server/' + n)
            except OSError: raise ValueError('The download failed. Nothing was changed.')
            if hashlib.sha256(files[n]).hexdigest() != h.lower(): raise ValueError('The update is still being published. Try again in 5 minutes.')
        compile(files['server.py'], 'server.py', 'exec')
        back = os.path.join(DIR, 'previous'); shutil.rmtree(back, ignore_errors=True); os.mkdir(back)
        for n in files:
            p = os.path.join(DIR, n)
            if os.path.exists(p): shutil.copy2(p, back)
        for n, b in files.items():
            with open(os.path.join(DIR, n + '.new'), 'wb') as f: f.write(b)
        for n in files: os.replace(os.path.join(DIR, n + '.new'), os.path.join(DIR, n))
        with open(os.path.join(DIR, 'update-pending'), 'w') as f: f.write(str(v))
    cfg['approved'] = v; save()
    if v > VERSION: threading.Timer(1.5, lambda: os._exit(0)).start()
    main = (seen['data'] or {}).get('version')
    if v <= VERSION and (main is None or main >= v): return 'Already up to date.' if main is not None else 'The server is up to date. Your main PC will update when it is next on.'
    return 'Updating. This takes about a minute.' if main is not None else 'Updating the server. Your main PC will update when it is next on.'

tried = {'at': 0}
def update_main(d):
    """After you approve an update, pass it on to the main PC once it is on."""
    v = cfg.get('approved', 0)
    if not v or v > VERSION or d.get('version') is None or d['version'] >= v or d.get('updateFailed') == v or time.time() - tried['at'] < 300: return
    tried['at'] = time.time()
    try: helper('update', {}, timeout=60)
    except (Offline, Refused, ValueError): pass

def helper(path, body=None, timeout=3):
    """Call the main PC helper. If its address changed, look it up by name."""
    def go(ip):
        r = urllib.request.Request(f'http://{ip}:{cfg.get("port", 8765)}/api/{path}', json.dumps(body).encode() if body is not None else None, {'X-Key': cfg['main_key']})
        with urllib.request.urlopen(r, timeout=timeout) as x:
            return json.load(x)
    try:
        return go(cfg['main_ip'])
    except urllib.error.HTTPError as e:
        try: m = json.load(e).get('error')
        except (ValueError, OSError, AttributeError): m = None
        raise Refused(m or 'The main PC refused that request.') from e
    except (OSError, ValueError):
        pass
    if body is None and cfg.get('main_name'):
        try:
            ip = socket.getaddrinfo(cfg['main_name'] + '.local', None, socket.AF_INET)[0][4][0]
            if ip != cfg['main_ip']:
                d = go(ip); cfg['main_ip'] = ip; save(); return d
        except (OSError, ValueError):
            pass
    raise Offline('Your main PC is off or not reachable.')

def notify(text, title='PC Remote'):
    """Free phone alerts through ntfy.sh. No app names or file names are sent."""
    if not cfg.get('alerts'): return
    def go():
        try:
            u = os.environ.get('PCREMOTE_NTFY', 'https://ntfy.sh') + '/' + cfg['ntfy']
            urllib.request.urlopen(urllib.request.Request(u, text.encode(), {'Title': title}), timeout=10).close()
        except OSError: pass
    threading.Thread(target=go, daemon=True).start()

def watch(old, d, away):
    if away > 60 and not job['busy']: notify('Your main PC is on.')
    if old:
        if d.get('downloads', 0) > old.get('downloads', 0): notify('A download finished on your main PC.')
        t = (d.get('night') or {}).get('text', '')
        if t.startswith('Not shut down') and t != (old.get('night') or {}).get('text'): notify('Your PC was not shut down because an app is still open.')

def watch_server():
    try:
        if float(open('/proc/uptime').read().split()[0]) < 600: time.sleep(20); notify('The server PC restarted.')
    except (OSError, ValueError): pass
    told = {}
    while True:
        s = stats()
        for k, bad, t in (('disk', s.get('disk', 0) >= 90, 'The server PC is nearly out of storage.'), ('temp', s.get('temp', 0) >= 85, 'The server PC is running hot.')):
            if bad and time.time() - told.get(k, 0) > 6 * 3600: told[k] = time.time(); notify(t)
        time.sleep(60)

def learn_mac():
    try:
        out = subprocess.run(['ip', 'neigh', 'show', cfg['main_ip']], capture_output=True, text=True, timeout=3).stdout
        m = re.search(r'lladdr ([0-9a-f:]{17})', out)
        if m and m[1] != cfg.get('main_mac'):
            cfg['main_mac'] = m[1]; save()
    except (OSError, subprocess.SubprocessError):
        pass

def poll():
    """Keep checking the main PC in the background so the page never waits on it."""
    n, last, prev = 0, time.time(), None
    while True:
        try:
            d = helper('status', timeout=2)
            watch(prev, d, time.time() - last); last, prev = time.time(), d
            with lock:
                seen.update(at=time.time(), data=d)
                if [d['apps'], d['groups']] != [cfg.get('apps'), cfg.get('groups')]:
                    cfg['apps'], cfg['groups'] = d['apps'], d['groups']; save()
            update_main(d)
            if n % 30 == 0: learn_mac()
            n += 1
        except (Offline, Refused, ValueError, KeyError):
            seen['data'] = None
        time.sleep(2)

def online(): return seen['data'] is not None

def wake():
    mac = re.sub('[^0-9a-fA-F]', '', cfg.get('main_mac', ''))
    if len(mac) != 12: raise ValueError('The main PC MAC address is missing. Add it in Settings.')
    pkt = b'\xff' * 6 + bytes.fromhex(mac) * 16
    dests = {'255.255.255.255', re.sub(r'\d+$', '255', cfg['main_ip'])}
    if TEST: dests = {'127.0.0.1'}
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        for d in dests:
            for port in ((9999,) if TEST else (7, 9)):
                try: s.sendto(pkt, (d, port))
                except OSError: pass

def names(ids): return [a['name'] for a in cfg.get('apps', []) if a['id'] in ids]

def launch(ids):
    r = helper('launch', {'apps': ids}, timeout=25)
    t = 'Opened ' + ', '.join(r['opened']) + '.' if r['opened'] else ''
    if r['failed']: t += ' Did not open: ' + ', '.join(r['failed']) + '.'
    return t.strip() or 'Nothing to open.'

def start(ids):
    """Open apps now, or wake the PC first and open them once it is signed in."""
    known = {a['id'] for a in cfg.get('apps', [])}
    ids = [i for i in ids if i in known][:20]
    if online(): return launch(ids) if ids else 'Your PC is already on.'
    wake()
    with lock:
        job['id'] += 1; me = job['id']; job.update(busy=True, text='Waking your PC...')
    def run():
        end, last = time.time() + WAIT, time.time()
        while time.time() < end and job['id'] == me:
            if online():
                try: t = 'PC is on. ' + (launch(ids) if ids else '')
                except (Offline, Refused, ValueError) as e: t = f'PC is on, but the apps did not open: {e}'
                break
            if time.time() - last > 15 and time.time() < end - WAIT + 90: wake(); last = time.time()
            time.sleep(1)
        else: t = 'Your PC did not respond. It may not have woken, or is waiting for you to sign in.'
        with lock:
            if job['id'] != me: return
            job.update(busy=False, text=t.strip())
        notify('Your PC is ready.' if t.startswith('PC is on. ') and 'Did not' not in t else 'Your PC is on, but check PC Remote: something did not open.' if t.startswith('PC is on') else 'Your PC did not turn on.')
    threading.Thread(target=run, daemon=True).start()
    n = names(ids)
    return 'Turning on your PC' + (', then opening ' + ', '.join(n) if n else '') + '.'

FILLER = {'app', 'the', 'desktop', 'for', 'windows', 'google', 'microsoft'}
def words(t): return re.sub(r'[^a-z0-9 ]', ' ', t.lower()).split()
PLAIN = set('a an and also at be can could do for from get go going home i id im in into it just like ll load launch lets m me my now of ok on onto open or pc computer please put re ready run s so some start switch that the then this to turn up wake want way when with would you your boot power heading coming hey thanks'.split())
def leftover(t):
    """Words that neither named something nor were filler, so the AI should look at them."""
    return [w for w in t.split() if w != '|' and w not in PLAIN]

def find(text):
    """Match app names, launch buttons and nicknames in plain speech. Longest names win."""
    t = ' ' + ' '.join(words(text)) + ' '
    opts = []
    for a in cfg.get('apps', []):
        w = words(a['name']); opts.append((' '.join(w), [a['id']]))
        if len(w) > 1: opts.append((' '.join(x for x in w if x not in FILLER), [a['id']]))
    for g in cfg.get('groups', []): opts.append((' '.join(words(g['name'])), g['apps']))
    for k, v in cfg.get('nicknames', {}).items(): opts.append((' '.join(words(k)), [v]))
    ids = []
    for n, i in sorted(opts, key=lambda o: -len(o[0])):
        if n and f' {n} ' in t:
            t = t.replace(f' {n} ', ' | '); ids += [x for x in i if x not in ids]
    return ids, t

ACTS = {'turn_on': '', 'shut_down': 'shutdown', 'restart': 'restart', 'done_for_the_night': 'night', 'lock': 'lock', 'sleep': 'sleep', 'mute': 'mute', 'louder': 'volup', 'quieter': 'voldown'}
ASKS = {'shutdown': 'Shut down your main PC?', 'restart': 'Restart your main PC?', 'night': 'Close your apps and shut down?'}
PROVIDERS = [  # tried in order; all free
    {'name': 'Groq', 'url': 'https://api.groq.com/openai/v1', 'model': 'openai/gpt-oss-120b', 'key': 'groq_key', 'strict': True},
    {'name': 'OVHcloud', 'url': 'https://oai.endpoints.kepler.ai.cloud.ovh.net/v1', 'model': 'Qwen3.8-27B', 'key': None, 'strict': False},
    {'name': 'OVHcloud', 'url': 'https://oai.endpoints.kepler.ai.cloud.ovh.net/v1', 'model': 'gpt-oss-120b', 'key': None, 'strict': False},
]
def providers():
    c = cfg.get('ai') or {}
    return [p for p in PROVIDERS if c.get('on') and (not p['key'] or c.get(p['key']))]

def ai(text):
    """Ask a free online AI. It can only choose from the approved names below, and its answer is checked."""
    opts = {a['name']: [a['id']] for a in cfg.get('apps', [])}
    opts.update({'button: ' + g['name']: g['apps'] for g in cfg.get('groups', [])})
    nick = '; '.join(f'"{k}" means {n[0]}' for k, v in cfg.get('nicknames', {}).items() if (n := names([v])))
    schema = {'type': 'object', 'required': ['open', 'action'], 'additionalProperties': False, 'properties': {
        'open': {'type': 'array', 'items': {'type': 'string', 'enum': list(opts) or ['none']}}, 'action': {'type': 'string', 'enum': ['none', *ACTS]}}}
    sysm = ('You control a home PC. For the request, pick what to open and at most one action. Pick only things that clearly fit it. '
            'People use slang and short names: r6 is Rainbow Six Siege, vc is a Discord voice channel, a sesh is a gaming session. '
            'Respect "do not". If nothing fits, use an empty list and "none". The PC wakes by itself if something is opened. '
            'Reply with only JSON like {"open": ["exact name"], "action": "none"}. '
            f'Things you can open: {json.dumps(list(opts))}. Actions: {json.dumps(["none", *ACTS])}. ' + (nick and 'Nicknames: ' + nick))
    for p in providers():
        body = {'model': p['model'], 'temperature': 0, 'max_tokens': 1000, 'messages': [{'role': 'system', 'content': sysm}, {'role': 'user', 'content': text}]}
        if p['strict']: body['response_format'] = {'type': 'json_schema', 'json_schema': {'name': 'pc', 'strict': True, 'schema': schema}}
        head = {'Content-Type': 'application/json', 'User-Agent': 'pc-remote/1.0'}
        if p['key']: head['Authorization'] = 'Bearer ' + cfg['ai'][p['key']]
        try:
            r = urllib.request.Request(p['url'] + '/chat/completions', json.dumps(body).encode(), head)
            with urllib.request.urlopen(r, timeout=20) as x: t = json.load(x)['choices'][0]['message']['content']
            d = json.loads(t[t.index('{'):t.rindex('}') + 1])
            ids = []
            for n in d['open'][:8]:
                for i in opts.get(n, []):
                    if i not in ids: ids.append(i)
            return ids, d.get('action') if d.get('action') in ACTS else 'none'
        except (OSError, ValueError, KeyError, TypeError, AttributeError, IndexError) as e:
            print(f'{p["name"]} failed: {type(e).__name__} {getattr(e, "code", "")}', flush=True)
    return None

def hear(audio, kind):
    """Turn a short voice recording into text with Groq's free speech model."""
    key = (cfg.get('ai') or {}).get('groq_key')
    if not key: raise ValueError('Voice needs a Groq key. Run install.sh on the server again to add one.')
    ext = next((e for k, e in (('mp4', 'mp4'), ('webm', 'webm'), ('ogg', 'ogg'), ('mpeg', 'mp3'), ('wav', 'wav')) if k in kind), 'mp4')
    hint = ', '.join([a['name'] for a in cfg.get('apps', [])] + [g['name'] for g in cfg.get('groups', [])] + list(cfg.get('nicknames', {})))
    edge = 'pcr' + secrets.token_hex(12); body = b''
    for k, v in (('model', 'whisper-large-v3-turbo'), ('language', 'en'), ('temperature', '0'), ('prompt', ('Turn on my PC and open ' + hint)[:500])):
        body += f'--{edge}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n'.encode()
    body += f'--{edge}\r\nContent-Disposition: form-data; name="file"; filename="voice.{ext}"\r\nContent-Type: audio/{ext}\r\n\r\n'.encode() + audio + f'\r\n--{edge}--\r\n'.encode()
    r = urllib.request.Request(PROVIDERS[0]['url'] + '/audio/transcriptions', body, {'Authorization': 'Bearer ' + key, 'User-Agent': 'pc-remote/1.0', 'Content-Type': 'multipart/form-data; boundary=' + edge})
    try:
        with urllib.request.urlopen(r, timeout=30) as x: return str(json.load(x)['text']).strip()[:500]
    except urllib.error.HTTPError as e:
        print('Groq speech failed:', e.code, flush=True)
        raise ValueError({401: 'Groq did not accept your key.', 429: 'You have hit the free voice limit. Try again in a minute.'}.get(e.code, 'Groq could not understand that recording.'))
    except (OSError, ValueError, KeyError): raise ValueError('Could not reach Groq for voice.')

def ask_ai(text, fallback):
    r = ai(text)
    if r is None: return {'say': fallback}
    ids, act = r
    if ACTS.get(act) in ASKS: return {'say': ASKS[ACTS[act]], 'confirm': ACTS[act]}
    if ids or act == 'turn_on': return {'say': start(ids)}
    if act != 'none': helper('action', {'action': ACTS[act]}); return {'say': 'Done: ' + act.replace('_', ' ') + '.'}
    return {'say': 'I could not match that to anything I can do. Try naming an app.'}

def ask(text):
    t = ' ' + ' '.join(words(text)) + ' '
    if re.search(r" (don t|dont|do not|never) ", t): return ask_ai(text, "I heard a \"don't\" in there, so I did nothing. Tell me just what to do.")
    if re.search(r' (done for the night|good ?night|going to bed) ', t): return {'say': ASKS['night'], 'confirm': 'night'}
    for pat, act in ((r' (shut ?down|turn (it |my pc |the pc |my computer )?off|power off) ', 'shutdown'), (r' (restart|reboot) ', 'restart')):
        if re.search(pat, t): return {'say': f'{"Shut down" if act == "shutdown" else "Restart"} your main PC?', 'confirm': act}
    ids, rest = find(text)
    on = re.search(r' (turn (it |my pc |the pc |my computer )?on|wake|start up|boot|power on|on my way|heading home|coming home) ', t)
    asked = re.split(r' (?:open|launch|load) ', rest, maxsplit=1)
    # Plain "open X and Y" is instant. If part of the request was not understood, the AI fills in the rest.
    if (leftover(asked[-1]) or (ids and len(asked) == 1)) and (ids or on) and providers():
        got = ai(text)
        if got and ACTS.get(got[1]) not in ASKS: ids += [i for i in got[0] if i not in ids]
    if ids or on:
        return {'say': start(ids)}
    for w, a, s in (('lock', 'lock', 'Locked.'), ('sleep', 'sleep', 'Going to sleep.'), ('mute', 'mute', 'Mute toggled.'), ('louder', 'volup', 'Volume up.'), ('quieter', 'voldown', 'Volume down.')):
        if f' {w} ' in t: helper('action', {'action': a}); return {'say': s}
    return ask_ai(text, 'I did not recognise any of your apps in that. Try saying their names, or add a nickname in Settings.')

def stats():
    s = {'name': socket.gethostname()}
    try:
        m = dict(l.split(':') for l in open('/proc/meminfo')); g = lambda k: int(m[k].split()[0])
        s['memory'] = round(100 * (1 - g('MemAvailable') / g('MemTotal')))
        s['load'] = min(100, round(100 * os.getloadavg()[0] / os.cpu_count()))
        d = shutil.disk_usage('/'); s['disk'] = round(100 * d.used / d.total); s['free_gb'] = round(d.free / 1e9)
        s['days'] = int(float(open('/proc/uptime').read().split()[0]) // 86400)
    except (OSError, KeyError, ValueError): pass
    temps = []
    for r, _, fs in os.walk('/sys/class/thermal'):
        for z in _: 
            try: temps.append(int(open(f'{r}/{z}/temp').read()) / 1000)
            except (OSError, ValueError): pass
        break
    temps = [x for x in temps if 10 < x < 120]
    if temps: s['temp'] = round(max(temps))
    return s

def settings(b):
    ip, mac = str(b.get('ip', '')).strip(), str(b.get('mac', '')).strip()
    if ipaddress.ip_address(ip).version != 4 or not ipaddress.ip_address(ip).is_private: raise ValueError('That is not a home network address.')
    if len(re.sub('[^0-9a-fA-F]', '', mac)) != 12: raise ValueError('That MAC address does not look right.')
    known, nick = {a['id'] for a in cfg.get('apps', [])}, {}
    for k, v in list(dict(b.get('nicknames', {})).items())[:50]:
        if str(k).strip() and v in known: nick[str(k).strip()[:40]] = v
    with lock: cfg.update(main_ip=ip, main_mac=mac, nicknames=nick, alerts=bool(b.get('alerts'))); save()

class H(http.server.BaseHTTPRequestHandler):
    timeout = 10
    def log_message(self, *a): pass
    def out(self, code, body, kind='application/json'):
        b = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        for k, v in (('Content-Type', kind if kind.startswith('image') else kind + '; charset=utf-8'), ('Content-Length', str(len(b))), ('Cache-Control', 'no-store'), ('X-Frame-Options', 'DENY'), ('Referrer-Policy', 'no-referrer')): self.send_header(k, v)
        self.end_headers(); self.wfile.write(b)
    def ok(self, need=True):
        if not any(ipaddress.ip_address(self.client_address[0]) in n for n in NETS): self.out(403, {'error': 'Not allowed'}); return False
        if need and not hmac.compare_digest(self.headers.get('X-Key', '').encode(), KEY.encode()): self.out(401, {'error': 'Wrong key'}); return False
        return True
    def do_GET(self):
        p = self.path.split('?')[0]
        if p == '/': return self.ok(False) and self.out(200, open(os.path.join(DIR, 'page.html'), 'rb').read(), 'text/html')
        if p == '/icon.png': return self.ok(False) and self.out(200, open(os.path.join(DIR, 'icon.png'), 'rb').read(), 'image/png')
        if not self.ok(): return
        if p != '/api/status': return self.out(404, {'error': 'Not found'})
        d = seen['data'] or {}
        self.out(200, {'name': cfg.get('main_name') or 'Main PC', 'online': bool(d), 'version': VERSION, 'main_version': d.get('version'), 'updateFailed': number('update-failed') or d.get('updateFailed', 0), 'pending': d.get('pending'), 'volume': d.get('volume'), 'night': d.get('night'), 'pin': d.get('pin'), 'apps': cfg.get('apps', []), 'groups': cfg.get('groups', []),
                       'job': dict(job), 'server': stats(), 'settings': {'ip': cfg['main_ip'], 'mac': cfg.get('main_mac', ''), 'nicknames': cfg.get('nicknames', {}), 'alerts': bool(cfg.get('alerts')), 'topic': cfg['ntfy'], 'ai': ', then '.join(dict.fromkeys(p['name'] for p in providers()))}})
    def do_POST(self):
        if not self.ok(): return
        try:
            n = int(self.headers.get('Content-Length', 0))
            if self.path == '/api/voice':
                if not 0 < n <= 5_000_000: return self.out(413, {'error': 'That recording is too long.'})
                heard = hear(self.rfile.read(n), self.headers.get('Content-Type', ''))
                if not re.search(r'\w', heard): return self.out(200, {'heard': '', 'say': 'I did not hear anything.'})
                try: r = ask(heard)
                except (Offline, Refused, ValueError) as e: r = {'say': str(e)}
                return self.out(200, {**r, 'heard': heard})
            if not 0 < n <= 65536: return self.out(413, {'error': 'Bad size'})
            b = json.loads(self.rfile.read(n))
            if not isinstance(b, dict): raise ValueError('Bad request')
            p = self.path
            if p == '/api/ask':
                try: r = ask(str(b.get('text', ''))[:500])
                except (Offline, Refused, ValueError) as e: r = {'say': str(e)}  # so Siri can read it out
            elif p == '/api/updatecheck': r = update_info(bool(b.get('fresh')))
            elif p == '/api/update': r = {'say': update()}
            elif p == '/api/launch': r = {'say': start(list(b.get('apps', [])))}
            elif p == '/api/wake': r = {'say': start([])}
            elif p == '/api/action': r = helper('action', {'action': str(b.get('action'))})
            elif p == '/api/volume': r = helper('volume', {'level': int(b.get('level', 0))})
            elif p == '/api/unlock': r = helper('unlock', {'pin': str(b.get('pin', ''))[:20]})
            elif p == '/api/input': r = helper('input', {'token': b.get('token'), 'ev': b.get('ev')})
            elif p == '/api/testalert':
                if not cfg.get('alerts'): raise ValueError('Turn alerts on and save first.')
                notify('Alerts are working.'); r = {'say': 'Sent. Check your phone.'}
            elif p == '/api/groups': r = helper('groups', {'groups': b.get('groups', [])}); seen['data'] = helper('status'); cfg['groups'] = seen['data']['groups']; save()
            elif p == '/api/settings': settings(b); r = {'say': 'Saved.'}
            elif p == '/api/stopjob':
                with lock: job['id'] += 1; job.update(busy=False, text='')
                r = {'say': 'Cancelled.'}
            elif p == '/api/server-restart':
                r = {'say': 'Restarting the server. Back in a minute or two.'}
                if not TEST: threading.Timer(1, lambda: subprocess.run(['sudo', '-n', '/usr/bin/systemctl', 'reboot'])).start()
            else: return self.out(404, {'error': 'Not found'})
            self.out(200, r)
        except (Offline, Refused, ValueError, TypeError, AttributeError) as e:
            self.out(400, {'error': str(e) or 'Bad request'})

if __name__ == '__main__':
    save()
    threading.Thread(target=poll, daemon=True).start()
    threading.Thread(target=watch_server, daemon=True).start()
    http.server.ThreadingHTTPServer(('0.0.0.0', int(os.environ.get('PCREMOTE_PORT', 8770))), H).serve_forever()
