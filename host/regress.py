#!/usr/bin/env python3
"""Regression run with the real model (costs API credit). Usage: regress.py [gallery|apps|all] [seconds]
Screens sent to the model: the Gallery fixture, Clock, Calculator, home screen, YouTube, Safari on example.com, Maps prompt."""
import subprocess, sys, os, re
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEV = (os.environ.get("UDID") or open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "app", ".udid")).read().strip())
S = lambda kv: ("state", kv)
GALLERY = [
 ("点一下 Tap me", S("taps=1")), ("把 Dark roast 打开", S("toggle=1")), ("把音量调到 80", S("slider~80")),
 ("把 Cups 加到 5", S("stepper=5")), ("Size 选 C", S("segment=C")), ("把颜色改成绿色", S("menu=Green")),
 ("在 Name 里输入 Tom", S("text=Tom")), ("把键盘收起来", S("text=Tom")), ("把 Count 滚轮调到 25", S("wheel=25")),
 ("长按 Hold me", S("long=1")), ("点 Show alert，然后选 Keep", S("alert=keep")), ("打开 sheet 并确认", S("sheet=1")),
 ("点第 35 行", S("row=35")), ("切到 Other 标签页", S("tab=1")), ("回到 Controls 标签页", S("tab=0")),
 ("在搜索框里输入 hello", S("search=hello")), ("把 Dark roast 关掉", S("toggle=0")),
 ("turn the volume down to 10", S("slider~10")), ("set cups to 0", S("stepper=0")), ("嗯", ("nosteps", "")),
 ("show the alert and choose Delete", S("alert=delete")),
]
APPS = [
 ("打开时钟，设一个2分钟的倒计时", ("msg", ".")), ("取消计时器", ("cmd", "!wheels", r"2 min.*0 sec")),
 ("打开秒表并开始计时", ("cmd", "!find stop", r'"Stop"')), ("停止秒表", ("cmd", "!find start", r'"Start"')), ("把秒表复位", ("msg", ".")),
 ("打开计算器，算47乘12", ("msg", "564")), ("再算1000除以8", ("msg", "125")), ("算3.5加2.25", ("msg", r"5\.75")),
 ("打开youtube", ("cmd", "!find facetime", r"find $")), ("回到主屏幕", ("cmd", "!find messages", "app icon")),
 ("在Safari里打开example.com", ("cmd", "!find reload", "Reload")), ("这个页面的标题是什么", ("msg", "Example Domain")),
 ("向下滚动", ("steps1", "scroll")), ("执行啊", ("nosteps", "")), ("打开一个叫Foobarbaz的应用", ("msg", "(?i)foobarbaz|没有|not|未")),
 ("打开地图，搜索咖啡", ("msg", ".")), ("现在退到主屏幕", ("cmd", "!find messages", "app icon")),
]
def run(cases, pre, secs):
    steps = list(pre)
    for intent, chk in cases:
        steps.append("!ai " + intent)
        if chk[0] == "cmd": steps.append("!sleep 2")
        steps.append("!state" if chk[0] == "state" else chk[1] if chk[0] == "cmd" else "!sleep 0")
    out = subprocess.run([os.path.join(ROOT, "app/run_script.sh"), ";".join(steps), str(secs)], capture_output=True, text=True).stdout
    lines = out.splitlines(); ok = n = 0
    idx = [i for i, l in enumerate(lines) if "run '!ai " in l]
    for (intent, chk), i in zip(cases, idx):
        l = lines[i]; nxt = next((x for x in lines[i + 1:i + 4] if not x.startswith("slept")), "")
        msg = re.search(r" msg=(.*?) steps=", l); msg = msg.group(1) if msg else ""
        st = l.split(" steps=", 1)[1] if " steps=" in l else ""
        secs_ = re.search(r"\[([\d.]+)s", l).group(1)
        if chk[0] == "state":
            k, v = re.split("[=~]", chk[1]); got = dict(x.split("=", 1) for x in nxt.split("] state ", 1)[-1].split(";") if "=" in x).get(k, "?")
            good = (got.lstrip("-").isdigit() and abs(int(got) - int(v)) <= 3) if "~" in chk[1] else got == v; why = f"{k}={got}"
        elif chk[0] == "msg": good = bool(re.search(chk[1], msg)); why = msg
        elif chk[0] == "cmd": good = bool(re.search(chk[2], nxt)); why = nxt[-90:]
        elif chk[0] == "nosteps": good = st.strip() == ""; why = msg
        elif chk[0] == "steps1": good = st.count(chk[1]) == 1; why = f"{st.count(chk[1])}x {chk[1]}"
        n += 1; ok += good
        print(("PASS " if good else "FAIL ") + f"{secs_:>6}s  {intent:30} {why[:80]}")
        if not good: print("        msg: " + msg[:160]); print("        steps: " + st[:520])
    if len(idx) < len(cases): print(f"  ({len(cases) - len(idx)} cases did not run in time)")
    return ok, n
which = sys.argv[1] if len(sys.argv) > 1 else "all"; secs = int(sys.argv[2]) if len(sys.argv) > 2 else 400
tot = [0, 0]
if which in ("gallery", "all"):
    subprocess.run(["xcrun", "devicectl", "device", "process", "launch", "--device", DEV, "--terminate-existing", "com.skydivepad.gallery.a7k2"], capture_output=True)
    print("== Gallery fixture"); a, b = run(GALLERY, ["!sleep 2", "!launch session com.skydivepad.gallery.a7k2", "!sleep 3"], secs); tot[0] += a; tot[1] += b
if which in ("apps", "all"):
    print("== Real apps"); a, b = run(APPS, ["press home", "!sleep 1"], secs); tot[0] += a; tot[1] += b
print(f"TOTAL {tot[0]}/{tot[1]}")
