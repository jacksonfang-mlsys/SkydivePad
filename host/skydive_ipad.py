"""Skydive-style closed loop for iPad: intent -> observe -> decide -> act -> verify.

Host-driven baseline: this process runs on the Mac and drives the iPad through the
engine in ipad.py. The decision step is a deterministic stub by default; set
SKYDIVE_MODEL_URL / SKYDIVE_MODEL / SKYDIVE_MODEL_KEY_ENV to use an OpenAI-compatible
chat endpoint instead (it must answer with the same JSON step list).
"""
from __future__ import annotations
import json, os, re, signal, sys, threading, time, urllib.request
from dataclasses import dataclass, field
from pathlib import Path
from ipad import IPad, ROOT

STOP_FILE = ROOT / ".ictl" / "STOP"
ELEMENT_RE = re.compile(r'^(\w+) "(.*?)"(?: id="(.*?)")?(?: value="(.*?)")? @\((\d+),(\d+)\) (\d+)x(\d+)')
APPS = {"settings": "com.apple.Preferences", "设置": "com.apple.Preferences",
        "safari": "com.apple.mobilesafari", "notes": "com.apple.mobilenotes", "备忘录": "com.apple.mobilenotes"}


@dataclass
class Observation:
    raw: str
    elements: list[dict]
    seconds: float

    def find(self, text: str) -> dict | None:
        t = text.lower()
        for e in self.elements:
            if t in e["label"].lower() or t in (e["value"] or "").lower():
                return e
        return None

    def has(self, text: str) -> bool:
        return self.find(text) is not None


@dataclass
class StepLog:
    step: dict
    ok: bool
    detail: str
    act_s: float = 0.0
    refresh_s: float = 0.0


@dataclass
class RunLog:
    intent: str
    decided_by: str
    decide_s: float = 0.0
    steps: list[StepLog] = field(default_factory=list)
    stopped: bool = False
    ok: bool = False
    total_s: float = 0.0


class Stop:
    """Explicit stop/cancel: Ctrl-C, the STOP file, or .set() from another thread."""
    def __init__(self) -> None:
        self.ev = threading.Event()
        STOP_FILE.unlink(missing_ok=True)
        try:
            signal.signal(signal.SIGINT, lambda *_: self.ev.set())
        except ValueError:
            pass

    def requested(self) -> bool:
        return self.ev.is_set() or STOP_FILE.exists()

    def reset(self) -> None:
        self.ev.clear(); STOP_FILE.unlink(missing_ok=True)


def observe(d: IPad) -> Observation:
    text, _, err, dt = d.call("iphone_list_elements", limit=150)
    els = []
    for line in text.splitlines():
        m = ELEMENT_RE.match(line)
        if m:
            els.append({"kind": m[1], "label": m[2], "id": m[3], "value": m[4],
                        "x": int(m[5]), "y": int(m[6]), "w": int(m[7]), "h": int(m[8])})
    return Observation(text, els, dt)


# ---------- decision ----------
def decide_stub(intent: str) -> list[dict]:
    s = intent.strip().lower()
    n = 1
    m = re.search(r"(\d+)\s*(?:times|次|下)", s)
    if m:
        n = int(m[1])
    if re.search(r"\b(go |return )?home\b|主屏|回到桌面", s):
        return [{"do": "home"}]
    m = re.search(r"(?:open|launch|打开)\s*(?:the\s+)?([\w\u4e00-\u9fff]+)", s)
    if m and m[1] in APPS:
        return [{"do": "launch", "app": APPS[m[1]]}]
    m = re.search(r"(?:type|enter|input|输入)\s+[\"“]?(.+?)[\"”]?(?:\s+(?:in|into)\s+(?:the\s+)?(.+))?$", intent.strip(), re.I)
    if m:
        target = (m[2] or "Test Field").strip().rstrip(".")
        return [{"do": "tap", "text": target}, {"do": "type", "text": m[1].strip()}]
    m = re.search(r"(?:scroll|swipe|滑动|滚动)\s*(up|down|上|下)?", s)
    if m:
        return [{"do": "scroll", "dir": "up" if m[1] in ("up", "上") else "down"}]
    m = re.search(r"(?:tap|click|press|点击|点)\s+(?:on\s+)?(?:the\s+)?(.+?)(?:\s+\d+\s*(?:times|次|下))?$", s)
    if m:
        target = re.sub(r"\s+(button|按钮)$", lambda k: " " + k[1], m[1]).strip().rstrip(".")
        return [{"do": "tap", "text": target}] * n
    return []


def decide_model(intent: str, obs: Observation) -> list[dict]:
    url, model = os.environ["SKYDIVE_MODEL_URL"].rstrip("/"), os.environ.get("SKYDIVE_MODEL", "")
    key = os.environ.get(os.environ.get("SKYDIVE_MODEL_KEY_ENV", ""), "")
    sys_p = ('You control an iPad. Reply with ONLY a JSON array of steps. Step forms: '
             '{"do":"tap","text":"<visible label>"}, {"do":"type","text":"..."}, {"do":"scroll","dir":"up|down"}, '
             '{"do":"launch","app":"<bundle id>"}, {"do":"home"}.')
    body = json.dumps({"model": model, "temperature": 0, "messages": [
        {"role": "system", "content": sys_p},
        {"role": "user", "content": f"Screen elements:\n{obs.raw}\n\nInstruction: {intent}"}]}).encode()
    req = urllib.request.Request(url + "/chat/completions", body, {"Content-Type": "application/json",
                                                                    "Authorization": f"Bearer {key}"})
    with urllib.request.urlopen(req, timeout=30) as r:
        out = json.load(r)["choices"][0]["message"]["content"]
    return json.loads(out[out.index("["): out.rindex("]") + 1])


# ---------- action ----------
def act(d: IPad, step: dict, obs: Observation) -> tuple[bool, str, float]:
    do = step["do"]
    if do == "tap":
        text, _, err, dt = d.call("iphone_tap_element", text=step["text"], match="contains")
    elif do == "type":
        text, _, err, dt = d.call("iphone_type_text", text=step["text"], replace=True)
    elif do == "scroll":
        y0, y1 = (1000, 400) if step.get("dir", "down") == "down" else (400, 1000)
        text, _, err, dt = d.call("iphone_swipe", from_x=512, from_y=y0, to_x=512, to_y=y1, seconds=0.3)
    elif do == "launch":
        text, _, err, dt = d.call("iphone_launch_app", app=step["app"])
    elif do == "home":
        text, _, err, dt = d.call("iphone_press_button", button="home")
    else:
        return False, f"unknown step {step}", 0.0
    return (not err), text.splitlines()[0] if text else "", dt


def run(d: IPad, intent: str, stop: Stop, verify=None) -> RunLog:
    """verify(before, after, step_index) -> (ok, detail) is an optional per-step check."""
    t0 = time.monotonic()
    before = observe(d)
    td = time.monotonic()
    if os.environ.get("SKYDIVE_MODEL_URL"):
        steps, who = decide_model(intent, before), "model:" + os.environ.get("SKYDIVE_MODEL", "?")
    else:
        steps, who = decide_stub(intent), "stub"
    log = RunLog(intent, who, decide_s=time.monotonic() - td)
    if not steps:
        log.total_s = time.monotonic() - t0
        return log
    all_ok = True
    for i, step in enumerate(steps):
        if stop.requested():
            log.stopped = True
            break
        ok, detail, act_s = act(d, step, before)
        after = observe(d)
        if ok and verify:
            ok, vdetail = verify(before, after, i)
            detail += " | verify: " + vdetail
        log.steps.append(StepLog(step, ok, detail, act_s, after.seconds))
        all_ok &= ok
        before = after
        if not ok:
            break
    log.ok = all_ok and not log.stopped and len(log.steps) == len(steps)
    log.total_s = time.monotonic() - t0
    return log


def show(log: RunLog) -> None:
    print(f"intent: {log.intent!r}  decided_by={log.decided_by}  ok={log.ok} stopped={log.stopped} total={log.total_s:.2f}s")
    for s in log.steps:
        print(f"  {'PASS' if s.ok else 'FAIL'} {json.dumps(s.step, ensure_ascii=False)}  act={s.act_s:.2f}s refresh={s.refresh_s:.2f}s  {s.detail}")


if __name__ == "__main__":
    d, stop = IPad(), Stop()
    try:
        if len(sys.argv) > 1:
            show(run(d, " ".join(sys.argv[1:]), stop))
        else:
            print("Skydive iPad prototype. Type a command (e.g. 'tap the test button'); Ctrl-C stops a running task; 'quit' exits.")
            while True:
                try:
                    line = input("> ").strip()
                except EOFError:
                    break
                if line in ("quit", "exit"):
                    break
                if line:
                    stop.reset(); show(run(d, line, stop))
    finally:
        d.close()
