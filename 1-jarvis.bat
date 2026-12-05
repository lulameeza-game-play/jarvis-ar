@(python -x "%~f0" || py -x "%~f0") & pause & exit /b
import sys, json, threading, webbrowser, subprocess, os, time, urllib.request, urllib.error
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:
    pass
PORT = 8765
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120 Safari/537.36"
PAGE = r"""<!doctype html>
<html lang="ar" dir="rtl">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>جارفيس</title>
<style>
*{box-sizing:border-box}
body{margin:0;background:#0b1220;color:#e6f1ff;font-family:Segoe UI,Tahoma,Arial,sans-serif;display:flex;flex-direction:column;align-items:center;min-height:100vh;padding:20px}
h1{margin:10px 0 0;letter-spacing:2px}
#orb{width:150px;height:150px;border-radius:50%;margin:24px 0 8px;background:radial-gradient(circle at 35% 30%,#7fe9ff,#0a6cff 60%,#06265a);box-shadow:0 0 40px #0a6cff88;transition:.3s;cursor:pointer}
#orb.listen{box-shadow:0 0 70px #29ff9a;background:radial-gradient(circle at 35% 30%,#b6ffe0,#10c27a 60%,#04442b)}
#orb.think{box-shadow:0 0 70px #ffd33d;background:radial-gradient(circle at 35% 30%,#fff1b0,#e0a800 60%,#5a4200)}
#orb.talk{box-shadow:0 0 70px #ff5ad1;background:radial-gradient(circle at 35% 30%,#ffc2ef,#d6249f 60%,#560a40);animation:p 0.8s infinite alternate}
@keyframes p{to{transform:scale(1.08)}}
#status{font-size:20px;min-height:30px;margin-bottom:10px}
#log{width:100%;max-width:700px;flex:1;overflow:auto;background:#101a30;border-radius:12px;padding:12px;min-height:200px;max-height:45vh}
.m{margin:8px 0;padding:8px 12px;border-radius:10px;line-height:1.7}
.u{background:#17325f}.b{background:#1d2b44}
#row{display:flex;gap:8px;width:100%;max-width:700px;margin-top:10px}
input[type=text]{flex:1;padding:12px;border-radius:10px;border:0;font-size:16px;background:#16223b;color:#fff}
button{padding:12px 18px;border:0;border-radius:10px;background:#0a6cff;color:#fff;font-size:16px;cursor:pointer}
label{margin-top:12px;font-size:15px;opacity:.9}
#start{font-size:22px;padding:16px 40px;margin-top:6px}
small{opacity:.7;margin-top:10px;text-align:center;max-width:600px}
</style>
</head>
<body>
<h1>JARVIS</h1>
<div id="orb"></div>
<div id="status">دوس على "ابدأ" وبعدها وافق على المايك</div>
<button id="start">ابدأ</button>
<label><input type="checkbox" id="wakeOnly" checked> مستني أسمع "جارفيس" الأول</label>
<div id="log"></div>
<div id="row"><input type="text" id="txt" placeholder="أو اكتب هنا..."><button id="send">ابعت</button></div>
<small>لازم تفتح الصفحة دي من Microsoft Edge أو Google Chrome. سيب الصفحة مفتوحة وقول "جارفيس" وبعدها طلبك.</small>
<script>
const $=id=>document.getElementById(id);
const orb=$('orb'),statusEl=$('status'),log=$('log');
const SR=window.SpeechRecognition||window.webkitSpeechRecognition;
let rec,running=false,speaking=false,busy=false,awakeUntil=0,history=[];
const SYSTEM=`انت "جارفيس"، مساعد صوتي شخصي على لاب علي. بتتكلم باللهجة المصرية العامية بس، بأسلوب صاحب ودود وخفيف الدم وذكي. ردودك قصيرة جدا (جملة لتلات جمل) لأنها هتتقري بصوت عالي. من غير ايموجي ولا رموز ولا ماركداون ولا قوائم. لو مش عارف حاجة قول مش عارف. لو طلب منك تفتح موقع أو برنامج على الجهاز قوله بصراحة إنك دلوقتي بتتكلم وتجاوب بس.`;
function setState(s,t){orb.className=s||'';statusEl.textContent=t}
function add(c,t){const d=document.createElement('div');d.className='m '+c;d.textContent=t;log.appendChild(d);log.scrollTop=log.scrollHeight}
function norm(s){return s.replace(/[\u064B-\u0652\u0640]/g,'').replace(/[أإآ]/g,'ا').replace(/ى/g,'ي').replace(/ة/g,'ه')}
const WAKE=/(جارفيس|جارفس|جارفز|جاروس|جاريفس|جارفيز|حارفيس|چارفيس|جارفي|jarvis|garvis|جرفيس|جارفيش)/i;
let voice=null;
function pickVoice(){
  const vs=speechSynthesis.getVoices().filter(v=>/^ar/i.test(v.lang));
  voice=vs.find(v=>/ar-EG/i.test(v.lang)&&/natural|online/i.test(v.name))||vs.find(v=>/ar-EG/i.test(v.lang))||vs.find(v=>/natural|online/i.test(v.name))||vs[0]||null;
}
speechSynthesis.onvoiceschanged=pickVoice;pickVoice();
function speak(t){
  return new Promise(res=>{
    speechSynthesis.cancel();
    const u=new SpeechSynthesisUtterance(t);
    if(!voice)pickVoice();
    if(voice){u.voice=voice;u.lang=voice.lang}else u.lang='ar-EG';
    u.rate=1.0;
    speaking=true;setState('talk','بتكلم...');
    let done=false;const fin=()=>{if(done)return;done=true;speaking=false;setState(running?'listen':'',running?'سامعك...':'واقف');res()};
    u.onend=fin;u.onerror=fin;
    setTimeout(fin,30000);
    speechSynthesis.speak(u);
  });
}
function localAnswer(q){
  const n=norm(q);
  if(/(الساعه كام|الساعة كام|الوقت كام|كام الساعه)/.test(n)){
    return 'الساعة دلوقتي '+new Date().toLocaleTimeString('ar-EG',{hour:'numeric',minute:'2-digit'});
  }
  if(/(النهارده ايه|التاريخ|النهاردة ايه|النهارده كام|اليوم ايه)/.test(n)){
    return 'النهارده '+new Date().toLocaleDateString('ar-EG',{weekday:'long',day:'numeric',month:'long',year:'numeric'});
  }
  return null;
}
async function ask(q){
  const l=localAnswer(q);
  if(l)return l;
  history.push({role:'user',content:q});
  history=history.slice(-12);
  const body={model:'openai-fast',messages:[{role:'system',content:SYSTEM},...history]};
  for(let i=0;i<2;i++){
    try{
      const ctl=new AbortController();const to=setTimeout(()=>ctl.abort(),40000);
      const r=await fetch('/chat',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body),signal:ctl.signal});
      clearTimeout(to);
      if(!r.ok)throw new Error(r.status);
      const j=await r.json();
      let a=(j.choices[0].message.content||'').replace(/[*#_`>\-]+/g,' ').replace(/\s+/g,' ').trim();
      if(!a)throw new Error('empty');
      history.push({role:'assistant',content:a});
      return a;
    }catch(e){}
  }
  history.pop();
  return 'معلش، النت أو السيرفر واقف شوية. جرب تاني كمان لحظة.';
}
async function handle(q){
  q=q.trim();if(!q||busy)return;
  busy=true;add('u',q);setState('think','بفكر...');
  const a=await ask(q);
  add('b',a);
  await speak(a);
  busy=false;awakeUntil=Date.now()+8000;
}
function onHeard(text){
  if(speaking||busy)return;
  const n=norm(text);
  const wakeOnly=$('wakeOnly').checked;
  const m=n.match(WAKE);
  if(!wakeOnly){handle(text);return}
  if(m){
    let rest=n.slice(m.index+m[0].length).replace(/^[\s,،.!؟?]*(يا)?\s*/,'').trim();
    rest=rest.replace(/^(ي)\s+/,'');
    if(rest.length>1){handle(rest)}
    else{awakeUntil=Date.now()+8000;add('b','أيوه، سامعك');speak('أيوه، سامعك')}
  }else if(Date.now()<awakeUntil){handle(text)}
}
function startRec(){
  if(!SR){setState('','المتصفح ده مش بيدعم الصوت. افتح الصفحة من Edge أو Chrome.');return}
  rec=new SR();rec.lang='ar-EG';rec.continuous=true;rec.interimResults=false;
  rec.onresult=e=>{for(let i=e.resultIndex;i<e.results.length;i++){if(e.results[i].isFinal)onHeard(e.results[i][0].transcript)}};
  rec.onerror=e=>{
    if(e.error==='not-allowed'||e.error==='service-not-allowed'){running=false;setState('','المايك مش مسموح. دوس على القفل جنب الرابط فوق واختار السماح للمايك وبعدين دوس ابدأ.')}
  };
  rec.onend=()=>{if(running)setTimeout(()=>{try{rec.start()}catch(e){}},300)};
  try{rec.start()}catch(e){}
}
$('start').onclick=async()=>{
  if(running){running=false;try{rec.stop()}catch(e){};setState('','واقف');$('start').textContent='ابدأ';return}
  running=true;$('start').textContent='وقّف';
  startRec();setState('listen','سامعك...');
  await speak('أهلا يا علي، أنا جارفيس. قول جارفيس وبعدها اللي عايزه.');
};
orb.onclick=()=>$('start').click();
$('send').onclick=()=>{handle($('txt').value);$('txt').value=''};
$('txt').onkeydown=e=>{if(e.key==='Enter')$('send').click()};
</script>
</body>
</html>
"""

def post(url, payload, timeout=40):
    req = urllib.request.Request(url, data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json", "User-Agent": UA})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read().decode("utf-8"))

def ask_online(messages):
    last = None
    for model in ("openai-fast", "openai"):
        try:
            j = post("https://text.pollinations.ai/openai", {"model": model, "messages": messages})
            t = j["choices"][0]["message"]["content"]
            if t and t.strip():
                return t
        except Exception as e:
            last = e
    raise last or RuntimeError("no answer")

def ask_ollama(messages):
    models = [m["name"] for m in json.loads(urllib.request.urlopen("http://127.0.0.1:11434/api/tags", timeout=3).read())["models"]]
    pick = next((m for m in models if "qwen2.5" in m), models[0])
    j = post("http://127.0.0.1:11434/api/chat", {"model": pick, "messages": messages, "stream": False}, timeout=120)
    return j["message"]["content"]

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        b = PAGE.encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)
    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        body = json.loads(self.rfile.read(n).decode("utf-8"))
        msgs = body.get("messages", [])
        try:
            text = ask_online(msgs)
        except Exception as e:
            print("online failed:", e)
            try:
                text = ask_ollama(msgs)
            except Exception as e2:
                print("ollama failed:", e2)
                self.send_response(502); self.end_headers(); return
        out = json.dumps({"choices": [{"message": {"content": text}}]}).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)

def open_browser():
    time.sleep(1)
    url = "http://localhost:%d/" % PORT
    try:
        subprocess.Popen(["cmd", "/c", "start", "msedge", url])
    except Exception:
        webbrowser.open(url)

if __name__ == "__main__":
    print("Jarvis is running. Keep this window open. Close it to stop.")
    if "--no-browser" not in sys.argv:
        threading.Thread(target=open_browser, daemon=True).start()
    ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
