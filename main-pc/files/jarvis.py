"""Jarvis for PC Remote. Waits for the word "Jarvis" or a shortcut key, works out what you said on this PC, passes the words
to your own PC Remote server, and speaks the answer. Sound never leaves this PC. The microphone is closed unless you turned on
"Listen for Jarvis" or just pressed the shortcut."""
import ctypes, difflib, json, math, os, queue, re, sys, threading, time, urllib.error, urllib.parse, urllib.request

DIR = os.path.dirname(os.path.abspath(__file__))
HOME = os.path.join(DIR, 'jarvis'); MODELS = os.path.join(HOME, 'models')
os.environ.setdefault('HF_HOME', os.path.join(HOME, 'voice')); os.environ.setdefault('HF_HUB_DISABLE_TELEMETRY', '1'); os.environ.setdefault('HF_HUB_DISABLE_SYMLINKS_WARNING', '1')
if '--setup' not in sys.argv: os.environ.setdefault('HF_HUB_OFFLINE', '1')
if sys.stdout is None: sys.stdout = open(os.devnull, 'w')  # there is no console window to write to
if sys.stderr is None: sys.stderr = open(os.devnull, 'w')
import numpy as np
RATE, STEP = 16000, 1600  # a tenth of a second at a time
WAKE = os.path.join(DIR, 'jarvis-wake.txt'); QUIET = os.path.join(DIR, 'jarvis-quiet.txt'); STATE = os.path.join(HOME, 'state.txt')
KWS, ASR = os.path.join(MODELS, 'kws'), os.path.join(MODELS, 'asr')
WORDS = ''.join(f'\u2581JA {x} :1.5 #0.25 @JARVIS\n' for x in ('R VI S', 'R VE S', 'R V IS', 'VI S', 'R VI CE'))  # ways the word can sound
PIDFILE = os.path.join(HOME, 'pid.txt'); VOICEFILE = os.path.join(HOME, 'my-voice.json'); TEACH = os.path.join(DIR, 'jarvis-teach.txt'); LOOK = os.path.join(DIR, 'jarvis-look.txt'); CLICK = os.path.join(DIR, 'jarvis-click.txt')
WIN = os.name == 'nt'

def log(t):
    """Notes problems only, never what was said."""
    try:
        f = os.path.join(HOME, 'jarvis-log.txt')
        if os.path.exists(f) and os.path.getsize(f) > 200_000: os.remove(f)
        with open(f, 'a', encoding='utf8') as h: h.write(time.strftime('%Y-%m-%d %H:%M:%S  ') + t + '\n')
    except OSError: pass
def state(t):
    try:
        with open(STATE, 'w') as h: h.write(t)
    except OSError: pass

# ---- The server
class Server:
    def __init__(self): self.load()
    def load(self):
        c = json.load(open(os.path.join(DIR, 'jarvis.json'), encoding='utf-8-sig')); old = getattr(self, 'url', None); self.url, self.key = c['url'], c['key']; return self.url != old
    def look(self, words, png):
        r = urllib.request.Request(f'{self.url}/api/look', png, {'X-Key': self.key, 'Content-Type': 'image/png', 'X-Ask': urllib.parse.quote(words[:300])})
        try:
            with urllib.request.urlopen(r, timeout=60) as x: return json.load(x)
        except urllib.error.HTTPError as e:
            try: return json.load(e)
            except ValueError: return {'say': 'The server could not look at that.'}
        except (OSError, ValueError): return {'say': 'I can\'t reach the server PC right now.'}
    def post(self, path, body, device='', timeout=90):
        # A yes must go to the PC the question was about, never to a different one.
        r = urllib.request.Request(f'{self.url}/api/{path}', json.dumps(body).encode(), {'X-Key': self.key, 'Content-Type': 'application/json', **({'X-Device': device} if device else {})})
        try:
            with urllib.request.urlopen(r, timeout=timeout) as x: return json.load(x)
        except urllib.error.HTTPError as e:
            if e.code == 401: return {'say': 'I am not connected any more. Set me up again from your phone.'}
            try: return {'say': json.load(e).get('error') or 'Something went wrong.'}
            except (ValueError, OSError, AttributeError): return {'say': 'Something went wrong on the server.'}
        except (OSError, ValueError):
            try: moved = self.load()
            except (OSError, ValueError, KeyError): moved = False
            return self.post(path, body, device, timeout) if moved else {'say': 'I can\'t reach the server PC right now.'}

# ---- Words
NAME = r"(?:jarvis(?:'s|es)?|jarvi'?s|jarvus|jarves|jarvas|javis|jahvis|jaavis|jovis|jarvice|jarvish|charvis|jervis|yarvis|yavis|jar ?vis|jarvi|darvis|garvis|chavis|jabis|jarbis|jarbeth|jarveth)"
# Without a strong R it can come out as an ordinary word. Those only count at the very start of what was said.
SOFT = r"^\W*(?:(?:hey|hi|ok|okay)\W+)?(?:job is|jobs|java'?s|java|jarva'?s|yarva'?s|yarva|jargons?|drivers|java is|jar is|jar of|jars)\b"
MINE = None  # how it comes out when you say it, learned with "Teach Jarvis my voice"
def learn_names():
    global MINE
    try: n = [x for x in json.load(open(VOICEFILE, encoding='utf8')).get('names', []) if isinstance(x, str) and x]
    except (OSError, ValueError, AttributeError): n = []
    MINE = r"^\W*(?:(?:hey|hi|ok|okay)\W+)?(?:" + '|'.join(re.escape(x) for x in n) + r")\b" if n else None
def is_name(t, start=True): return bool(re.search(r'\b' + NAME + r'\b', t, re.I) or start and (re.search(SOFT, t, re.I) or MINE and re.search(MINE, t, re.I)))
TAIL = r'(?:\b(?:and|then|also|plus|um+|uh+|to|the|my|with|open|play|close)|,)\W*$'  # you have not finished yet
def tidy(heard, woke=False):
    """Drop the wake word and a few filler sounds from the start."""
    t = re.sub(r'\s+', ' ', heard).strip()
    t = re.sub(r'^\W*(?:(?:hey|hi|ok|okay|um+|uh+|so)[, ]+)*' + NAME + r'\b[\s,.!?-]*', '', t, flags=re.I)
    if woke and not re.search(r'\b' + NAME + r'\b', t, re.I):
        for x in (MINE, SOFT):
            if x and re.search(x, t, re.I): t = re.sub(x + r'[\s,.!?-]*', '', t, count=1, flags=re.I); break
    if woke: t = re.sub(r'^.{0,60}?\b' + NAME + r'\b[\s,.!?-]*', '', t, flags=re.I)  # anything said just before his name
    if woke: t = re.sub(r'^\W*(?:arvis|rvis|vis|this|us|yes(?=[,.!?]+\s*\w)(?![,.!?]+\s*(?:please|do|go|sir|sure|thanks|thank|that|of course)\b)|is|his|service|the best|of us|office|ves|s)[,.!?]+\s*', '', t, flags=re.I)  # the tail of the wake word
    # Say "VC one" and it is written "VC One"; your channels are usually "VC1".
    t = re.sub(r'\b(v ?c|voice chat|voice channel) (one|two|three|four|five|1|2|3|4|5)\b', lambda m: 'VC' + {'one': '1', 'two': '2', 'three': '3', 'four': '4', 'five': '5'}.get(m[2].lower(), m[2]), t, flags=re.I)
    t = re.sub(r'\bper cent\b', 'percent', t)
    t = re.sub(r'^(open|close|play|start|launch|mute|skip|lock|pause|turn|click|press|scroll|show|tell|walk|tap|select)(?:e?s|e?d)\b', r'\1', t, flags=re.I)  # "Jarvis, open Siege" can sound like "Jarvis opens Siege"
    t = re.sub(r'^locke\b', 'lock', t, flags=re.I)
    return t.strip()
YES = r'\b(yes|yeah|yep|yup|sure|ok|okay|do it|go ahead|go for it|please do|confirm|correct|affirmative|of course|absolutely)\b'
NO = r'\b(no|nope|nah|don\'?t|do not|stop|cancel|never ?mind|leave it|wait|not now|negative)\b'
ANSWER = r'\W*(?:jarvis\W+)?(?:yes|yeah|yep|yup|sure|ok|okay|no|nope|nah|not (?:now|today)|later|maybe later|never|go ahead|go for it|do it|please do|skip it|no thanks?|(?:don.?t|stop) ask\w*)\b[\w\s,.!\']{0,30}'
def yes_no(t):
    t = t.lower()
    return False if re.search(NO, t) else True if re.search(YES, t) else None
ORDER = {'first': 0, 'one': 0, '1': 0, 'second': 1, 'two': 1, '2': 1, 'third': 2, 'three': 2, '3': 2, 'fourth': 3, 'four': 3, '4': 3, 'fifth': 4, 'five': 4, '5': 4}
def pick(t, choices):
    w = re.findall(r'[a-z0-9]+', t.lower())
    if not w or re.search(NO, t.lower()): return None
    if 'last' in w: return choices[-1]
    for x in w:
        if x in ORDER and ORDER[x] < len(choices) and ('one' != x or w in (['one'], ['number', 'one'])): return choices[ORDER[x]]
    score = [len(set(w) & set(re.findall(r'[a-z0-9]+', c['label'].lower()))) for c in choices]
    return choices[score.index(max(score))] if max(score) and score.count(max(score)) == 1 else None
def speakable(t):
    """Make written text easier to say."""
    t = re.sub(r'https?://\S+', 'a link', t); t = re.sub(r'^(?:Main PC|Server): ', '', t)
    t = re.sub(r'\.(?=(?:docx?|pdf|txt|png|jpe?g|mp4|mp3|xlsx?|pptx?|zip)\b)', ' dot ', t); t = re.sub(r'\bVC ?(\d)\b', r'V C \1', t)
    t = re.sub(r'\b(\d{1,2}):00 ?(am|pm)\b', r'\1 \2', t, flags=re.I); t = re.sub(r'\b(\d{1,2}):(\d\d) ?(am|pm)\b', r'\1 \2 \3', t, flags=re.I); t = re.sub(r'(?<=\d )(am|pm)\b', lambda m: ' '.join(m[1].upper()), t)
    t = re.sub(r'[*_#`~<>|{}\[\]\\]', ' ', t); return re.sub(r'\s+', ' ', t).strip()[:900]
def pieces(t):
    """Short sentences one at a time, so talking starts sooner."""
    return [p.strip() for p in re.split(r'(?<=[.!?])\s+(?=[A-Z0-9"])', t) if re.search(r'\w', p)] or ([t] if t else [])

# ---- Ears
class Ears:
    def __init__(self):
        import sherpa_onnx as so
        k = lambda n: os.path.join(KWS, n); a = lambda n: os.path.join(ASR, n); e = '-epoch-12-avg-2-chunk-16-left-64'
        with open(k('jarvis.txt'), 'w', encoding='utf8', newline='\n') as h: h.write(WORDS)
        self.kws = so.KeywordSpotter(tokens=k('tokens.txt'), encoder=k(f'encoder{e}.int8.onnx'), decoder=k(f'decoder{e}.onnx'), joiner=k(f'joiner{e}.int8.onnx'), num_threads=1, keywords_file=k('jarvis.txt'), provider='cpu')
        self.asr = so.OfflineRecognizer.from_transducer(encoder=a('encoder.int8.onnx'), decoder=a('decoder.int8.onnx'), joiner=a('joiner.int8.onnx'), tokens=a('tokens.txt'), model_type='nemo_transducer', num_threads=max(2, min(6, (os.cpu_count() or 4) // 2)))
        c = so.VadModelConfig(); c.silero_vad.model = os.path.join(MODELS, 'silero_vad.onnx'); c.silero_vad.threshold = 0.35; c.silero_vad.min_silence_duration = 0.25; c.silero_vad.min_speech_duration = 0.15; c.sample_rate = RATE
        self.vad = so.VoiceActivityDetector(c, buffer_size_in_seconds=30); self.words(np.zeros(RATE, 'float32')); self.fresh()
    def fresh(self): self.stream = self.kws.create_stream(); self.vad.reset(); self.said = self.calm = 0; self.early = True
    def began(self, a):
        """True when it is worth checking for the name: soon after you start talking, every half second while you do, and when you stop."""
        self.vad.accept_waveform(a)
        while not self.vad.empty(): self.vad.pop()
        if self.vad.is_speech_detected(): self.said += 1; self.calm = 0; self.early = self.said <= 11; return self.said >= 6 and self.said % 5 == 1
        self.calm += 1; return self.calm == 1 and self.said >= 2 and not self.end()
    def end(self): n, self.said = self.said, 0; return n < 2
    def woke(self, a):
        self.stream.accept_waveform(RATE, a); hit = False
        while self.kws.is_ready(self.stream):
            self.kws.decode_stream(self.stream)
            if self.kws.get_result(self.stream): hit = True; self.kws.reset_stream(self.stream)
        return hit
    def named(self, a, start=True):
        """The quick listener is a bit too keen, so check that the word really was Jarvis."""
        return is_name(self.words(a), start)
    def words(self, a):
        s = self.asr.create_stream(); s.accept_waveform(RATE, np.concatenate([np.zeros(RATE // 5, 'float32'), a, np.zeros(RATE // 3, 'float32')])); self.asr.decode_stream(s); return s.result.text.strip()

class Even:
    """Turns a quiet microphone up and a loud one down, slowly, using the loudest part of the last few seconds."""
    def __init__(self): self.top, self.gain = 0.0, 1.0
    def __call__(self, a):
        a = a - a.mean(); loud = float(np.sqrt((a ** 2).mean())); self.top = max(loud, self.top * 0.985)
        want = min(40.0, max(0.5, 0.09 / max(self.top, 0.0004))); self.gain = want if want < self.gain else self.gain + (want - self.gain) * 0.12
        return np.clip(a * self.gain, -1, 1).astype('float32')
class Mic:
    """The microphone. Open only while it is needed."""
    def __init__(self): self.q, self.s, self.since, self.even = queue.Queue(), None, 0, Even()
    def open(self):
        if self.s: return
        import sounddevice as sd
        try: sd.stop(); sd._terminate(); sd._initialize()  # look again, in case a headset was plugged in or the default changed
        except Exception as e: log(f'audio refresh: {type(e).__name__}')
        self.since = time.time(); self.q = queue.Queue(); q = self.q
        self.s = sd.InputStream(samplerate=RATE, channels=1, dtype='float32', blocksize=STEP, callback=lambda d, n, t, st: q.put(d[:, 0].copy())); self.s.start()
    def close(self):
        s, self.s = self.s, None
        if s:
            try: s.stop(); s.close()
            except Exception as e: log(f'mic close: {type(e).__name__}')
    def read(self, wait=0.5):
        try: return self.even(self.q.get(timeout=wait))
        except queue.Empty: return None
    def flush(self):
        while not self.q.empty(): self.q.get_nowait()

def hushed(got):
    """Really quiet for the last third of a second, compared with how loud you were. The speech detector alone can blink in the middle of a word."""
    a = np.concatenate(got[-60:]); n = RATE // 20; a = a[len(a) % n:]
    if len(a) < n * 10: return False
    f = np.sqrt((a.reshape(-1, n) ** 2).mean(1)); return float(f[-6:].max()) < 0.22 * float(np.percentile(f, 90))
def listen(ears, mic, head=None, first=5.0, most=20.0, pause=0.9, show=lambda v: None, enough=None, done=None, drop=None, lead=0.9):
    """Record until you stop talking. Returns the sound, or None if nobody spoke."""
    got, spoke, maybe, quiet, t = ([head] if head is not None and len(head) else []), False, False, 0.0, 0.0; ears.vad.reset()
    lead = lead if head is not None else 0  # the end of "Jarvis" itself does not count as you talking
    need, looked, checked, dropped = pause, False, 0.0, False  # how long a silence to wait for. "done" shortens it once it sounds like you have finished
    dead = 0
    while t < most:
        a = mic.read()
        if a is None:
            dead += 1
            if dead > 5: raise OSError('no sound from the microphone')
            continue
        dead = 0; got.append(a); t += len(a) / RATE; ears.vad.accept_waveform(a); show(float(np.sqrt((a ** 2).mean())))
        while not ears.vad.empty(): ears.vad.pop()
        if ears.vad.is_speech_detected():
            quiet, need, looked = 0, pause, False
            if t > lead: spoke = True
            elif t > 0.05: maybe = True  # a very short request, like "Jarvis, lock"
        else: quiet += len(a) / RATE
        if done and spoke and quiet >= 0.1 and not looked and hushed(got): looked = True; need = min(pause, done(np.concatenate(got)))
        if drop and spoke and t >= 3.5 and not dropped:
            dropped = True
            if drop(np.concatenate(got)): return None
        if spoke and quiet >= need or maybe and quiet >= pause + 0.4: break
        # His name is noticed about a second late, so a short request can be over already.
        if enough and not spoke and (checked < 0.3 <= quiet and hushed(got) or checked < pause <= quiet):
            checked = quiet
            if enough(np.concatenate(got), quiet >= pause): return np.concatenate(got)
        if not spoke and t >= first: return None
    return np.concatenate(got) if spoke or maybe else None

# ---- Voice
class Voice:
    """Charles, a British voice from Kyutai's Pocket TTS, made on this PC."""
    def __init__(self):
        import torch
        torch.set_num_threads(max(2, min(6, (os.cpu_count() or 4) // 2)))
        from pocket_tts import TTSModel
        self.m = TTSModel.load_model(); self.s = self.m.get_state_for_audio_prompt('charles'); self.rate = self.m.sample_rate; self.cache = {}
        self.make('Good evening, sir.')
    def make(self, text, stop=None, out=None):
        """Makes the sound bit by bit, passing each part to `out`. Short lines are kept, so they are instant next time."""
        if text in self.cache:
            if out: out(self.cache[text])
            return self.cache[text]
        got, most = [], len(text.split()) * 0.9 + 3  # far too long means it went wrong
        for x in self.m.generate_audio_stream(self.s, text, stop=stop):
            a = x.detach().cpu().numpy().astype('float32').reshape(-1); got.append(a)
            if out: out(a)
            if sum(map(len, got)) / self.rate > most: break
        a = np.concatenate(got) if got else np.zeros(1, 'float32')
        if len(text) < 60 and not (stop and stop.is_set()):
            if len(self.cache) > 80: self.cache.pop(next(iter(self.cache)))
            self.cache[text] = a
        return a

class Speaker:
    def __init__(self, rate): self.rate, self.stop = rate, threading.Event()
    def chime(self, up=True):
        import sounddevice as sd
        n = int(self.rate * 0.42); t = np.arange(n) / self.rate; a = np.zeros(n)
        for i, f in enumerate((293.7, 440.0, 587.3, 880.0) if up else (587.3, 440.0)):  # a quick rising chord as he lands
            s = np.maximum(t - i * 0.045, 0); a += (np.sin(2 * math.pi * f * s) + 0.25 * np.sin(4 * math.pi * f * s)) * np.exp(-s * 13) * np.minimum(1, s / 0.006) * 0.085
        try: sd.play(a.astype('float32'), self.rate)
        except Exception as e: log(f'chime: {type(e).__name__}')
    def say(self, voice, text, show=lambda v: None):
        """One thread makes the words while this one plays them, with a short head start so it never stutters."""
        import sounddevice as sd
        self.stop.clear(); q = queue.Queue(); wrong = []
        def work():
            try:
                for p in pieces(text):
                    if self.stop.is_set(): break
                    voice.make(p, self.stop, q.put); q.put(np.zeros(int(self.rate * 0.12), 'float32'))
            except Exception as e: wrong.append(e)
            finally: q.put(None)
        t = threading.Thread(target=work, daemon=True); t.start()
        try:
            with sd.OutputStream(samplerate=self.rate, channels=1, dtype='float32') as o:
                ready, n, more = [], 0, True
                while more and n < self.rate * 0.3:
                    a = q.get(); more = a is not None
                    if more: ready.append(a); n += len(a)
                while ready or more:
                    if not ready:
                        a = q.get(); more = a is not None
                        if more: ready.append(a)
                        continue
                    a = ready.pop(0)
                    for i in range(0, len(a), 1200):
                        if self.stop.is_set(): break
                        b = np.clip(a[i:i + 1200] * 0.9, -1, 1); show(float(np.sqrt((b ** 2).mean()))); o.write(b.reshape(-1, 1).astype('float32'))
                if not self.stop.is_set(): o.write(np.zeros((int(self.rate * 0.1), 1), 'float32'))
        except Exception: self.stop.set(); raise
        finally: t.join(20)
        if wrong: raise wrong[0]

# ---- The little window. It never takes the keyboard away from what you are doing.
class Orb:
    COL = {'listen': '#74d99f', 'think': '#f2cf7c', 'talk': '#7fb8ff', 'load': '#9aa6b2'}
    def __init__(self):
        import tkinter as tk
        self.tk, self.mode, self.text, self.level, self.shown, self.n = tk.Tk(), '', '', 0.0, False, 0
        r = self.tk; r.withdraw(); r.title('Jarvis'); r.overrideredirect(True); r.configure(bg='#12161b')
        k = self.k = max(1.0, r.winfo_fpixels('1i') / 96); self.w, self.hh = int(330 * k), int(84 * k)
        self.c = tk.Canvas(r, width=self.w, height=self.hh, bg='#12161b', highlightthickness=0); self.c.pack()
        self.x, self.y = r.winfo_screenwidth() - self.w - int(20 * k), r.winfo_screenheight() - self.hh - int(66 * k)
        try: r.attributes('-topmost', True); r.attributes('-alpha', 0.94)
        except Exception: pass
        if WIN:
            # Shown once off the screen, then shown and hidden by Windows directly, because Tk would take the keyboard focus.
            r.geometry(f'{self.w}x{self.hh}+-4000+-4000'); u = self.u = ctypes.WinDLL('user32'); H, I = ctypes.c_void_p, ctypes.c_int; r.update_idletasks()
            u.SetWindowPos.argtypes = [H, H, I, I, I, I, ctypes.c_uint]; u.GetParent.argtypes = [H]; u.GetParent.restype = H; u.ShowWindow.argtypes = [H, I]; u.GetWindowLongW.argtypes = [H, I]; u.SetWindowLongW.argtypes = [H, I, I]
            self.h = u.GetParent(r.winfo_id()) or r.winfo_id(); self.style(); r.deiconify(); r.update(); self.h = u.GetParent(r.winfo_id()) or r.winfo_id(); self.style(); u.ShowWindow(self.h, 0)
        else: r.geometry(f'{self.w}x{self.hh}+{self.x}+{self.y}')
        self.tick()
    def style(self): self.u.SetWindowLongW(self.h, -20, self.u.GetWindowLongW(self.h, -20) | 0x08000000 | 0x80 | 0x20 | 0x80000)  # never focus, no taskbar button, clicks go through
    def show(self, mode, text=''): self.mode, self.text = mode, text
    def hide(self): self.mode = ''
    def tint(self, t): pass
    def point(self, box): pass
    def tick(self):
        if bool(self.mode) != self.shown:
            self.shown = bool(self.mode)
            if WIN:
                if not self.shown: self.u.ShowWindow(self.h, 0)
                elif not self.u.SetWindowPos(self.h, -1, self.x, self.y, 0, 0, 0x1 | 0x10 | 0x40): log('window: Windows did not show it')
            else: self.tk.deiconify() if self.shown else self.tk.withdraw()
        if self.shown:
            self.n += 1; c, k = self.c, self.k; c.delete('all'); col = self.COL.get(self.mode, '#74d99f'); x = y = 42 * k
            s = min(1.0, self.level * 9) if self.mode != 'think' else 0.35 + 0.3 * math.sin(self.n / 5)
            for i, w in ((3, 1), (2, 2), (1, 3)): r = (13 + i * 3 + s * 5 * i) * k; c.create_oval(x - r, y - r, x + r, y + r, outline=col, width=w * k)
            r = (9 + s * 4) * k; c.create_oval(x - r, y - r, x + r, y + r, fill=col, outline='')
            c.create_text(84 * k, 12 * k, text={'listen': 'Listening', 'think': 'Thinking'}.get(self.mode, 'Jarvis'), anchor='nw', fill=col, font=('Segoe UI', 11, 'bold'))
            t = self.text if len(self.text) < 78 else self.text[:75] + '...'; c.create_text(84 * k, 34 * k, text=t, anchor='nw', fill='#eef1f4', font=('Segoe UI', 10), width=236 * k)
            self.level *= 0.8
        self.tk.after(40, self.tick)
    def loop(self): self.tk.mainloop()
class Stage:
    """His panel: it slides down from the top centre of the screen you are using, with a row of ticks that move with the sound. Drawn here and handed to Windows, so it has soft edges and never takes the keyboard."""
    W, H, SLAB, N = 660, 190, 560, 45
    ACCENT, INK = np.array([116, 217, 159], 'float32') / 255, np.array([238, 241, 244], 'float32') / 255
    def __init__(self, k=None):
        self.mode, self.text, self.level, self.loud, self.t0, self.out, self.on, self.calm = '', '', 0.0, 0.0, 0.0, 0.0, False, False
        self.box = self.drawn = self.hr = self.rpic = None
        self.tint(None); self.ev, self.cache, self.base, self.said, self.since, self.at = threading.Event(), {}, {}, '', 0.0, (0, 0)
        if WIN: self.window()
        self.size(k or 1.0)
    def show(self, mode, text=''): self.text = text; self.mode = mode; self.since = time.time(); self.ev.set()
    def hide(self): self.mode = ''
    def tint(self, t):
        """Match the theme on the phone: [panel, accent, 1 if it is a light one]. Anything odd means the usual colours."""
        try: card, accent = (np.array([int(x[i:i + 2], 16) for i in (1, 3, 5)], 'float32') / 255 if re.fullmatch(r'#[0-9a-f]{6}', x) else 1 / 0 for x in t[:2]); light = bool(t[2])
        except (TypeError, ValueError, LookupError, ZeroDivisionError): card, accent, light = np.array([28, 33, 39], 'float32') / 255, self.ACCENT, False
        ink = np.array([0.09, 0.10, 0.12], 'float32') if light else self.INK; self.pal = (card, accent, ink, card + (ink - card) * 0.66, card + (ink - card) * 0.34, light)
        if getattr(self, 'base', None) is not None: self.base = {}
    def size(self, k):
        """Everything that stays the same is worked out once."""
        self.k, self.w, self.h = k, int(self.W * k), int(self.H * k); self.cache.clear(); self.base.clear(); self.tall = 104.0; self.hs = np.full(self.N, 0.1, 'float32')
    @staticmethod
    def ease(t): t = min(1.0, max(0.0, t)); return 1 - (1 - t) ** 3
    def slab(self, tall):
        """The empty panel at one height: flat against the top of the screen, round at the bottom, with a soft shadow."""
        base, (card, *_, light) = self.base, self.pal
        if tall not in base:
            if len(base) > 60: base.clear()
            y, x = np.mgrid[0:self.h, 0:self.w].astype('float32'); x, y, r = np.abs(x + 0.5 - self.w / 2) / self.k, (y + 0.5) / self.k, 24.0
            def far(low): qx, qy = x - self.SLAB / 2 + r, y - tall - low + r; return np.minimum(np.maximum(qx, qy), 0) + np.sqrt(np.maximum(qx, 0) ** 2 + np.maximum(qy, 0) ** 2) - r
            d = far(0); body = np.clip(0.5 - d * self.k, 0, 1); shade = np.exp(-np.maximum(far(6), 0) ** 2 / 260) * 0.25 * np.clip((self.W / 2 - x) / 14, 0, 1); lip = np.clip(1 - np.abs(d + 0.8), 0, 1) * np.clip((y - 6) / 40, 0, 1)
            base[tall] = np.clip(body[..., None] * card + (lip * body)[..., None] * (-0.12 if light else 0.09), 0, 1), body + shade * (1 - body)
        return base[tall]
    def heights(self, t):
        """How tall each tick should be, 0 to 1, and how lit up it is. Each state has its own shape, not only its own colour."""
        i = np.arange(self.N, dtype='float32'); mid = self.N // 2; d = np.abs(i - mid); h = np.where(i % 11 == 0, 0.34, 0.18); lit = np.zeros(self.N, 'float32')
        noise = np.abs(np.sin(i * 1.9 + t * 13) * 0.6 + np.sin(i * 0.7 - t * 9) * 0.4)
        if self.mode == 'think':  # a small hill runs along
            q = np.exp(-(i - ((t * 26) % (self.N + 14) - 7)) ** 2 / 9); h = h + q * 0.5; lit = np.clip(q * 1.6 - 0.2, 0, 1)
        elif self.mode == 'talk':  # grows out from the middle
            reach = 5 + 17 * self.loud; lit = np.clip(reach - d + 1, 0, 1); h = h + lit * (0.16 + 0.46 * self.loud) * (1 - d / (reach + 6)) * (0.75 + 0.25 * noise)
        elif self.mode == 'ask': lit = np.clip(4.0 - d, 0, 1); h = h + lit * 0.3 * (1 - d / 5)  # waiting for you, and still
        else: h = h + noise * (0.05 + 0.95 * self.loud) * np.exp(-d * d / 150) * 1.2  # follows your voice
        if self.mode != 'think': h[mid] = max(h[mid], 0.8); lit[mid] = 1
        return np.clip(h, 0, 1), lit
    def draw(self, t, gone=0.0, words=None):
        """One picture, t seconds in. gone goes from 0 to 1 as he leaves. Returns colour already multiplied by how solid it is."""
        _, accent, ink, dim, low, _ = self.pal; k = self.k; rgb, a = self.slab(round(self.tall)); rgb, a = rgb.copy(), a.copy(); want, lit = self.heights(t); self.hs += (want - self.hs) * 0.5
        # the ticks open out from the middle, with a line of light running along them
        mid = self.N // 2; open_ = 1.0 if self.calm else self.ease((t - 0.12) / 0.5); step = (self.SLAB - 48) / (self.N - 1); cy = self.tall - 33; wave = (t - 0.2) * 60
        for i in range(self.N):
            off = i - mid; glow = lit[i] if self.calm or t > 0.9 else max(lit[i], 1 - abs(abs(off) - wave) / 4); h = max(3.0, 40 * float(self.hs[i]) * open_); w = 4 if off == 0 else 2.4
            x = self.W / 2 + off * step * open_; x0 = int(round((x - w / 2) * k)); x1 = x0 + max(2, int(round(w * k))); y0, y1 = int(round((cy - h / 2) * k)), int(round((cy + h / 2) * k)); g = min(1.0, max(0.0, float(glow)))
            rgb[y0:y1, x0:x1] = accent * g + (dim if i % 11 == 0 else low) * (1 - g)
        if words is not None:
            v = words[..., None] * (1.0 if self.calm else self.ease((t - 0.1) / 0.3)); rgb = rgb * (1 - v) + v * (dim if self.mode == 'think' or not self.text.strip() else ink)
        # slide down from above the screen, and back up
        solid = min(1.0, t / 0.2) * (1 - gone) if self.calm else 1.0; up = 0 if self.calm else int(round((1 - self.ease(t / 0.42) * (1 - min(1.0, gone) ** 2)) * (self.tall + 30) * k))
        if up > 0: rgb, a = (np.concatenate([q[up:], np.zeros((min(up, self.h),) + q.shape[1:], 'float32')])[:self.h] for q in (rgb, a))
        a = np.clip(a, 0, 1) * solid; return np.minimum(np.clip(rgb, 0, 1) * solid, a[..., None]), a
    def frame(self, now):
        self.loud += (min(1.0, self.level * 7) - self.loud) * 0.35; self.level *= 0.86; w, lines = self.words() or (None, 1); goal = 104.0 if lines < 2 else 130.0
        self.tall = goal if self.calm or now - self.t0 < 0.05 or abs(goal - self.tall) < 0.6 else self.tall + (goal - self.tall) * 0.35
        return self.draw(now - self.t0, (now - self.out) / 0.3 if self.out else 0.0, w)
    # -- Windows' side of it
    def window(self):
        from ctypes import wintypes as w
        u, g = self.u, self.g = ctypes.WinDLL('user32'), ctypes.WinDLL('gdi32'); H, I = ctypes.c_void_p, ctypes.c_int
        for f, res, args in ((u.CreateWindowExW, H, [w.DWORD, w.LPCWSTR, w.LPCWSTR, w.DWORD, I, I, I, I, H, H, H, H]), (u.DefWindowProcW, ctypes.c_ssize_t, [H, w.UINT, ctypes.c_size_t, ctypes.c_ssize_t]), (u.ShowWindow, I, [H, I]), (u.SetWindowPos, I, [H, H, I, I, I, I, w.UINT]), (u.GetForegroundWindow, H, []),
            (u.MonitorFromWindow, H, [H, w.DWORD]), (u.GetMonitorInfoW, I, [H, H]), (u.UpdateLayeredWindow, I, [H, H, H, H, H, H, w.DWORD, H, w.DWORD]), (u.PeekMessageW, I, [H, H, w.UINT, w.UINT, w.UINT]), (u.DispatchMessageW, ctypes.c_ssize_t, [H]), (u.DrawTextW, I, [H, w.LPCWSTR, I, H, w.UINT]),
            (g.CreateCompatibleDC, H, [H]), (g.CreateDIBSection, H, [H, H, w.UINT, H, H, w.DWORD]), (g.SelectObject, H, [H, H]), (g.DeleteObject, I, [H]), (g.DeleteDC, I, [H]), (g.CreateFontW, H, [I] * 13 + [w.LPCWSTR]), (g.SetTextColor, w.DWORD, [H, w.DWORD]), (g.SetBkMode, I, [H, I]), (g.GdiFlush, I, [])): f.restype, f.argtypes = res, args
        P = ctypes.WINFUNCTYPE(ctypes.c_ssize_t, H, w.UINT, ctypes.c_size_t, ctypes.c_ssize_t); self.proc = P(lambda h, m, a, b: u.DefWindowProcW(h, m, a, b))
        class WC(ctypes.Structure): _fields_ = [('style', w.UINT), ('proc', P), ('a', I), ('b', I), ('inst', H), ('icon', H), ('cur', H), ('bg', H), ('menu', w.LPCWSTR), ('name', w.LPCWSTR)]
        self.wc = WC(proc=self.proc, name='PCRemoteJarvis'); u.RegisterClassW(ctypes.byref(self.wc))
        self.hw = u.CreateWindowExW(0x08000000 | 0x80000 | 0x80 | 0x20 | 0x8, 'PCRemoteJarvis', 'Jarvis', 0x80000000, 0, 0, 10, 10, None, None, None, None)  # never focus, clicks go through, no taskbar button
        if not self.hw: raise OSError('no window')
        self.pics = []
    def picture(self, w, h):
        """A drawing surface shared with Windows."""
        dc = self.g.CreateCompatibleDC(None); b = (ctypes.c_byte * 40)(); np.frombuffer(b, 'int32')[:4] = [40, w, -h, 1 | 32 << 16]; bits = ctypes.c_void_p()
        bm = self.g.CreateDIBSection(dc, ctypes.byref(b), 0, ctypes.byref(bits), None, 0); self.g.SelectObject(dc, bm); return dc, bm, np.frombuffer((ctypes.c_byte * (w * h * 4)).from_address(bits.value), 'uint8').reshape(h, w, 4)
    def place(self):
        """Top centre of whichever screen you are working on."""
        m = self.u.MonitorFromWindow(self.u.GetForegroundWindow(), 1); info = (ctypes.c_long * 10)(); info[0] = 40; k = 1.0
        if self.u.GetMonitorInfoW(m, ctypes.byref(info)): l, t, r, b = info[5:9]
        else: l, t, r, b = 0, 0, self.u.GetSystemMetrics(0), self.u.GetSystemMetrics(1)
        try: d = ctypes.c_uint(); ctypes.WinDLL('shcore').MonitorFromPoint; ctypes.WinDLL('shcore').GetDpiForMonitor(ctypes.c_void_p(m), 0, ctypes.byref(d), ctypes.byref(ctypes.c_uint())); k = d.value / 96
        except Exception: k = self.u.GetDpiForSystem() / 96 if hasattr(self.u, 'GetDpiForSystem') else 1.0
        k = min(1.6, max(1.0, k), (r - l) / self.W)
        if abs(k - self.k) > 0.01 or not self.pics:
            for dc, bm, _ in self.pics: self.g.DeleteDC(dc); self.g.DeleteObject(bm)
            self.size(k); self.pics = [self.picture(self.w, self.h), self.picture(self.w, self.h)]; self.font = self.g.CreateFontW(-int(20 * k), 0, 0, 0, 600, 0, 0, 0, 1, 0, 0, 4, 0, 'Segoe UI')
        self.at = (int((l + r) / 2 - self.w / 2), t); on = ctypes.c_int(1); self.calm = bool(self.u.SystemParametersInfoW(0x1042, 0, ctypes.byref(on), 0)) and not on.value  # Windows' own "animation effects" switch
    def words(self):
        """The words as a mask, and how many lines they took."""
        t = self.text.strip() or {'listen': 'Listening', 'think': 'Thinking', 'talk': ''}.get(self.mode, '')
        if not WIN or not t: return None
        if t not in self.cache:
            dc, _, px = self.pics[1]; px[:] = 0; g = self.g; g.SelectObject(dc, self.font); g.SetTextColor(dc, 0xFFFFFF); g.SetBkMode(dc, 1); k = self.k; l, r = int((self.W / 2 - 254) * k), int((self.W / 2 + 254) * k); how = 0x1 | 0x10 | 0x800
            one = (ctypes.c_long * 4)(0, 0, 9999, 0); high = self.u.DrawTextW(dc, t, -1, ctypes.byref(one), 0x20 | 0x400 | 0x800); two = one[2] > r - l; top = int((13 if two else 21) * k)
            box = (ctypes.c_long * 4)(l, top, r, top + high * (2 if two else 1)); self.u.DrawTextW(dc, t, -1, ctypes.byref(box), how | 0x2000 | 0x8000); g.GdiFlush(); self.cache = {t: (px[..., 0].astype('float32') / 255, 2 if two else 1)}
        return self.cache[t]
    def put(self, rgb, a):
        dc, _, px = self.pics[0]; px[..., 0], px[..., 1], px[..., 2], px[..., 3] = rgb[..., 2] * 255, rgb[..., 1] * 255, rgb[..., 0] * 255, a * 255
        pos, size, src, how = (ctypes.c_long * 2)(*self.at), (ctypes.c_long * 2)(self.w, self.h), (ctypes.c_long * 2)(0, 0), (ctypes.c_ubyte * 4)(0, 0, 255, 1)
        return self.u.UpdateLayeredWindow(self.hw, None, ctypes.byref(pos), ctypes.byref(size), dc, ctypes.byref(src), 0, ctypes.byref(how), 2)
    # -- A glowing ring around the thing to press
    def point(self, box): self.box = [int(v) for v in box] if box and len(box) == 4 and box[2] > 0 and box[3] > 0 else None; self.ev.set()
    def halo(self, w, h, pad):
        """The ring itself, drawn once and then only faded in and out."""
        W, H = w + 2 * pad, h + 2 * pad; y, x = np.mgrid[0:H, 0:W].astype('float32'); r = min(12, h / 2, w / 2)
        qx, qy = np.abs(x - W / 2 + 0.5) - w / 2 - 5 + r, np.abs(y - H / 2 + 0.5) - h / 2 - 5 + r; d = np.minimum(np.maximum(qx, qy), 0) + np.sqrt(np.maximum(qx, 0) ** 2 + np.maximum(qy, 0) ** 2) - r
        line = np.clip(3.2 - np.abs(d), 0, 1); dark = np.clip(5.2 - np.abs(d), 0, 1) * 0.55; glow = np.exp(-np.maximum(np.abs(d) - 3, 0) / 8) * 0.6 * np.clip((pad - 5 - d) / 8, 0, 1)
        a = np.maximum(np.maximum(line, dark), glow); return (np.maximum(line, glow * (1 - dark)))[..., None] * np.array([0.05, 0.85, 0.66], 'float32'), a  # bright line, dark edge: easy to see on white and on black
    def ringing(self, now):
        """Called on every turn of the loop. True while a ring is up."""
        if self.box != self.drawn:
            if self.hr: self.u.ShowWindow(self.hr, 0)
            if self.rpic: self.g.DeleteObject(self.rpic[1]); self.g.DeleteDC(self.rpic[0]); self.rpic = None
            self.drawn = self.box
            if self.box:
                x, y, w, h = self.box; pad = 26
                if not self.hr: self.hr = self.u.CreateWindowExW(0x08000000 | 0x80000 | 0x80 | 0x20 | 0x8, 'PCRemoteJarvis', 'Jarvis pointer', 0x80000000, 0, 0, 10, 10, None, None, None, None)
                rgb, a = self.halo(w, h, pad); rgb = np.minimum(np.clip(rgb, 0, 1), a[..., None]); H, W = a.shape; self.rpic = self.picture(W, H); px = self.rpic[2]
                px[..., 0], px[..., 1], px[..., 2], px[..., 3] = rgb[..., 2] * 255, rgb[..., 1] * 255, rgb[..., 0] * 255, a * 255; self.rat = (x - pad, y - pad, W, H); self.r0 = now; self.fade(now); self.u.ShowWindow(self.hr, 4); self.u.SetWindowPos(self.hr, -1, 0, 0, 0, 0, 0x1 | 0x2 | 0x10)
        elif self.box: self.fade(now)
        return bool(self.box)
    def fade(self, now):
        x, y, W, H = self.rat; k = min(1, (now - self.r0) / 0.25) * (0.78 + 0.22 * math.cos((now - self.r0) * 4.2))
        pos, size, src, how = (ctypes.c_long * 2)(x, y), (ctypes.c_long * 2)(W, H), (ctypes.c_long * 2)(0, 0), (ctypes.c_ubyte * 4)(0, 0, max(0, min(255, int(255 * k))), 1)
        self.u.UpdateLayeredWindow(self.hr, None, ctypes.byref(pos), ctypes.byref(size), self.rpic[0], ctypes.byref(src), 0, ctypes.byref(how), 2)
    def loop(self):
        msg = (ctypes.c_byte * 64)(); bad = False
        while True:
            while self.u.PeekMessageW(ctypes.byref(msg), None, 0, 0, 1): self.u.DispatchMessageW(ctypes.byref(msg))
            try: up = self.ringing(time.time())
            except Exception as e: up = False; self.box = self.drawn = None; log(f'ring: {type(e).__name__}: {e}')
            if not self.mode and not self.on: self.ev.wait(0.04 if up else 0.25); self.ev.clear(); continue
            try:
                now = time.time()
                if self.mode and not self.on: self.on = True; self.out = 0.0; self.t0 = now; self.place()
                elif self.mode: self.out = 0.0
                elif not self.out: self.out = now
                ok = self.put(*self.frame(now))
                if now == self.t0: self.u.ShowWindow(self.hw, 4)
                if now == self.t0 or int(now * 2) != int((now - 0.04) * 2): self.u.SetWindowPos(self.hw, -1, 0, 0, 0, 0, 0x1 | 0x2 | 0x10)
                if not ok and not bad: bad = True; log('window: Windows did not draw it')
                if self.out and now - self.out > 0.3: self.on = False; self.u.ShowWindow(self.hw, 0); continue
                if self.mode == 'ask' and now - max(self.t0, self.since) > 1.5: self.ev.clear(); self.ev.wait(0.5)  # nothing moves while he waits, so hardly draw
                else: time.sleep(max(0.012, 0.033 - (time.time() - now)))
            except Exception as e:
                if not bad: bad = True; log(f'window: {type(e).__name__}: {e}')
                time.sleep(0.2)
                if not self.mode: self.on = False; self.u.ShowWindow(self.hw, 0)

class NoOrb:
    def show(self, *a): pass
    def tint(self, t): pass
    def point(self, box): pass
    def hide(self): pass
    level = 0.0

# ---- One picture of the screen you are using, only when you ask him to look
SEE = r"\b(?:look at (?:my|the|this) ?(?:screen|page|error|window|picture)?|(?:what(?:'s| is| does)|read|explain|help me with|translate|summari[sz]e) (?:me )?(?:(?:all )?(?:of )?(?:this|that|the|my) )?(?:(?:on|is on|at) )?(?:(?:my|the|this) )?(?:screen|error|pop ?-?up|message|warning|page|window)|on (?:my|the) screen|what am i looking at|what is this|what's this|what does this (?:say|mean))\b"
def screen_png(most=1600):
    """Taken with Windows' own drawing tools and packed as a PNG here."""
    from ctypes import wintypes as w
    import struct, zlib
    u, g = ctypes.WinDLL('user32'), ctypes.WinDLL('gdi32'); H, I = ctypes.c_void_p, ctypes.c_int
    for f, res, args in ((u.GetForegroundWindow, H, []), (u.MonitorFromWindow, H, [H, w.DWORD]), (u.GetMonitorInfoW, I, [H, H]), (u.GetDC, H, [H]), (u.ReleaseDC, I, [H, H]), (g.CreateCompatibleDC, H, [H]), (g.CreateDIBSection, H, [H, H, w.UINT, H, H, w.DWORD]), (g.SelectObject, H, [H, H]), (g.SetStretchBltMode, I, [H, I]), (g.StretchBlt, I, [H, I, I, I, I, H, I, I, I, I, w.DWORD]), (g.DeleteObject, I, [H]), (g.DeleteDC, I, [H]), (g.GdiFlush, I, [])): f.restype, f.argtypes = res, args
    info = (ctypes.c_long * 10)(); info[0] = 40
    if not u.GetMonitorInfoW(u.MonitorFromWindow(u.GetForegroundWindow(), 1), ctypes.byref(info)): raise OSError('no screen')
    l, t, r, b = info[1:5]; sw, sh = r - l, b - t; k = min(1.0, most / max(sw, sh)); W, Hh = int(sw * k), int(sh * k)
    src = u.GetDC(None); dc = g.CreateCompatibleDC(src); hd = (ctypes.c_byte * 40)(); np.frombuffer(hd, 'int32')[:4] = [40, W, -Hh, 1 | 32 << 16]; bits = ctypes.c_void_p(); bm = g.CreateDIBSection(dc, ctypes.byref(hd), 0, ctypes.byref(bits), None, 0); old = g.SelectObject(dc, bm)
    try:
        g.SetStretchBltMode(dc, 4)
        if not g.StretchBlt(dc, 0, 0, W, Hh, src, l, t, sw, sh, 0x00CC0020): raise OSError('could not copy the screen')
        g.GdiFlush(); a = np.frombuffer((ctypes.c_ubyte * (W * Hh * 4)).from_address(bits.value), 'uint8').reshape(Hh, W, 4)[..., 2::-1].copy()
    finally: g.SelectObject(dc, old); g.DeleteObject(bm); g.DeleteDC(dc); u.ReleaseDC(None, src)
    return png(a)
def png(a):
    """Fewer colours keep it small enough to send, and words stay easy to read."""
    import struct, zlib
    h, w = a.shape[:2]
    for step in (8, 16, 32):
        q = (a // step * step).astype('int16'); d = q.copy(); d[1:] -= q[:-1]; raw = np.concatenate([np.full((h, 1), 2, 'uint8'), (d & 255).astype('uint8').reshape(h, w * 3)], 1).tobytes(); z = zlib.compress(raw, 6)
        if len(z) < 2_800_000: break
    c = lambda n, x: struct.pack('>I', len(x)) + n + x + struct.pack('>I', zlib.crc32(n + x)); return b'\x89PNG\r\n\x1a\n' + c(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + c(b'IDAT', z) + c(b'IEND', b'')

# ---- Putting it together
MORE = r"^\W*(?:(?:and|also|then|now|actually|no|ok|okay|yes|yeah|please|can you|could you|jarvis|hey)\W+)*(?:open|close|quit|play|watch|pause|resume|skip|next|stop|turn|set|volume|mute|unmute|lock|sleep|shut|restart|remind|remember|forget|cancel|what|what's|whats|who|who's|when|where|how|is|are|do|does|did|can|could|will|tell|show|find|put|switch|use|make|type|google|search|look|read|clip|save|join|start|launch|good morning|minimi[sz]e|maximi[sz]e|timer|add|move|try|again|undo|undeafen|use|switch|deafen|unmute|reopen|bring back|put it back|louder|quieter|click|press|scroll|tap|select|walk|let me know|warn|watch|fill)\b"
CUT = r"^\W*(?:stop|wait|hold on|cancel|no\b(?!w)|nope|not that|actually|i meant|wrong|the other)\b"
HALT = r"\W*(?:(?:no|please|ok|okay|just)\W+)*(?:stop(?: it| that| now| there)?|wait|hold on|cancel(?: that)?|never ?mind|enough|leave it|forget it|no|quit|don.?t)\W*"
SHOW = r"\b(?:show me where|where (?:do|should|would|can) i (?:click|press|tap|go|find)|where(?:'s| is) the .{2,40} (?:button|setting|option|menu|tab|link|icon)|point (?:to|at|out)|which (?:button|one do i (?:press|click)))\b"
GUIDE = r"\b(?:show me how|walk me through|guide me|step by step|teach me how|help me find my way)\b"
WORK = r"^\W*(?:(?:and|also|then|now|ok|okay|please|can you|could you|just|jarvis)\W+)*(?:click|press|tap|hit|select|scroll|fill (?:in|out)|tick|untick|go back|(?:use|do) (?:this|the|my) (?:app|page|window|site|website)\b|do (?:this|it) for me|on (?:this|the) (?:page|site|window|app)|in (?:this|the) (?:page|site|window|app))\b|\b(?:and|then) (?:click|press|tap|scroll|fill in|select)\b"
WATCHES = r"\b(?:(?:tell|let|warn|alert|notify) me(?: know)? (?:when|once|as soon as|if)|stop watching|(?:watch|keep an eye on) (?:this|that|it|the (?:screen|window|page)))\b"
FIXES = r"^\W*(?:(?:no|nah|nope|wait|sorry|oops|actually)\W+)*(?:i (?:meant|mean|said)|not that|wrong (?:one|app)|(?:the )?other one)\b"
# How long to wait after you stop, on top of the quarter second it takes to notice. Words that nearly always have more after them get the full wait.
UNDONE = r"\b(?:and|then|also|plus|or|but|um+|uh+|to|the|a|an|my|your|his|her|with|for|of|at|in|on|by|from|as|is|are|was|if|when|than|about|into|open|play|close|launch|start|set|make|put|move|find|search|google|what|how|who|where|why|which|can|could|would|i|you|it s|percent of|turn|volume|shut)\W*$|,\W*$"
WORDY = r"^\W*(?:(?:please|can you|could you|and|then|also)\W+)*(?:type|write|note|make a note|remember|remind|search|google|look up|find|teach|when|if|every|save this|i\b|tell me about|explain)\b"
def before(t):
    """What you asked for just before his name, as in "open Discord, Jarvis". Only the last sentence, and only if it is something he could do."""
    m = re.search(r'([^.?!]*?)[\s,.!?]*\b' + NAME + r'\b(?:\W*$|\W*(?=(?:and|then|also|plus)\b))', t, re.I); x = re.sub(r'^\W*(?:(?:hey|so|um+|uh+)\W+)*', '', m[1]).strip() if m else ''
    return x if x and re.search(MORE, x, re.I) and not unfinished(x) and (len(x.split()) > 1 or re.fullmatch(r'pause|resume|skip|next|mute|unmute|lock|undo|stop|louder|quieter', x, re.I)) else ''
def unfinished(t): return bool(re.search(TAIL, t, re.I)) and not re.search(r'\b(?:what|which|is|are)\b.*\bopen\W*$', t, re.I)  # "what is open?" is all of it
def wait_for(t, asked=False):
    if len(t.split()) > 2 and t.rstrip().endswith('?') and not re.match(r'\W*(?:can|could|would|will) you\b', t, re.I): return 0.1
    t = re.sub(r'[.?!\s]+$', '', t)
    if not t or re.search(UNDONE, t, re.I) or re.match(WORDY, t, re.I): return 0.9
    p = r"^\W*(?:(?:please|can you|could you|now|ok|okay|actually)\W+)*"
    if re.match(p + r'(?:open|launch|start|load)\b', t, re.I): return 0.6  # these start straight away, so only his reply waits in case of an "and"
    if re.match(p + r'(?:click|press|scroll|tap|select|hit|go to|walk|show me)\b', t, re.I): return 0.5  # often several steps
    if re.match(p + r'(?:close|quit|play|join)\b', t, re.I): return 0.3
    if re.match(ANSWER, t, re.I) or re.search(MORE, t, re.I) or re.match(p + r'(?:clip|undo|deafen|undeafen|un ?mute|mute|good|call|game|gaming|show|how|who|save|switch|use|reopen|done)\b', t, re.I): return 0.1
    return 0.3 if asked else 0.9  # not something he knows, so it may be half a word
EARLY = r"\W*(?:open|launch|load up|start up)(?: up)? \w[\w' .&-]{1,40}\W*"
class Cut(Exception):
    """You said his name while he was talking."""
HELLO = ('Yes, sir?', 'Sir?', 'At your service.', 'How can I help?')
class Jarvis:
    cut = ahead = None; halt = threading.Event()
    def __init__(self, orb):
        self.orb, self.pressed, self.quit, self.busy = orb, threading.Event(), threading.Event(), False; self.typing = threading.Event()
        self.news, self.follow, self.worn, self.q, self.fresh = [], True, None, None, False
        self.server, self.ears, self.voice = Server(), Ears(), Voice(); self.mic, self.speaker = Mic(), Speaker(self.voice.rate)
    def level(self, v): self.orb.level = max(self.orb.level, v)
    def talk(self, text):
        t = speakable(text)
        if not t: return
        self.orb.show('talk', text[:160])
        if os.path.exists(QUIET): time.sleep(min(4, 1.2 + len(t) / 25)); return
        over = threading.Event(); ear = threading.Thread(target=self.cutting, args=(over,), daemon=True) if os.path.exists(WAKE) and self.mic.s else None; self.cut = None
        if ear: ear.start()
        try: self.speaker.say(self.voice, t, self.level)
        except Exception as e: log(f'speaking: {type(e).__name__}: {e}'); time.sleep(1.5)
        finally:
            over.set()
            if ear: ear.join(5)
        if self.cut is not None: raise Cut()
    def hear(self, head=None, first=5.0, early=False, most=20.0, drop=None, lead=0.9):
        """What you said. If it ends with "and" or a comma, he waits for the rest."""
        text, got = '', [0, '']
        def words(a):
            if got[0] != len(a): got[:] = len(a), self.ears.words(a)
            return got[1]
        def done(a):
            t = tidy(words(a), head is not None and not text)
            if early and not text: self.early(t)
            return wait_for(t, head is None and not early)
        def enough(a, sure): t = tidy(words(a), True); return t and (sure or wait_for(t) < 0.9)
        for n in range(4):
            self.orb.show('listen', text); a = listen(self.ears, self.mic, None if n else head, 3.0 if n else first, most, show=self.level, enough=None if n or head is None else enough, done=done, drop=drop and (lambda a: drop(words(a))), lead=lead)
            if a is None: break
            text = (text + ' ' + words(a)).strip()
            if not unfinished(text): break
        if text: self.orb.show('think', text)
        return text
    # -- Being cut off, and working inside apps
    def cutting(self, over):
        """While he talks, his name cuts him off. His own voice doesn't count, because he never says it."""
        ring = []
        try:
            self.mic.open(); self.mic.flush()
            while not over.is_set():
                a = self.mic.read(0.2)
                if a is None: continue
                ring = (ring + [a])[-20:]
                if self.ears.woke(a) and self.ears.named(np.concatenate(ring), True): self.cut = np.concatenate(ring); self.speaker.stop.set(); return
        except Exception as e: log(f'listening while talking: {type(e).__name__}: {e}')
    def side(self, work, more=False):
        """Wait for something to finish while listening for "stop" or a correction. Returns what you said, if it was meant for him."""
        got, quiet, lead = [], 0, []  # if you are part way through saying something, he waits for the end of it before the next step
        while work.is_alive() or got and len(got) < 45:
            if self.halt.is_set(): return 'stop'
            if not os.path.exists(WAKE): work.join(0.1); continue
            self.mic.open(); a = self.mic.read(0.2)
            if a is None: continue
            self.ears.vad.accept_waveform(a)
            while not self.ears.vad.empty(): self.ears.vad.pop()
            if self.ears.vad.is_speech_detected(): got = got or lead; got.append(a); quiet = 0
            elif got: got.append(a); quiet += 1
            lead = (lead + [a])[-4:]
            if got and (quiet >= 5 or len(got) > 80):
                t = self.ears.words(np.concatenate(got)); got, quiet, lead = [], 0, []
                if is_name(t) or re.search(CUT, t, re.I) or more and re.match(r'\W*(?:and|then|also|plus|oh)\b', t, re.I) and re.search(MORE, t, re.I): return tidy(t, True) or 'stop'
    def background(self, f):
        """Run something and listen meanwhile. Returns its answer and anything you said."""
        box = {}; t = threading.Thread(target=lambda: box.update(r=f()), daemon=True); t.start(); said = self.side(t); return t, box, said
    def work(self, text, how):
        """Go through a job one step at a time. The server picks each step, and the PC checks it."""
        self.halt.clear(); self.ears.vad.reset(); self.orb.show('think', {'do': 'On it', 'show': 'Looking for it', 'guide': 'Looking'}[how]); b = {'do': 'start', 'text': text, 'how': how}; pid = None; t0 = time.time()
        try:
            while True:
                t, box, said = self.background(lambda b=b: self.server.post('task', b))
                if said and re.fullmatch(HALT, said, re.I):
                    if not pid: t.join(30); pid = (box.get('r') or {}).get('id')
                    self.server.post('task', {'do': 'stop', 'id': pid}); return self.talk('Stopped.')
                t.join(90); r = box.get('r') or {'done': True, 'say': 'I can\'t reach the server PC right now.'}; pid = r.get('id') or pid
                if not r.get('id') and 'done' not in r: return self.talk(r.get('say') or 'That did not work.')
                b = {'do': 'next', 'id': pid, **({'note': said} if said else {})}
                if r.get('box'):
                    self.orb.point(r['box']); self.talk(r.get('say') or 'It is here.')
                    if r.get('done'): return self.linger(7)
                    t0 = time.time(); self.orb.show('listen', r.get('say') or ''); continue
                if r.get('done'): self.orb.point(None); self.talk(r.get('say') or ''); return self.do(said) if said else None
                if r.get('wait'):
                    if time.time() - t0 > 150: self.server.post('task', {'do': 'stop', 'id': pid}); return self.talk('I will leave it there. Ask me again when you are ready.')
                    continue
                if how == 'guide': self.orb.point(None); self.orb.show('think', 'Looking')
                if r.get('ask') and not said:
                    self.talk(r['ask']); a = self.answer(); y = yes_no(a)
                    if y is None and a: self.talk('Yes, or no?'); y = yes_no(self.answer())
                    if not y:
                        x = re.sub(r'^\W*(?:no|nope|nah|wait|stop)\b[\s,.!]*', '', a or '', flags=re.I)
                        if len(x.split()) > 2: b['note'] = x; self.orb.show('think', x); continue  # "no, the other one at the top"
                    b['yes'] = bool(y); self.orb.show('think'); continue
                if r.get('doing'): self.orb.show('think', r['doing'][:80])
        except Cut:
            if pid: self.server.post('task', {'do': 'stop', 'id': pid})
            raise
        finally: self.orb.point(None)
    def linger(self, s):
        """Leave the ring up for a moment, or until you click."""
        end = time.time() + s; self.orb.hide()
        while time.time() < end and not self.pressed.is_set() and not self.halt.is_set():
            if WIN and ctypes.windll.user32.GetAsyncKeyState(1) & 0x8000: time.sleep(0.25); return
            time.sleep(0.03)
    def early(self, t):
        """You paused after "open Siege": start on it now, and keep listening in case there is more."""
        if self.ahead: return
        if not re.fullmatch(EARLY, t, re.I) or re.search(TAIL, t, re.I) or re.search(r'\b(?:left|right|and|then|when|if|on|in|at|to|with|not|don.?t|screen|side)\b', t, re.I): return
        box = {}; w = threading.Thread(target=lambda: box.update(r=self.server.post('ask', {'text': t})), daemon=True); w.start(); self.ahead = (t, w, box); self.orb.show('listen', t)
    def finish(self, text):
        """Join up what was already started with the rest of what you said."""
        if not self.ahead: return False
        (t, w, box), self.ahead = self.ahead, None; k = lambda x: re.findall(r'[a-z0-9]+', x.lower()); a, b = k(t), k(text)
        said = self.meanwhile(w); r = box.get('r') or {'say': 'I can\'t reach the server PC right now.'}
        if a == b: self.carry(r, said); return True
        if said: text = text.rstrip('.!? ') + ' and ' + re.sub(r'^\W*(?:and|then|also|plus|oh)\b\W*', '', said, flags=re.I); b = k(text)
        rest = ' '.join(b[len(a):])
        if re.match(r'(?:no |oh )?(?:never ?mind|cancel|stop|forget it)\b', rest): self.talk('Sorry, I had already started.'); return True
        if b[:len(a)] != a or not re.match(r'(?:and|then|also|plus)\b', rest): return False  # it changed its meaning, so do the whole thing
        rest = re.sub(r'^\W*(?:\S+\W+){%d}' % len(a), '', text) if len(text.split()) == len(b) else rest
        if r.get('confirm') or r.get('choices'): self.reply(r)
        else: self.orb.show('talk', str(r.get('say') or '')[:92])
        self.do(re.sub(r'^\W*(?:and|then|also|plus)\b\W*', '', rest, flags=re.I)); return True
    def teach(self):
        """Hear you say his name six times and remember how it comes out. Only those few words are kept, never the sound."""
        os.remove(TEACH); self.mic.open(); self.talk('Say my name each time you see the light. Six times.'); heard, new, knew = 0, [], 0
        for i in range(6):
            time.sleep(0.3); self.mic.flush(); self.orb.show('listen', f'Say "Jarvis" ({i + 1} of 6)'); a = listen(self.ears, self.mic, None, 6.0, 4.0, 0.6, self.level)
            if a is None: continue
            t = re.sub(r"[^a-z' ]", '', self.ears.words(a).lower()).strip(); t = re.sub(r'^(?:hey|hi|ok|okay) ', '', t)
            if not t: continue
            heard += 1; self.orb.show('think', 'Got it')
            if is_name(t): knew += 1
            elif len(t) > 3 and len(t.split()) < 4 and difflib.SequenceMatcher(None, t.replace(' ', ''), 'jarvis').ratio() >= 0.4 and t not in new: new.append(t)
        try: old = json.load(open(VOICEFILE, encoding='utf8')).get('names', [])
        except (OSError, ValueError, AttributeError): old = []
        with open(VOICEFILE, 'w', encoding='utf8') as h: json.dump({'names': list(dict.fromkeys([*new, *old]))[:20]}, h)
        learn_names()
        self.talk('I could hardly hear you. Check which microphone Windows is using, then try again.' if heard < 3 else f'Thank you. I learned {len(new)} new way{"" if len(new) == 1 else "s"} you say it.' if new else 'Thank you. I heard you clearly.' if knew >= 4 else 'I heard you, but some of those did not sound like my name. Try again a little slower.')
    def answer(self):
        """A reply to a question Jarvis just asked."""
        self.mic.open(); self.mic.flush(); self.speaker.chime(); time.sleep(0.2); self.mic.flush(); return self.hear(first=6.0)
    def turn(self, head=None, asked=''):
        self.ahead = None; text = tidy(self.hear(head, 5.0 if head is None else 0.9 if asked else 2.2, True, lead=0.1 if asked else 0.9), head is not None) or tidy(asked)
        if asked and text != tidy(asked) and re.match(r'\W*(?:and|then|also|plus)\b', text, re.I): text = asked + ' ' + text  # "open Discord, Jarvis, and play some music"
        if not self.q and re.fullmatch(r'\W*yes\W*', text, re.I): text = ''  # his own name, half heard
        if not text:  # just "Jarvis" with nothing after it
            if head is None: return
            self.talk(HELLO[int(time.time()) % len(HELLO)]); text = tidy(self.answer())
            if not text: return
        if self.q and re.fullmatch(ANSWER, text, re.I): self.ahead = None; self.do(text); return True
        if re.fullmatch(r'\W*(never ?mind|cancel|stop|nothing|forget it|go away|no thanks?)\W*', text, re.I): return
        if not self.finish(text): self.do(text)
        return True
    def do(self, text):
        how = 'guide' if re.search(GUIDE, text, re.I) else 'show' if re.search(SHOW, text, re.I) else 'do' if re.search(WORK, text, re.I) else ''
        if re.search(WATCHES, text, re.I): self.orb.show('think', text); return self.reply(self.server.post('task', {'do': 'watch', 'text': text}))
        if how and os.path.exists(CLICK): return self.work(text, how)
        if how and (how != 'do' or not re.search(r'\b(?:press|hit|select) (?:play|pause|next)\b', text, re.I)): return self.talk('Clicking for you is turned off. Right-click my icon near the clock and tick "Let Jarvis click for me". The words on your window then go to Groq when you ask.')
        if re.search(SEE, text, re.I) and not re.search(r'\bopen\b(?!.*\berror)|\bprint', text, re.I):
            if not os.path.exists(LOOK): return self.talk('Looking at your screen is turned off. Right-click my icon near the clock and tick "Let Jarvis look at my screen". Each time you ask, one picture goes to Groq.')
            self.orb.show('think', 'Looking at your screen')
            try: pic = screen_png()
            except Exception as e: log(f'screen: {type(e).__name__}: {e}'); return self.talk('I could not get a picture of your screen.')
            return self.reply(self.server.look(text, pic))
        self.orb.show('think', text); box = {}; t = threading.Thread(target=lambda: box.update(r=self.server.post('ask', {'text': text})), daemon=True); t.start()
        said = self.meanwhile(t); self.carry(box.get('r') or {'say': 'I can\'t reach the server PC right now.'}, said)
    def meanwhile(self, t):
        """Wait for the server, and if it takes a moment, hear anything you add. Quick answers are not held up."""
        self.ears.vad.reset(); t.join(0.4); said = self.side(t, True) if t.is_alive() else None; t.join(90); return said
    def carry(self, r, said):
        """Give the answer. If you carried on while he was thinking, the first part is only shown, and he gets on with the rest."""
        if not said: return self.reply(r)
        if re.fullmatch(HALT, said, re.I): self.orb.show('talk', str(r.get('say') or '')[:92]); time.sleep(1.6); return  # shown, because it may already have happened, but not read out
        if any(r.get(k) for k in ('confirm', 'choices', 'quick', 'try')): self.reply(r)
        else: self.orb.show('talk', str(r.get('say') or '')[:92])
        self.do(re.sub(r'^\W*(?:and|then|also|plus|oh)\b\W*', '', said, flags=re.I))
    def dictate(self):
        """Hold Ctrl + Alt + D and talk. When you let go, it is typed where your cursor is. Nothing is sent to a server."""
        u = ctypes.windll.user32; u.GetForegroundWindow.restype = ctypes.c_void_p; win, t0, got = u.GetForegroundWindow(), time.time(), []; down = lambda k: u.GetAsyncKeyState(k) & 0x8000
        self.orb.show('listen', 'Dictating'); self.mic.open(); self.mic.flush()
        while down(0x44) and time.time() - t0 < 90 and not self.quit.is_set():
            a = self.mic.read(0.2)
            if a is not None: got.append(a); self.level(float(np.sqrt((a ** 2).mean())))
        for _ in range(3):  # the end of the last word
            a = self.mic.read(0.15)
            if a is not None: got.append(a)
        if time.time() - t0 < 0.7 or not got: self.orb.show('talk', 'Hold Ctrl, Alt and D while you talk.'); time.sleep(1.8); return
        self.orb.show('think', 'Dictating'); text = ' '.join(x for x in (self.ears.words(np.concatenate(got[i:i + 250])) for i in range(0, len(got), 250)) if x)
        while time.time() - t0 < 100 and any(down(k) for k in (0x11, 0x12, 0x44, 0x5B, 0x5C)): time.sleep(0.03)
        if not text: self.orb.show('talk', 'I did not hear anything.'); time.sleep(1.5); return
        if u.GetForegroundWindow() != win: self.orb.show('talk', 'You changed windows, so I did not type it.'); time.sleep(2.2); return
        for piece in re.findall(r'.{1,450}(?:\s|$)|\S{1,450}', re.sub(r'\s+', ' ', text).strip() + ' '):
            no = 'You changed windows, so I stopped.' if u.GetForegroundWindow() != win else type_out(piece)
            if no: self.orb.show('talk', no); time.sleep(2.4); return
    def more(self):
        """After an answer he listens a little longer, so you can carry on without his name. Anything that isn't clearly for him is ignored."""
        for _ in range(8):
            if not self.follow or self.quit.is_set() or self.speaker.stop.is_set(): return
            self.mic.open(); time.sleep(0.25); self.mic.flush(); text = tidy(self.hear(first=2.5, most=12.0, drop=lambda x: not any(re.search(p, tidy(x, True), re.I) for p in (MORE, FIXES, ANSWER))))
            if self.q and text and re.fullmatch(ANSWER, text, re.I): self.do(text); continue
            text = tidy(text, True)
            if text and re.search(FIXES, text, re.I): self.do(text); continue
            if not text or re.match(r"^\W*(?:no|nope|nah|nothing|thanks|thank you|that's (?:all|it)|all good|cheers|never ?mind|bye|good ?night$)\b", text, re.I) or not re.search(MORE, text, re.I): return
            self.do(text)
    def tell(self):
        """Something to say without being asked, such as a reminder."""
        while self.news and not self.pressed.is_set():
            x = self.news.pop(0); self.mic.close(); self.orb.show('talk', x[:92]); self.speaker.chime(); time.sleep(0.45); self.talk(x)
    def rest(self):
        """Put the panel away, unless he is waiting for an answer. Then the question stays up until you give one."""
        if self.q: self.orb.show('ask', self.q['short'])
        else: self.orb.hide()
    def wonder(self):
        """Ask a question about a routine. He only opens the microphone for the answer if he is allowed to listen for his name."""
        self.fresh = False; self.mic.close(); self.speaker.chime(); time.sleep(0.45); self.talk(self.q['text'])
        if not os.path.exists(WAKE) or not self.q: return
        a = tidy(self.answer())
        if a and self.q: self.do(a)
    def fetch(self):
        """Ask the server for news every few seconds."""
        wait = 4
        while not self.quit.wait(wait):
            r = self.server.post('news', {}, timeout=10); wait = 4 if 'news' in r else 20
            if isinstance(r.get('news'), list): self.news += [str(x)[:240] for x in r['news']]; self.follow = r.get('follow') is not False
            if 'question' in r:
                x, old = r['question'], self.q; self.q = {'id': str(x.get('id')), 'text': str(x.get('text'))[:240], 'short': str(x.get('short') or x.get('text'))[:120]} if isinstance(x, dict) and x.get('text') else None
                if self.q and x.get('new'): self.fresh = True
                if (self.q or {}).get('id') != (old or {}).get('id') and not self.busy and not self.fresh: self.rest()
            if 'tint' in r and r['tint'] != self.worn: self.worn = r['tint']; self.orb.tint(self.worn)
    def reply(self, r, depth=0):
        say = str(r.get('say') or r.get('error') or 'Done.')
        if r.get('choices') and depth < 2:
            c = r['choices'][:5]; self.talk(re.sub(r'\s*Which one\?\s*$', '', say) + ' ' + ', '.join(f'{["first", "second", "third", "fourth", "fifth"][i]}, {re.sub(r" [(].*", "", x["label"])}' for i, x in enumerate(c)) + '. Which one?')
            x = pick(self.answer(), c)
            return self.reply(self.server.post('choice', {'do': x['do'], 'name': x['name']}), depth + 1) if x else self.talk('Left it alone.')
        self.talk(say)
        if r.get('quick') and depth < 3:
            a = tidy(self.answer())
            if a: self.orb.show('think', a); return self.reply(self.server.post('ask', {'text': a}), depth + 1)
            return
        if r.get('try') and depth < 2: return self.work(r['try'], 'do') if yes_no(self.answer()) else self.talk('Left it alone.')
        if r.get('confirm') and depth < 2:
            if r['confirm'] == 'server': return self.talk('That one needs your phone.')
            y = yes_no(self.answer())
            if y is None: self.talk('Yes, or no?'); y = yes_no(self.answer())
            if not y: return self.talk('Left it alone.')
            self.orb.show('think'); a = self.server.post('action', {'action': r['confirm']}, r.get('device', ''))
            self.talk(a.get('say') or a.get('error') or {'afterdl': 'I will shut it down when the downloads finish.', 'night': 'Good night, sir.'}.get(r['confirm'], 'Timer set.' if r['confirm'].startswith('timer') else 'Done.'))
    def run(self):
        """Wait for the word or the key. The microphone is open only while one of them needs it."""
        wait, last, ring = 1.0, 0.0, []
        while not self.quit.is_set():
            try:
                on = os.path.exists(WAKE)
                self.halt.clear()
                if self.cut is not None: head, self.cut = self.cut, None; self.busy = True; self.orb.show('listen'); self.mic.open(); self.turn(head) and self.more()
                elif self.news: self.busy = True; self.tell()
                elif self.fresh and self.q: self.busy = True; self.wonder()
                elif os.path.exists(TEACH): self.busy = True; self.teach()
                elif self.typing.is_set(): self.typing.clear(); self.pressed.clear(); self.busy = True; self.dictate()
                elif self.pressed.is_set():
                    self.pressed.clear(); self.busy = True; self.orb.show('listen'); self.mic.open(); self.mic.flush(); self.speaker.chime(); time.sleep(0.2); self.mic.flush(); self.turn() and self.more()
                elif on:
                    if self.mic.s and time.time() - self.mic.since > 600: self.mic.close()  # every 10 minutes, follow any change of microphone
                    self.mic.open(); a = self.mic.read()
                    if a is None:
                        if not last: last = time.time()
                        if time.time() - last > 5: raise OSError('no sound from the microphone')
                        continue
                    last = 0.0; ring = (ring + [a])[-50:]
                    hit = self.ears.woke(a)
                    if not (self.ears.began(a) or hit) or not self.ears.named(np.concatenate(ring[-20:]), hit or self.ears.early): continue
                    self.busy = True; self.orb.show('listen'); self.speaker.chime(); self.turn(np.concatenate(ring[-20:]), before(self.ears.words(np.concatenate(ring)))) and self.more()
                else:
                    if self.mic.s: self.mic.close()
                    ring = []; self.pressed.wait(0.4); wait = 1.0; continue
                if wait > 1.0: state('ready')
                wait = 1.0
            except Cut: pass  # straight back round to hear what you want
            except Exception as e:  # unplugged headset, sleep, a sound driver restarting
                log(f'{type(e).__name__}: {e}'); self.mic.close(); last = 0.0
                if self.busy: self.orb.show('talk', 'My microphone or speakers had a problem.'); time.sleep(2)
                state('ready, but he can\'t use a microphone'); self.quit.wait(wait); wait = min(60, wait * 2)
            finally:
                if self.busy and self.cut is None: self.busy = False; self.rest(); ring = []; self.ears.fresh(); self.mic.flush()
        self.mic.close()

def type_out(text):
    """Ask the helper on this PC to type it. It checks for a normal text box first, so never a password box, and it never presses Enter. Returns what went wrong, if anything."""
    try:
        with open(os.path.join(DIR, 'key.txt'), encoding='utf-8-sig') as h: key = h.read().strip()
        r = urllib.request.Request('http://127.0.0.1:8765/api/jarvis', json.dumps({'do': 'dictate', 'text': text}).encode(), {'X-Key': key, 'Content-Type': 'application/json'})
        with urllib.request.build_opener(urllib.request.ProxyHandler({})).open(r, timeout=20) as x: return str(json.load(x).get('no') or '')
    except (OSError, ValueError) as e: log(f'dictation: {type(e).__name__}'); return 'I could not type that.'
def hotkey(j):
    """Ctrl + Alt + J to talk to him, and Ctrl + Alt + D to dictate."""
    u = ctypes.windll.user32
    if not u.RegisterHotKey(None, 2, 0x4000 | 1 | 2, 0x44): log('Ctrl+Alt+D is already used by another app, so dictation is off')
    if not u.RegisterHotKey(None, 1, 0x4000 | 1 | 2, 0x4A): log('Ctrl+Alt+J is already used by another app'); state('ready, but Ctrl+Alt+J is used by another app'); return
    from ctypes import wintypes
    m = wintypes.MSG()
    while u.GetMessageW(ctypes.byref(m), None, 0, 0) > 0:
        if m.message == 0x312:
            if m.wParam == 2:
                if not j.busy: j.typing.set(); j.pressed.set()
            elif j.busy: j.speaker.stop.set(); j.halt.set()  # pressing it again stops Jarvis talking
            else: j.pressed.set()

def main():
    os.makedirs(HOME, exist_ok=True)
    if '--unpack' in sys.argv:  # take only the files that are needed out of a downloaded model
        import tarfile
        src, to = sys.argv[sys.argv.index('--unpack') + 1:][:2]; os.makedirs(to, exist_ok=True); e = '-epoch-12-avg-2-chunk-16-left-64'
        want = {'tokens.txt', f'encoder{e}.int8.onnx', f'decoder{e}.onnx', f'joiner{e}.int8.onnx'}
        with tarfile.open(src, 'r:bz2') as t:
            for m in t:
                n = m.name.replace('\\', '/').split('/')[-1]
                if m.isfile() and n in want and m.size < 100_000_000:
                    with t.extractfile(m) as a, open(os.path.join(to, n), 'wb') as b:
                        while (x := a.read(1 << 20)): b.write(x)
        return
    if '--setup' in sys.argv:  # fetch the voice once, then check that everything loads and works together
        t = time.time(); v = Voice(); e = Ears(); t = time.time(); a = v.make('Opening Siege for you now, sir.'); made = time.time() - t
        n = int(len(a) * RATE / v.rate); b = np.interp(np.linspace(0, len(a) - 1, n), np.arange(len(a)), a).astype('float32'); t = time.time(); w = e.words(b); print(json.dumps({'voice': round(made, 2), 'hear': round(time.time() - t, 2), 'heard': w})); sys.exit(0 if 'you now' in w.lower() else 3)
    if WIN:
        ctypes.windll.kernel32.CreateMutexW(None, False, 'PCRemoteJarvis')
        if ctypes.windll.kernel32.GetLastError() == 183: return
        try: ctypes.windll.shcore.SetProcessDpiAwareness(1)
        except Exception: pass
    with open(PIDFILE, 'w') as h: h.write(str(os.getpid()))
    state('starting')
    learn_names()
    try: orb = Stage()
    except Exception as e:
        log(f'window: {type(e).__name__}: {e}')
        try: orb = Orb()  # the plain one in the corner
        except Exception: orb = NoOrb()
    box = {}
    def work():
        try: j = box['j'] = Jarvis(orb)
        except Exception as e: log(f'could not start: {type(e).__name__}: {e}'); state('problem: could not start'); os._exit(1)
        state('ready')
        if WIN: threading.Thread(target=hotkey, args=(j,), daemon=True).start()
        threading.Thread(target=j.fetch, daemon=True).start()
        try: j.run()
        except BaseException as e: log(f'stopped: {type(e).__name__}: {e}'); state('problem: stopped'); os._exit(1)
    if isinstance(orb, NoOrb): work()
    else: threading.Thread(target=work, daemon=True).start(); orb.loop()
if __name__ == '__main__': main()
