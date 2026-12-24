"""Jarvis for PC Remote. Waits for the word "Jarvis" or a shortcut key, works out what you said on this PC, passes the words
to your own PC Remote server, and speaks the answer. Sound never leaves this PC. The microphone is closed unless you turned on
"Listen for Jarvis" or just pressed the shortcut."""
import ctypes, json, math, os, queue, re, sys, threading, time, urllib.error, urllib.request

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
PIDFILE = os.path.join(HOME, 'pid.txt')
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
NAME = r"(?:jarvis(?:'s|es)?|jarvi'?s|jarvus|jarves|javis|charvis|jervis|jarvice|jar ?vis|jarvi|darvis|chavis)"
def tidy(heard, woke=False):
    """Drop the wake word and a few filler sounds from the start."""
    t = re.sub(r'\s+', ' ', heard).strip()
    t = re.sub(r'^\W*(?:(?:hey|hi|ok|okay|um+|uh+|so)[, ]+)*' + NAME + r'\b[\s,.!?-]*', '', t, flags=re.I)
    if woke: t = re.sub(r'^.{0,60}?\b' + NAME + r'\b[\s,.!?-]*', '', t, flags=re.I)  # anything said just before his name
    if woke: t = re.sub(r'^\W*(?:arvis|rvis|vis|this|us|yes|is|his|service|the best|of us|office|ves|s)[,.!?]+\s*', '', t, flags=re.I)  # the tail of the wake word
    # Say "VC one" and it is written "VC One"; your channels are usually "VC1".
    t = re.sub(r'\b(v ?c|voice chat|voice channel) (one|two|three|four|five|1|2|3|4|5)\b', lambda m: 'VC' + {'one': '1', 'two': '2', 'three': '3', 'four': '4', 'five': '5'}.get(m[2].lower(), m[2]), t, flags=re.I)
    t = re.sub(r'\bper cent\b', 'percent', t)
    t = re.sub(r'^(open|close|play|start|launch|mute|skip|lock|pause|turn)(?:e?s|e?d)\b', r'\1', t, flags=re.I)  # "Jarvis, open Siege" can sound like "Jarvis opens Siege"
    t = re.sub(r'^locke\b', 'lock', t, flags=re.I)
    return t.strip()
YES = r'\b(yes|yeah|yep|yup|sure|ok|okay|do it|go ahead|go for it|please do|confirm|correct|affirmative|of course|absolutely)\b'
NO = r'\b(no|nope|nah|don\'?t|do not|stop|cancel|never ?mind|leave it|wait|not now|negative)\b'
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
    t = re.sub(r'\b(\d{1,2}):00 ?(am|pm)\b', r'\1 \2', t, flags=re.I); t = re.sub(r'\b(\d{1,2}):(\d\d) ?(am|pm)\b', r'\1 \2 \3', t, flags=re.I); t = re.sub(r'\b(am|pm)\b', lambda m: ' '.join(m[1].upper()), t)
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
        c = so.VadModelConfig(); c.silero_vad.model = os.path.join(MODELS, 'silero_vad.onnx'); c.silero_vad.threshold = 0.5; c.silero_vad.min_silence_duration = 0.25; c.silero_vad.min_speech_duration = 0.15; c.sample_rate = RATE
        self.vad = so.VoiceActivityDetector(c, buffer_size_in_seconds=30); self.words(np.zeros(RATE, 'float32')); self.fresh()
    def fresh(self): self.stream = self.kws.create_stream(); self.vad.reset(); self.said = self.calm = 0
    def began(self, a):
        """True once per sentence, about a second in or when it ends, so the better listener can check how it started."""
        self.vad.accept_waveform(a)
        while not self.vad.empty(): self.vad.pop()
        if self.vad.is_speech_detected(): self.said += 1; self.calm = 0; return self.said == 9
        self.calm += 1; short = self.calm == 1 and 2 <= self.said < 9
        if self.calm > 3: self.said = 0
        elif short: self.said = 9
        return short
    def woke(self, a):
        self.stream.accept_waveform(RATE, a); hit = False
        while self.kws.is_ready(self.stream):
            self.kws.decode_stream(self.stream)
            if self.kws.get_result(self.stream): hit = True; self.kws.reset_stream(self.stream)
        return hit
    def named(self, a):
        """The quick listener is a bit too keen, so check that the word really was Jarvis."""
        return bool(re.search(r'\b' + NAME + r'\b', self.words(a), re.I))
    def words(self, a):
        s = self.asr.create_stream(); s.accept_waveform(RATE, np.concatenate([np.zeros(RATE // 5, 'float32'), a, np.zeros(RATE // 3, 'float32')])); self.asr.decode_stream(s); return s.result.text.strip()

class Mic:
    """The microphone. Open only while it is needed."""
    def __init__(self): self.q, self.s, self.since = queue.Queue(), None, 0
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
        try: return self.q.get(timeout=wait)
        except queue.Empty: return None
    def flush(self):
        while not self.q.empty(): self.q.get_nowait()

def listen(ears, mic, head=None, first=5.0, most=15.0, pause=0.7, show=lambda v: None, enough=None):
    """Record until you stop talking. Returns the sound, or None if nobody spoke."""
    got, spoke, maybe, quiet, t = ([head] if head is not None and len(head) else []), False, False, 0.0, 0.0; ears.vad.reset()
    lead = 0.9 if head is not None else 0  # the end of "Jarvis" itself does not count as you talking
    checked = False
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
            quiet = 0
            if t > lead: spoke = True
            elif t > 0.05: maybe = True  # a very short request, like "Jarvis, lock"
        else: quiet += len(a) / RATE
        if spoke and quiet >= pause or maybe and quiet >= pause + 0.4: break
        # His name is noticed about a second late, so a short request can be over already.
        if enough and not spoke and not checked and quiet >= pause:
            checked = True
            if enough(np.concatenate(got)): return np.concatenate(got)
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
        t = np.linspace(0, 0.09, int(self.rate * 0.09), False); f = (660, 990) if up else (880, 587)
        a = np.concatenate([np.sin(2 * math.pi * h * t) * np.sin(math.pi * t / 0.09) for h in f]) * 0.16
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
class NoOrb:
    def show(self, *a): pass
    def hide(self): pass
    level = 0.0

# ---- Putting it together
class Jarvis:
    def __init__(self, orb):
        self.orb, self.pressed, self.quit, self.busy = orb, threading.Event(), threading.Event(), False
        self.server, self.ears, self.voice = Server(), Ears(), Voice(); self.mic, self.speaker = Mic(), Speaker(self.voice.rate)
    def level(self, v): self.orb.level = max(self.orb.level, v)
    def talk(self, text):
        t = speakable(text)
        if not t: return
        self.orb.show('talk', text[:92])
        if os.path.exists(QUIET): time.sleep(min(4, 1.2 + len(t) / 25)); return
        try: self.speaker.say(self.voice, t, self.level)
        except Exception as e: log(f'speaking: {type(e).__name__}: {e}'); time.sleep(1.5)
    def hear(self, head=None, first=5.0):
        self.orb.show('listen'); a = listen(self.ears, self.mic, head, first, show=self.level, enough=None if head is None else lambda x: tidy(self.ears.words(x), True))
        if a is None: return ''
        self.orb.show('think'); return self.ears.words(a)
    def answer(self):
        """A reply to a question Jarvis just asked."""
        self.mic.open(); self.mic.flush(); self.speaker.chime(); time.sleep(0.2); self.mic.flush(); return self.hear(first=6.0)
    def turn(self, head=None):
        text = tidy(self.hear(head, 5.0 if head is None else 2.2), head is not None)
        if not text:  # just "Jarvis" with nothing after it
            if head is None: return
            self.talk('Yes, sir?'); text = tidy(self.answer())
            if not text: return
        if re.fullmatch(r'\W*(never ?mind|cancel|stop|nothing|forget it|go away|no thanks?)\W*', text, re.I): return
        self.orb.show('think', text); r = self.server.post('ask', {'text': text}); self.reply(r)
    def reply(self, r, depth=0):
        say = str(r.get('say') or r.get('error') or 'Done.')
        if r.get('choices') and depth < 2:
            c = r['choices'][:5]; self.talk(f'{say.split(".")[0]}. ' + ', '.join(f'{["first", "second", "third", "fourth", "fifth"][i]}, {re.sub(r" [(].*", "", x["label"])}' for i, x in enumerate(c)) + '. Which one?')
            x = pick(self.answer(), c)
            return self.reply(self.server.post('choice', {'do': x['do'], 'name': x['name']}), depth + 1) if x else self.talk('Left it alone.')
        self.talk(say)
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
                if self.pressed.is_set():
                    self.pressed.clear(); self.busy = True; self.orb.show('listen'); self.mic.open(); self.mic.flush(); self.speaker.chime(); time.sleep(0.2); self.mic.flush(); self.turn()
                elif on:
                    if self.mic.s and time.time() - self.mic.since > 600: self.mic.close()  # every 10 minutes, follow any change of microphone
                    self.mic.open(); a = self.mic.read()
                    if a is None:
                        if not last: last = time.time()
                        if time.time() - last > 5: raise OSError('no sound from the microphone')
                        continue
                    last = 0.0; ring = (ring + [a])[-20:]
                    hit = self.ears.woke(a)
                    if not (self.ears.began(a) or hit) or not self.ears.named(np.concatenate(ring)): continue
                    self.busy = True; self.speaker.chime(); self.turn(np.concatenate(ring))
                else:
                    if self.mic.s: self.mic.close()
                    ring = []; self.pressed.wait(0.4); wait = 1.0; continue
                if wait > 1.0: state('ready')
                wait = 1.0
            except Exception as e:  # unplugged headset, sleep, a sound driver restarting
                log(f'{type(e).__name__}: {e}'); self.mic.close(); last = 0.0
                if self.busy: self.orb.show('talk', 'My microphone or speakers had a problem.'); time.sleep(2)
                state('ready, but he can\'t use a microphone'); self.quit.wait(wait); wait = min(60, wait * 2)
            finally:
                if self.busy: self.busy = False; self.orb.hide(); ring = []; self.ears.fresh(); self.mic.flush()
        self.mic.close()

def hotkey(j):
    """Ctrl + Alt + J."""
    u = ctypes.windll.user32
    if not u.RegisterHotKey(None, 1, 0x4000 | 1 | 2, 0x4A): log('Ctrl+Alt+J is already used by another app'); state('ready, but Ctrl+Alt+J is used by another app'); return
    from ctypes import wintypes
    m = wintypes.MSG()
    while u.GetMessageW(ctypes.byref(m), None, 0, 0) > 0:
        if m.message == 0x312:
            if j.busy: j.speaker.stop.set()  # pressing it again stops Jarvis talking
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
    try: orb = Orb()
    except Exception as e: log(f'window: {type(e).__name__}: {e}'); orb = NoOrb()
    box = {}
    def work():
        try: j = box['j'] = Jarvis(orb)
        except Exception as e: log(f'could not start: {type(e).__name__}: {e}'); state('problem: could not start'); os._exit(1)
        state('ready')
        if WIN: threading.Thread(target=hotkey, args=(j,), daemon=True).start()
        try: j.run()
        except BaseException as e: log(f'stopped: {type(e).__name__}: {e}'); state('problem: stopped'); os._exit(1)
    if isinstance(orb, NoOrb): work()
    else: threading.Thread(target=work, daemon=True).start(); orb.tk.mainloop()
if __name__ == '__main__': main()
