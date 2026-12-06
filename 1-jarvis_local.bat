@(chcp 65001 >nul & (python -x "%~f0" || py -x "%~f0")) & pause & exit /b
import os, sys, subprocess, shutil, time, urllib.request

APPDIR = os.path.join(os.environ.get("LOCALAPPDATA", os.path.expanduser("~")), "Jarvis")
VENV_PY = os.path.join(APPDIR, "venv", "Scripts", "python.exe")
LLM = os.environ.get("JARVIS_LLM", "gemma3:4b")
VOICE_URL = "https://huggingface.co/rhasspy/piper-voices/resolve/main/ar/ar_JO/kareem/medium/"
VOICE_FILES = [("ar_JO-kareem-medium.onnx", 63201294), ("ar_JO-kareem-medium.onnx.json", 5024)]
APP = r'''import os, sys, json, time, threading, queue, re, wave, datetime, subprocess, secrets
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
PORT = int(os.environ.get("JARVIS_PORT", "8765"))
OLLAMA = "http://127.0.0.1:11434"
LLM = os.environ.get("JARVIS_LLM", "gemma3:4b")
GATE_MODEL = os.environ.get("JARVIS_GATE_MODEL", "small")
CMD_MODEL = os.environ.get("JARVIS_CMD_MODEL", "large-v3-turbo")
MODELS_DIR = os.path.join(HERE, "models")
VOICE = os.path.join(HERE, "voice", "ar_JO-kareem-medium.onnx")
TEST = os.environ.get("JARVIS_TEST_WAVS")  # test mode: feed wav files instead of the microphone
SR = 16000
BLOCK = 480  # 30 ms

SYSTEM = ("انت جارفيس، مساعد صوتي شخصي على لاب علي. بتتكلم باللهجة المصرية العامية بس، بأسلوب صاحب ودود وخفيف الدم وذكي. "
          "ردودك قصيرة جدا، جملة لتلات جمل، لأنها بتتقري بصوت عالي. من غير ايموجي ولا رموز ولا ماركداون ولا قوائم. "
          "اكتب الأرقام بالحروف مش بالأرقام. لو مش عارف حاجة قول مش عارف. انت بتتكلم وتجاوب بس، مش بتفتح برامج ولا بتتحكم في الجهاز.")

S = {"state": "loading", "text": "بحمّل الموديلات...", "log": [], "paused": True}  # المايك مقفول من الأول
ALLOWED_HOSTS = {"127.0.0.1:%d" % PORT, "localhost:%d" % PORT, "[::1]:%d" % PORT}
ALLOWED_ORIGINS = {"http://127.0.0.1:%d" % PORT, "http://localhost:%d" % PORT}
SESSIONS = set()          # رموز الجلسات الصالحة
sessions_lock = threading.Lock()


def new_session():
    t = secrets.token_urlsafe(32)
    with sessions_lock:
        SESSIONS.add(t)
        while len(SESSIONS) > 20:
            SESSIONS.pop()
    return t


def session_ok(t):
    with sessions_lock:
        return bool(t) and t in SESSIONS
lock = threading.Lock()
typed = queue.Queue()
stop_play = threading.Event()
history = []


def setst(state, text):
    S["state"], S["text"] = state, text


def addlog(kind, text):
    with lock:
        S["log"].append([kind, text])
        S["log"] = S["log"][-60:]


# ---------- Arabic text helpers ----------
ONES = ["صفر", "واحد", "اتنين", "تلاتة", "اربعة", "خمسة", "ستة", "سبعة", "تمانية", "تسعة", "عشرة", "حداشر", "اتناشر",
        "تلاتاشر", "اربعتاشر", "خمستاشر", "ستاشر", "سبعتاشر", "تمنتاشر", "تسعتاشر"]
TENS = {20: "عشرين", 30: "تلاتين", 40: "اربعين", 50: "خمسين", 60: "ستين", 70: "سبعين", 80: "تمانين", 90: "تسعين"}


def num_words(n):
    if n < 20:
        return ONES[n]
    if n < 100:
        t, o = divmod(n, 10)
        return TENS[t * 10] if o == 0 else ONES[o] + " و" + TENS[t * 10]
    if n < 1000:
        h, r = divmod(n, 100)
        base = {1: "مية", 2: "ميتين"}.get(h, ONES[h] + "مية")
        return base if r == 0 else base + " و" + num_words(r)
    return " ".join(ONES[int(c)] for c in str(n))


def digits_to_words(t):
    t = t.translate(str.maketrans("٠١٢٣٤٥٦٧٨٩", "0123456789"))
    return re.sub(r"\d+", lambda m: num_words(int(m.group())) if len(m.group()) <= 3 else " ".join(ONES[int(c)] for c in m.group()), t)


def clean_for_speech(t):
    t = re.sub(r"[*#_`>~|\[\]{}()\\/=+<]", " ", t)
    t = re.sub(r"[\U0001F000-\U0001FAFF\u2600-\u27BF\uFE0F]", "", t)
    t = digits_to_words(t)
    return re.sub(r"\s+", " ", t).strip()


def norm(s):
    s = re.sub(r"[\u064B-\u0652\u0640]", "", s)
    return s.replace("أ", "ا").replace("إ", "ا").replace("آ", "ا").replace("ى", "ي").replace("ة", "ه")


WAKE = re.compile(r"((ج|چ|غ)\s*ا?\s*ر?\s*و?\s*[فڤ]\s*[يىا]?\s*[سزش]|jarvis|garvis|jarfis)", re.I)


def find_wake(text):
    m = WAKE.search(norm(text))
    return m


def local_answer(q):
    n = norm(q)
    now = datetime.datetime.now()
    if re.search(r"(الساعه كام|الوقت كام|كام الساعه|الساعه كم)", n):
        h = now.hour % 12 or 12
        mi = now.minute
        part = "الصبح" if 5 <= now.hour < 12 else "الضهر" if 12 <= now.hour < 16 else "العصر" if now.hour < 18 else "بالليل" if now.hour >= 19 or now.hour < 5 else "المغرب"
        mtxt = "" if mi == 0 else (" ونص" if mi == 30 else (" وربع" if mi == 15 else (" الا ربع" if mi == 45 else " و" + num_words(mi) + " دقيقة")))
        return "الساعة دلوقتي " + num_words(h) + mtxt + " " + part
    if re.search(r"(النهارده ايه|النهارده كام|التاريخ|اليوم ايه)", n):
        days = ["الاتنين", "التلات", "الاربع", "الخميس", "الجمعة", "السبت", "الحد"]
        months = ["يناير", "فبراير", "مارس", "ابريل", "مايو", "يونيو", "يوليو", "اغسطس", "سبتمبر", "اكتوبر", "نوفمبر", "ديسمبر"]
        return "النهارده " + days[now.weekday()] + " " + num_words(now.day) + " " + months[now.month - 1]
    return None


# ---------- models ----------
gate = cmd = voice = None


def load_models():
    global gate, cmd, voice
    from faster_whisper import WhisperModel
    gate = WhisperModel(GATE_MODEL, device="cpu", compute_type="int8", download_root=MODELS_DIR)
    cmd = WhisperModel(CMD_MODEL, device="cpu", compute_type="int8", download_root=MODELS_DIR)
    from piper import PiperVoice
    voice = PiperVoice.load(VOICE)


def transcribe(model, audio):
    audio = np.asarray(audio, dtype=np.float32)
    segs, _ = model.transcribe(audio, language="ar", beam_size=1, vad_filter=True, condition_on_previous_text=False)
    return " ".join(s.text.strip() for s in segs if s.no_speech_prob < 0.7).strip()


def synth(text):
    chunks = []
    for ch in voice.synthesize(text):
        chunks.append(ch.audio_int16_array)
        rate = ch.sample_rate
    return (np.concatenate(chunks) if chunks else np.zeros(1, dtype=np.int16)), rate


def play(arr, rate):
    if TEST:
        S.setdefault("spoken", []).append(len(arr) / rate)
        return
    import sounddevice as sd
    stop_play.clear()
    sd.play(arr, rate)
    t0 = time.time()
    dur = len(arr) / rate
    while time.time() - t0 < dur + 0.3 and not stop_play.is_set():
        time.sleep(0.05)
    sd.stop()


def speak(text):
    t = clean_for_speech(text)
    if not t:
        return
    setst("talk", "بتكلم...")
    try:
        arr, rate = synth(t)
        play(arr, rate)
    except Exception as e:
        addlog("b", "(مشكلة في الصوت: %s)" % e)


def ask_llm(q):
    global history
    history.append({"role": "user", "content": q})
    history = history[-10:]
    body = {"model": LLM, "stream": False, "keep_alive": "30m", "options": {"num_ctx": 2048, "temperature": 0.7},
            "messages": [{"role": "system", "content": SYSTEM}] + history}
    try:
        req = urllib.request.Request(OLLAMA + "/api/chat", data=json.dumps(body).encode(), headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=180) as r:
            a = json.loads(r.read().decode())["message"]["content"].strip()
        history.append({"role": "assistant", "content": a})
        return a
    except Exception as e:
        history.pop()
        return "معلش، Ollama مش شغال أو الموديل مش نازل. شغل Ollama وجرب تاني."


def handle(q):
    q = q.strip()
    if not q:
        return
    addlog("u", q)
    setst("think", "بفكر...")
    a = local_answer(q) or ask_llm(q)
    if os.environ.get('JARVIS_DEBUG'): print('ANS:', a, flush=True)
    addlog("b", a)
    speak(a)
    if not S["paused"]:
        setst("listen", "سامعك... قول جارفيس")


# ---------- listening loop ----------
def blocks_mic(qout):
    import sounddevice as sd
    def cb(indata, frames, t, status):
        qout.put(indata[:, 0].copy())
    return sd.InputStream(samplerate=SR, channels=1, dtype="float32", blocksize=BLOCK, callback=cb)


def test_feeder(qout):
    paths = TEST.split(",")
    def run():
        time.sleep(0.5)
        for p in paths:
            with wave.open(p) as w:
                a = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).astype(np.float32) / 32768
                if w.getframerate() != SR:
                    a = np.interp(np.arange(0, len(a), w.getframerate() / SR), np.arange(len(a)), a).astype(np.float32)
            a = np.concatenate([np.zeros(SR), a, np.zeros(SR * 2)])
            for i in range(0, len(a) - BLOCK, BLOCK):
                qout.put(a[i:i + BLOCK])
            while not qout.empty() or S["state"] in ("think", "talk"):
                time.sleep(0.1)
            time.sleep(0.5)
        qout.put(None)
    threading.Thread(target=run, daemon=True).start()


def on_segment(audio, followup):
    if followup:
        text = transcribe(cmd, audio)
        if text:
            handle(text)
            return True
        return False
    t = transcribe(gate, audio)
    if os.environ.get('JARVIS_DEBUG'): print('GATE:', t, flush=True)
    if not t:
        return False
    m = find_wake(t)
    if not m:
        return False  # not for me: dropped, never stored
    setst("think", "سمعت اسمي...")
    full = transcribe(cmd, audio) or t
    if os.environ.get('JARVIS_DEBUG'): print('CMD:', full, flush=True)
    fm = find_wake(full)
    rest = norm(full)[fm.end():] if fm else ""
    rest = re.sub(r"^[\s,،.!؟?]+", "", rest).strip()
    if len(rest) > 2:
        handle(rest)
        return True
    addlog("b", "أيوه، سامعك")
    speak("أيوه، سامعك")
    if not S["paused"]:
        setst("listen", "سامعك... قول جارفيس")
    return "wake"


def listen_loop():
    qin = queue.Queue()
    stream = None
    floor = 0.005
    pre, seg, run_hi, silent = [], [], 0, 0
    in_speech = False
    followup_until = 0
    if TEST:
        test_feeder(qin)
    while True:
        try:
            if S["paused"]:
                if stream is not None:
                    stream.stop(); stream.close(); stream = None
                    stop_play.set()
                setst("paused", "واقف. المايك مقفول.")
                in_speech, seg, pre = False, [], []
                while not qin.empty():
                    qin.get_nowait()
                time.sleep(0.2)
                continue
            if not TEST and stream is None:
                stream = blocks_mic(qin); stream.start()
            if S["state"] not in ("think", "talk"):
                setst("listen", "سامعك... قول جارفيس")
            try:
                typed_q = typed.get_nowait()
                handle(typed_q); followup_until = 0
                continue
            except queue.Empty:
                pass
            try:
                b = qin.get(timeout=0.2)
            except queue.Empty:
                continue
            if b is None:
                S["done"] = True
                return
            rms = float(np.sqrt(np.mean(b * b)))
            thr = max(0.012, floor * 3.0)
            if not in_speech:
                floor = 0.97 * floor + 0.03 * min(rms, 0.05)
                pre.append(b); pre = pre[-10:]
                run_hi = run_hi + 1 if rms > thr else 0
                if run_hi >= 3:
                    in_speech, seg, silent = True, list(pre), 0
            else:
                seg.append(b)
                silent = silent + 1 if rms < thr else 0
                if silent >= 27 or len(seg) * BLOCK / SR > 15:
                    audio = np.concatenate(seg)
                    in_speech, seg, pre, run_hi = False, [], [], 0
                    if len(audio) / SR >= 0.5:
                        used = on_segment(audio, time.time() < followup_until)
                        if used:
                            followup_until = time.time() + 10 if used == "wake" else 0
                            time.sleep(0.4)
                            while not qin.empty():
                                qin.get_nowait()
        except Exception as e:
            addlog("b", "(خطأ: %s)" % e)
            time.sleep(1)


# ---------- local web UI (127.0.0.1 only, session-locked) ----------
class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _send(self, body, ctype):
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(body)

    def _deny(self, code, msg):
        b = msg.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)

    def _host_ok(self):
        return self.headers.get("Host", "") in ALLOWED_HOSTS

    def _origin_ok(self):
        o = self.headers.get("Origin")
        return o is None or o in ALLOWED_ORIGINS

    def _token_ok(self):
        return session_ok(self.headers.get("X-Jarvis-Token", ""))

    def do_GET(self):
        if not self._host_ok():
            return self._deny(403, "forbidden host")
        if self.path.startswith("/state"):
            if not (self._origin_ok() and self._token_ok()):
                return self._deny(403, "forbidden")
            with lock:
                data = json.dumps({"state": S["state"], "text": S["text"], "log": S["log"]}).encode()
            return self._send(data, "application/json")
        if self.path not in ("/", "/index.html"):
            return self._deny(404, "not found")
        if not self._origin_ok():
            return self._deny(403, "forbidden origin")
        page = open(os.path.join(HERE, "page.html"), encoding="utf-8").read()
        page = page.replace("__TOKEN__", new_session())
        self._send(page.encode("utf-8"), "text/html; charset=utf-8")

    def do_POST(self):
        if not self._host_ok():
            return self._deny(403, "forbidden host")
        if not (self._origin_ok() and self._token_ok()):
            return self._deny(403, "forbidden")
        n = int(self.headers.get("Content-Length", 0) or 0)
        body = self.rfile.read(n).decode("utf-8") if n else ""
        if self.path == "/toggle":
            S["paused"] = not S["paused"]
            if S["paused"]:
                stop_play.set()
        elif self.path == "/text":
            if not S["paused"]:
                typed.put(body[:2000])
        else:
            return self._deny(404, "not found")
        self._send(b"{}", "application/json")


def main():
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    if not TEST and "--no-browser" not in sys.argv:
        try:
            subprocess.Popen(["cmd", "/c", "start", "msedge", "http://localhost:%d/" % PORT])
        except Exception:
            import webbrowser; webbrowser.open("http://localhost:%d/" % PORT)
    print("Jarvis is running (everything stays on this laptop). Keep this window open; close it to quit.")
    load_models()
    setst("paused", "واقف. المايك مقفول. دوس ابدأ الاستماع.")
    addlog("b", "جاهز. دوس ابدأ الاستماع عشان أسمعك.")
    if TEST and os.environ.get("JARVIS_AUTOSTART"):
        S["paused"] = False
    listen_loop()
    if TEST:
        print(json.dumps(S, ensure_ascii=False, indent=1))
        return
    while True:
        time.sleep(3600)


if __name__ == "__main__":
    main()
'''
PAGE = r'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>جارفيس</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#0b1220;color:#e6f1ff;font-family:Segoe UI,Tahoma,Arial,sans-serif;display:flex;flex-direction:column;align-items:center;min-height:100vh;padding:20px}
h1{margin:8px 0 0;letter-spacing:2px}#orb{width:130px;height:130px;border-radius:50%;margin:20px 0 8px;background:radial-gradient(circle at 35% 30%,#7fe9ff,#0a6cff 60%,#06265a);box-shadow:0 0 40px #0a6cff88;transition:.3s}
.listen #orb{box-shadow:0 0 60px #29ff9a;background:radial-gradient(circle at 35% 30%,#b6ffe0,#10c27a 60%,#04442b)}
.think #orb,.loading #orb{box-shadow:0 0 60px #ffd33d;background:radial-gradient(circle at 35% 30%,#fff1b0,#e0a800 60%,#5a4200)}
.talk #orb{box-shadow:0 0 60px #ff5ad1;background:radial-gradient(circle at 35% 30%,#ffc2ef,#d6249f 60%,#560a40)}
.paused #orb{box-shadow:none;background:#2a3550}
#status{font-size:20px;min-height:30px;margin-bottom:6px;text-align:center}
#toggle{font-size:22px;padding:16px 44px;border:0;border-radius:12px;color:#fff;cursor:pointer;background:#d62839}
.paused #toggle{background:#12a05c}
#log{width:100%;max-width:720px;overflow:auto;background:#101a30;border-radius:12px;padding:12px;min-height:200px;max-height:42vh;margin-top:14px}
.m{margin:8px 0;padding:8px 12px;border-radius:10px;line-height:1.7}.u{background:#17325f}.b{background:#1d2b44}
#row{display:flex;gap:8px;width:100%;max-width:720px;margin-top:10px}input{flex:1;padding:12px;border-radius:10px;border:0;font-size:16px;background:#16223b;color:#fff}
#send{padding:12px 18px;border:0;border-radius:10px;background:#0a6cff;color:#fff;font-size:16px;cursor:pointer}
small{opacity:.75;margin-top:12px;text-align:center;max-width:640px;line-height:1.7}
</style></head><body class="loading">
<h1>JARVIS</h1><div id="orb"></div><div id="status">بحمّل...</div>
<button id="toggle">إيقاف الاستماع</button>
<div id="log"></div>
<div id="row"><input id="txt" placeholder="أو اكتب هنا..."><button id="send">ابعت</button></div>
<small>كل حاجة بتشتغل على اللاب بس: السماع والعقل والصوت. مفيش حاجة بتتبعت على النت. المايك مقفول لحد ما تدوس "ابدأ الاستماع". بعد كده قول "جارفيس" وبعدها طلبك. الزرار الأحمر بيقفل المايك تاني.</small>
<script>
const TOKEN="__TOKEN__";const $=i=>document.getElementById(i);let n=0;
async function post(path,body){const r=await fetch(path,{method:"POST",headers:{"X-Jarvis-Token":TOKEN},body:body||""});if(!r.ok)throw new Error(r.status);return r}
async function poll(){try{const r=await fetch('/state',{headers:{'X-Jarvis-Token':TOKEN}});if(!r.ok)throw new Error(r.status);const s=await r.json();
document.body.className=s.state;$('status').textContent=s.text;
$('toggle').textContent=s.state==='paused'?'ابدأ الاستماع':'إيقاف الاستماع';
if(s.log.length!==n){$('log').innerHTML='';s.log.forEach(m=>{const d=document.createElement('div');d.className='m '+m[0];d.textContent=m[1];$('log').appendChild(d)});n=s.log.length;$('log').scrollTop=1e9}
}catch(e){$('status').textContent='البرنامج واقف. افتح الملف تاني.'}setTimeout(poll,600)}
$('toggle').onclick=()=>post('/toggle').catch(()=>{$('status').textContent='الجلسة قفلت. اعمل تحديث للصفحة.'});
$('send').onclick=()=>{const v=$('txt').value.trim();if(v){post('/text',v).catch(()=>{$('status').textContent='الجلسة قفلت. اعمل تحديث للصفحة.'});$('txt').value=''}};
$('txt').onkeydown=e=>{if(e.key==='Enter')$('send').click()};poll();
</script></body></html>
'''


def say(m):
    print("[Jarvis] " + m, flush=True)


def run(cmd, **kw):
    return subprocess.run(cmd, **kw)


def find_ollama():
    p = shutil.which("ollama")
    if p:
        return p
    for c in (os.path.join(os.environ.get("LOCALAPPDATA", ""), "Programs", "Ollama", "ollama.exe"),
              r"C:\Program Files\Ollama\ollama.exe"):
        if os.path.exists(c):
            return c
    return None


def main():
    os.makedirs(APPDIR, exist_ok=True)
    if sys.version_info < (3, 9) or sys.version_info >= (3, 13):
        say("Warning: Python %d.%d detected. This was prepared for Python 3.9 to 3.12 (3.11 is ideal)." % sys.version_info[:2])
    done = os.path.join(APPDIR, "setup.done")
    if not os.path.exists(done):
        say("First run: one-time setup (needs internet, about 5.7 GB in total). Keep this window open.")
        if not os.path.exists(VENV_PY):
            say("1/5 Creating a private Python environment...")
            if run([sys.executable, "-m", "venv", os.path.join(APPDIR, "venv")]).returncode != 0:
                say("Could not create the environment."); return
        say("2/5 Installing packages (about 150 MB)...")
        if run([VENV_PY, "-m", "pip", "install", "--disable-pip-version-check", "faster-whisper", "piper-tts", "sounddevice", "numpy"]).returncode != 0:
            say("Package install failed. Check the internet and run this file again."); return
        say("3/5 Downloading the Arabic voice (63 MB)...")
        vdir = os.path.join(APPDIR, "voice"); os.makedirs(vdir, exist_ok=True)
        for name, size in VOICE_FILES:
            dst = os.path.join(vdir, name)
            if not os.path.exists(dst) or os.path.getsize(dst) != size:
                urllib.request.urlretrieve(VOICE_URL + name, dst)
                if os.path.getsize(dst) != size:
                    say("Voice download is incomplete. Run this file again."); return
        say("4/5 Downloading the speech-recognition models (about 2.1 GB: small 0.5 GB + large-v3-turbo 1.6 GB). This is the slow part...")
        code = ("from faster_whisper import WhisperModel;import sys;"
                "[WhisperModel(n,device='cpu',compute_type='int8',download_root=sys.argv[1]) for n in ('small','large-v3-turbo')]")
        env = dict(os.environ, HF_HUB_DISABLE_SYMLINKS_WARNING="1")
        if run([VENV_PY, "-c", code, os.path.join(APPDIR, "models")], env=env).returncode != 0:
            say("Model download failed. Check the internet and run this file again."); return
        say("5/5 Checking the local AI model in Ollama (%s, about 3.4 GB)..." % LLM)
        ol = find_ollama()
        if not ol:
            say("Ollama is not installed. Install it from https://ollama.com/download then run this file again."); return
        if run([ol, "list"], capture_output=True).returncode != 0:
            subprocess.Popen([ol, "serve"], creationflags=0x08000000)
            time.sleep(5)
        have = run([ol, "list"], capture_output=True, text=True).stdout
        if LLM.split(":")[0] not in have or LLM not in have:
            if run([ol, "pull", LLM]).returncode != 0:
                say("Ollama could not download the model. Run this file again."); return
        open(done, "w").write("ok")
        say("Setup finished.")
    # make sure Ollama is up (it is local, 127.0.0.1)
    ol = find_ollama()
    if ol and run([ol, "list"], capture_output=True).returncode != 0:
        subprocess.Popen([ol, "serve"], creationflags=0x08000000)
        time.sleep(4)
    open(os.path.join(APPDIR, "app.py"), "w", encoding="utf-8").write(APP)
    open(os.path.join(APPDIR, "page.html"), "w", encoding="utf-8").write(PAGE)
    env = dict(os.environ, HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1", HF_HUB_DISABLE_TELEMETRY="1", JARVIS_LLM=LLM)
    say("Starting. Everything runs on this laptop. Close this window to quit.")
    run([VENV_PY, os.path.join(APPDIR, "app.py")], env=env, cwd=APPDIR)


main()
