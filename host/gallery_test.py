#!/usr/bin/env python3
"""Deterministic check of every action type against the Gallery fixture app. No model calls.
Each case: (name, [commands], expected 'key=value' in the fixture state afterwards)."""
import subprocess, sys, os, re
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CASES = [
 ("button tap",            ["!on tap me|click_el #"], "taps=1"),
 ("switch on",             ["!on dark roast|set_el # on"], "toggle=1"),
 ("switch off",            ["!on dark roast|set_el # off"], "toggle=0"),
 ("slider to 70",          ["!on volume|set_el # 70"], "slider~70"),
 ("slider to 5",           ["!on volume|set_el # 5"], "slider~5"),
 ("stepper +",             ["!on cups 3, increment|click_el #"], "stepper=4"),
 ("segmented",             ["!on b|click_el #"], "segment=B"),
 ("menu picker",           ["!on colour|click_el #", "!sleep 1", "!on blue|click_el #", "!sleep 1"], "menu=Blue"),
 ("double tap",            ["!do double_click 70 392"], "double=1"),   # on the text itself; fixed point for the portrait layout
 ("long press",            ["!on hold me|hold_el #"], "long=1"),
 ("text field + enter",    ["!on name|click_el #", "!sleep 1", "!do type Ada", "!do press enter", "!sleep 1", "!do hide_keyboard"], "submitted=Ada"),
 ("password field",        ["!on passcode|click_el #", "!sleep 1", "!do type 1234", "!sleep 1", "!do hide_keyboard"], "secret=1234"),
 ("picker wheel up",       ["!do scroll_to items", "!on kind:picker wheel|set_el # 12"], "wheel=12"),
 ("picker wheel down",     ["!on kind:picker wheel|set_el # 0"], "wheel=0"),
 ("alert",                 ["!do scroll_to Show alert", "!on show alert|click_el #", "!sleep 1", "!on keep|click_el #", "!sleep 1"], "alert=keep"),
 ("sheet",                 ["!do scroll_to Show sheet", "!on show sheet|click_el #", "!sleep 1", "!on confirm|click_el #", "!sleep 1"], "sheet=1"),
 ("scroll to row + tap",   ["!do scroll_to Row 30", "!on row 30|click_el #"], "row=30"),
 ("scroll did not spin wheel", [], "wheel=0"),
 ("scroll back up",        ["!do scroll_to Tap me", "!on tap me|click_el #"], "taps=2"),
 # Leaving a screen with a filled password field makes iPadOS offer to save it. That prompt belongs to another
 # process and is not in the control list, so it has to be handled from the screenshot text.
 ("tab bar + system prompt", ["!on other|click_el #", "!sleep 2", "!do click_text Not Now", "!sleep 1"], "tab=1"),
 ("tab bar back",          ["!on controls|click_el #", "!sleep 1"], "tab=0"),
 ("search field",          ["!on kind:search field|click_el #", "!sleep 1", "!do type abc", "!sleep 1", "!do hide_keyboard"], "search=abc"),
]
# A fresh fixture process, so every run starts from the same state.
subprocess.run(["xcrun", "devicectl", "device", "process", "launch", "--device", (os.environ.get("UDID") or open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "app", ".udid")).read().strip()), "--terminate-existing", "com.skydivepad.gallery.a7k2"], capture_output=True)
steps = ["!sleep 2", "!launch session com.skydivepad.gallery.a7k2", "!sleep 3"]
for name, cmds, _ in CASES: steps += cmds + ["!state"]
out = subprocess.run([os.path.join(ROOT, "app/run_script.sh"), ";".join(steps), sys.argv[1] if len(sys.argv) > 1 else "170"], capture_output=True, text=True).stdout
lines = [l for l in out.splitlines() if not l.startswith("slept")]
states = [i for i, l in enumerate(lines) if "] state " in l]
ok = 0; prev = 0
for (name, cmds, want), si in zip(CASES, states):
    st = lines[si].split("] state ", 1)[1]
    k, v = re.split("[=~]", want)
    got = dict(x.split("=", 1) for x in st.split(";") if "=" in x).get(k, "?")
    good = (abs(int(got) - int(v)) <= 2) if "~" in want and got.lstrip("-").isdigit() else got == v
    ok += good
    print(("PASS " if good else "FAIL ") + f"{name:22} want {want:16} got {k}={got}")
    if not good:
        for l in lines[prev:si + 1]: print("      " + l[:330])
    prev = si + 1
print(f"{ok}/{len(CASES)} passed" + ("" if len(states) == len(CASES) else f" (only {len(states)} of {len(CASES)} cases reported; script cut short)"))
