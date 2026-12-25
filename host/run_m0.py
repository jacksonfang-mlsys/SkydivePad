"""DEV-1 M0 test matrix on the real iPad. Writes evidence/m0_results.json and screenshots."""
from __future__ import annotations
import json, re, subprocess, sys, threading, time
from dataclasses import asdict
from ipad import IPad, ROOT
from skydive_ipad import Stop, observe, run, show

EV = ROOT / "evidence"
REGION = dict(x=0, y=130, width=1024, height=520)   # test page only: no tab bar, no other tabs
results: list[dict] = []


def shot(d: IPad, name: str) -> None:
    _, img, _, _ = d.call("iphone_screenshot", **REGION)
    if img:
        (EV / name).write_bytes(img)


def status(d: IPad) -> str:
    return d.call("iphone_status")[0]


def count(obs) -> int:
    e = obs.find("Tap count:")
    return int(re.search(r"(\d+)", e["label"])[1]) if e else -1


def record(name: str, verdict: str, evidence: str, log=None) -> None:
    results.append({"test": name, "result": verdict, "evidence": evidence,
                    "log": asdict(log) if log else None})
    print(f"== {name}: {verdict} :: {evidence}")
    if log:
        show(log)


def main() -> None:
    url = sys.argv[1]
    d, stop = IPad(), Stop()
    info = status(d)
    d.call("iphone_open_url", url=url)
    d.call("iphone_wait_for", text="Skydive iPad Test Screen", timeout=10)
    run(d, "tap reset test", stop)

    # 1 screen observation
    t = time.monotonic(); _, img, err, _ = d.call("iphone_screenshot", **REGION); ts = time.monotonic() - t
    obs = observe(d)
    okobs = (not err) and img and obs.has("Test Button") and obs.has("Tap count: 0")
    (EV / "m0_01_initial.png").write_bytes(img or b"")
    record("screen capture / accessibility observation", "PASS" if okobs else "FAIL",
           f"screenshot {len(img or b'')} bytes in {ts:.2f}s; accessibility tree {len(obs.elements)} elements in {obs.seconds:.2f}s; found 'Test Button', 'Tap count: 0'")

    # 2 tap
    c0 = count(observe(d))
    log = run(d, "Tap the test button", stop, verify=lambda b, a, i: (count(a) == count(b) + 1, f"Tap count {count(b)} -> {count(a)}"))
    shot(d, "m0_02_after_tap.png")
    record("tap", "PASS" if log.ok else "FAIL", f"Tap count {c0} -> {count(observe(d))}", log)

    # 4 swipe
    log = run(d, "scroll down", stop, verify=lambda b, a, i: (not a.has("Scroll state: top"), "top marker gone" if not a.has("Scroll state: top") else "still at top"))
    back = run(d, "scroll up", stop)
    time.sleep(1.2)                      # let the inertial scroll finish before reading the state
    at_top = observe(d).has("Scroll state: top")
    record("swipe", "PASS" if log.ok and at_top else "FAIL", f"swipe up scrolled the page; swipe down returned to top={at_top}", log)

    # 3 typing
    def vtype(b, a, i):
        if i == 0:
            return True, "field tapped"
        return a.has("Field echo: Skydive demo"), "echo=" + (a.find("Field echo")["label"] if a.find("Field echo") else "?")
    log = run(d, 'Type "Skydive demo" into the Test Field', stop, verify=vtype)
    shot(d, "m0_03_after_type.png")
    record("typing", "PASS" if log.ok else "FAIL", (observe(d).find("Field echo") or {}).get("label", "echo not found"), log)

    # 5 interruption: 10 taps requested, stop requested mid-run
    run(d, "tap reset test", stop); stop.reset()
    timer = threading.Timer(1.5, stop.ev.set); timer.start()
    t = time.monotonic()
    log = run(d, "tap the test button 10 times", stop)
    dt = time.monotonic() - t
    time.sleep(2.0)
    c1 = count(observe(d)); time.sleep(1.5); c2 = count(observe(d))
    okstop = log.stopped and 0 < c1 < 10 and c1 == c2 == len(log.steps)
    record("interruption (stop/cancel)", "PASS" if okstop else "FAIL",
           f"10 taps requested, stop set at 1.5s; loop halted after {len(log.steps)} taps at {dt:.2f}s; Tap count stayed {c1} -> {c2}", log)
    stop.reset()

    # 6 cross-app (verified from screen content: on iPadOS windowed multitasking the
    # engine's "foreground app" stays on the last app after Home, so it is not a reliable signal)
    def on_home(o): return not o.has("Skydive iPad Test Screen") and o.has("Settings") and o.has("Safari")
    steps = []
    l1 = run(d, "go home", stop); o = observe(d); steps.append(("home (Home Screen icons visible, test page gone)", on_home(o)))
    l2 = run(d, "open settings", stop); s2 = status(d); o = observe(d)
    steps.append(("settings in front", "com.apple.Preferences" in s2 and not o.has("Skydive iPad Test Screen") or o.has("Privacy & Security")))
    # Known engine limitation on iPadOS windowed multitasking: after Home from a windowed app the
    # accessibility read still returns that app, so this Home press is not verified here.
    l3 = run(d, "go home", stop)
    l4 = run(d, "open safari", stop); d.call("iphone_wait_for", text="Skydive iPad Test Screen", timeout=8); o = observe(d)
    kept = o.has(f"Tap count: {c2}")
    steps.append(("back to safari, test page state preserved", kept))
    record("cross-app", "PASS" if all(v for _, v in steps) else "FAIL", "; ".join(f"{k}={'ok' if v else 'FAIL'}" for k, v in steps), l2)

    run(d, "tap reset test", stop)
    out = {"device_status": info, "when": time.strftime("%Y-%m-%d %H:%M:%S %z"), "url": url, "results": results}
    (EV / "m0_results.json").write_text(json.dumps(out, indent=1, ensure_ascii=False))
    print("\nSUMMARY")
    for r in results:
        print(f"  {r['result']:5} {r['test']}")
    d.close()


if __name__ == "__main__":
    main()
