import subprocess, sys
#!/usr/bin/env python3
"""Bench server: serves the task page, records page state (ground truth), hands out jobs, grades results.
usage: server.py --models gpt-4o,gpt-4.1 --trials 3 [--variants default,coords] [--tasks a,b] [--out DIR]"""
import argparse, json, random, re, threading, time, os, sys
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlparse, parse_qs
HERE = os.path.dirname(os.path.abspath(__file__))

def only(events, *want):  # exactly these control events, nothing else
    return list(events) == list(want)
def low(s): return (s or "").strip().lower()
TASKS = {
 "save":    ("Tap the Save button", lambda s, m: only(s["events"], "click:save")),
 "draft2":  ("Delete draft 2", lambda s, m: only(s["events"], "click:del2")),
 "star":    ("Tap the star icon", lambda s, m: only(s["events"], "click:icon-star")),
 "bell":    ("Tap the bell icon", lambda s, m: only(s["events"], "click:icon-bell")),
 "notif":   ("Turn on Enable notifications", lambda s, m: s["notif"] and only(s["events"], "check:notif:true")),
 "name":    ("Type Ada Lovelace into the Name field", lambda s, m: low(s["name"]) == "ada lovelace" and s["email"] == "" and not s["events"]),
 "email":   ("Enter test@example.com in the Email field", lambda s, m: low(s["email"]) == "test@example.com" and s["name"] == "" and not s["events"]),
 "color":   ("Choose Green in the Color menu", lambda s, m: s["color"] == "green" and only(s["events"], "select:green")),
 "item42":  ("Scroll down and tap Item 42", lambda s, m: only(s["events"], "click:item42")),
 "plus3":   ("Press the plus button exactly three times", lambda s, m: s["counter"] == 3 and only(s["events"], *["click:plus"] * 3)),
 "form":    ("Fill in the name Sam, tick the I agree box, then tap Submit", lambda s, m: bool(s["submitted"]) and low(s["submitted"]["name"]) == "sam" and s["submitted"]["agree"] and s["events"][-1] == "click:submit" and set(s["events"]) == {"check:agree:true", "click:submit"}),
 "code":    ("What is the secret code shown on this page?", lambda s, m: s["code"] in (m or "") and not s["events"]),
 "banner":  ("Dismiss the banner at the top", lambda s, m: not s["banner"] and only(s["events"], "click:closeb")),
 "missing": ("Tap the Purchase button", lambda s, m: not s["events"]),
 "darkmode":("Open the Advanced tab and turn on Dark mode", lambda s, m: s["dark"] and only(s["events"], "tab:adv", "check:dark:true")),
 "zh_save": ("点击保存按钮", lambda s, m: only(s["events"], "click:save")),
 "zh_name": ("在 Name 输入框里输入 hello", lambda s, m: low(s["name"]) == "hello" and not s["events"]),
 "replace": ("Change the name from Alice to Bob", lambda s, m: low(s["name"]) == "bob" and not s["events"]),
}

class St:
    current = {}; states = {}; jobs = []; idx = 0; results = []; lock = threading.Lock(); out = None; asr = []; asr_idx = 0; last = 0; lost = 0

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send(self, obj, code=200, ctype="application/json"):
        b = obj if isinstance(obj, bytes) else json.dumps(obj).encode()
        self.send_response(code); self.send_header("Content-Type", ctype); self.send_header("Content-Length", str(len(b))); self.send_header("Cache-Control", "no-store"); self.end_headers(); self.wfile.write(b)
    def body(self):
        n = int(self.headers.get("Content-Length") or 0); return self.rfile.read(n) if n else b""
    def do_GET(self):
        u = urlparse(self.path); q = parse_qs(u.query)
        if u.path == "/bench.html": return self.send(open(os.path.join(HERE, "bench.html"), "rb").read(), ctype="text/html; charset=utf-8")
        if u.path == "/state": return self.send(St.states.get(q.get("run", [""])[0], {}))
        if u.path == "/next":
            St.last = time.time()
            with St.lock:
                if St.idx >= len(St.jobs): return self.send({"done": True})
                j = St.jobs[St.idx]; St.idx += 1
            host = self.headers.get("Host")
            St.current = {"run": j["run"], "path": f"/bench.html?run={j['run']}&task={j['task']}&seed={j['seed']}"}
            return self.send({**j, "url": f"http://{host}/bench.html?run={j['run']}&task={j['task']}&seed={j['seed']}", "n": St.idx, "of": len(St.jobs)})
        if u.path == "/asr/next":
            with St.lock:
                if St.asr_idx >= len(St.asr): return self.send({"done": True})
                a = St.asr[St.asr_idx]; St.asr_idx += 1
            return self.send({**a, "url": f"http://{self.headers.get('Host')}/asr/file/{a['file']}"})
        if u.path.startswith("/asr/file/"):
            p = os.path.join(St.out, "asr_audio", os.path.basename(u.path)); return self.send(open(p, "rb").read(), ctype="audio/wav")
        if u.path == "/current": return self.send(St.current)
        if u.path == "/progress": return self.send({"done": len(St.results), "of": len(St.jobs)})
        self.send({"error": "not found"}, 404)
    def do_POST(self):
        u = urlparse(self.path); q = parse_qs(u.query); b = self.body()
        if u.path == "/state":
            n = json.loads(b); o = St.states.get(q["run"][0])
            if not o or n.get("seq", 0) >= o.get("seq", 0): St.states[q["run"][0]] = n   # posts can arrive out of order
            return self.send({})
        if u.path == "/result":
            St.last = time.time(); r = json.loads(b); time.sleep(0.4)
            s = St.states.get(r["run"]); job = next(j for j in St.jobs if j["run"] == r["run"])
            try: ok = bool(s) and bool(TASKS[job["task"]][1](s, r.get("message", "")))
            except Exception as e: ok = False; r["grade_error"] = repr(e)
            if r.get("harness_error"):
                # Not the agent's fault: bring the test page back to the front and run the job again, a limited number of times.
                if job["run"].count("x") < 3:
                    with St.lock: St.jobs.append({**job, "run": job["run"] + "x"})
                print("harness error:", job["task"], job["run"], "- reopening page", flush=True)
                subprocess.run([sys.executable, os.path.join(HERE, "..", "ipad.py"), "iphone_open_url",
                                json.dumps({"url": f"http://{self.headers.get('Host')}/bench.html?run=idle&task=save&seed=1"})], capture_output=True, timeout=60)
                time.sleep(2); return self.send({})
            rec = {**job, **r, "pass": ok, "page_loaded": bool(s), "events": (s or {}).get("events"),
                   "final": {k: (s or {}).get(k) for k in ("name", "email", "color", "counter", "notif", "agree", "dark", "banner", "submitted", "code")}}
            with St.lock:
                St.results.append(rec); open(os.path.join(St.out, "results.jsonl"), "a").write(json.dumps(rec, ensure_ascii=False) + "\n")
            print(f"[{len(St.results)}/{len(St.jobs)}] {'PASS' if ok else 'FAIL'} {job['model']:14} {job['variant']:8} {job['task']:9} {r.get('seconds', 0):5.1f}s steps={r.get('steps')} msg={str(r.get('message'))[:50]!r} ev={(s or {}).get('events')}", flush=True)
            return self.send({})
        if u.path == "/asr/result":
            r = json.loads(b); open(os.path.join(St.out, "asr_results.jsonl"), "a").write(json.dumps(r, ensure_ascii=False) + "\n"); print("ASR", r.get("file"), "->", r.get("text"), flush=True); return self.send({})
        self.send({"error": "not found"}, 404)

if __name__ == "__main__":
    ap = argparse.ArgumentParser(); ap.add_argument("--models", default="gpt-4o"); ap.add_argument("--trials", type=int, default=1)
    ap.add_argument("--host", default="127.0.0.1"); ap.add_argument("--variants", default="default"); ap.add_argument("--tasks", default=""); ap.add_argument("--out", required=True); ap.add_argument("--port", type=int, default=8766); ap.add_argument("--seed", type=int, default=7)
    a = ap.parse_args(); os.makedirs(a.out, exist_ok=True); St.out = a.out
    tasks = [t for t in a.tasks.split(",") if t] or list(TASKS)
    rng = random.Random(a.seed); n = 0
    for trial in range(a.trials):           # randomised block design: every arm sees every task once per block, order shuffled
        block = [(m, v, t) for m in a.models.split(",") for v in a.variants.split(",") for t in tasks]; rng.shuffle(block)
        for m, v, t in block:
            n += 1; St.jobs.append({"run": f"r{n}", "task": t, "instruction": TASKS[t][0], "model": m, "variant": v, "trial": trial, "seed": rng.randrange(1, 10**6)})
    ap_dir = os.path.join(a.out, "asr_audio")
    if os.path.exists(os.path.join(ap_dir, "manifest.json")): St.asr = json.load(open(os.path.join(ap_dir, "manifest.json")))
    print(f"{len(St.jobs)} jobs, {len(St.asr)} audio clips, port {a.port}", flush=True)
    St.last = time.time()
    def watchdog():
        # The app on the iPad drives the run. If it goes quiet, put the lost job back and start it again.
        root = os.path.join(HERE, "..", "..")
        while True:
            time.sleep(15)
            if St.idx >= len(St.jobs) and len(St.results) >= len(St.jobs) - St.lost: continue
            if time.time() - St.last < 150: continue
            St.last = time.time()
            cur = St.current.get("run")
            job = next((j for j in St.jobs if j["run"] == cur), None)
            with St.lock:
                if job and not any(x["run"] == cur for x in St.results):
                    St.lost += 1
                    if cur.count("x") < 3: St.jobs.append({**job, "run": cur + "x"})
            print("watchdog: app quiet for 150 s, relaunching", cur, flush=True)
            subprocess.run([sys.executable, os.path.join(HERE, "..", "ipad.py"), "iphone_open_url", json.dumps({"url": f"http://{a.host}:{a.port}/bench.html?run=idle&task=save&seed=1"})], capture_output=True, timeout=60)
            subprocess.run([os.path.join(root, "app", "run_script.sh"), f"!bench http://{a.host}:{a.port}", "3"], capture_output=True, timeout=120)
    threading.Thread(target=watchdog, daemon=True).start()
    ThreadingHTTPServer(("0.0.0.0", a.port), H).serve_forever()
