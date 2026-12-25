"""Minimal MCP-stdio client for the host-side iPad control engine (iphone-control, MIT)."""
from __future__ import annotations
import base64, json, os, subprocess, time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BIN = os.environ.get("ICTL_BIN", str(ROOT / "refs/iphone-control/target/release/iphone-control"))
BASE = [BIN, "--data-dir", str(ROOT / ".ictl/data"), "--socket", str(ROOT / ".ictl/ctl.sock")]


class IPad:
    def __init__(self) -> None:
        self.p = subprocess.Popen(BASE + ["mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.DEVNULL, text=True, bufsize=1)
        self.n = 0
        self._rpc("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                 "clientInfo": {"name": "skydive-ipad-proto", "version": "0.1"}})
        self._send({"jsonrpc": "2.0", "method": "notifications/initialized"})

    def _send(self, m: dict) -> None:
        self.p.stdin.write(json.dumps(m) + "\n"); self.p.stdin.flush()

    def _rpc(self, method: str, params: dict) -> dict:
        self.n += 1; i = self.n
        self._send({"jsonrpc": "2.0", "id": i, "method": method, "params": params})
        while True:
            line = self.p.stdout.readline()
            if not line:
                raise RuntimeError("engine closed the connection")
            m = json.loads(line)
            if m.get("id") == i:
                if "error" in m:
                    raise RuntimeError(m["error"])
                return m["result"]

    def tools(self) -> list[dict]:
        return self._rpc("tools/list", {})["tools"]

    def call(self, name: str, **args) -> tuple[str, bytes | None, bool, float]:
        """Returns (text, png_or_none, is_error, seconds)."""
        t = time.monotonic()
        r = self._rpc("tools/call", {"name": name, "arguments": args})
        dt = time.monotonic() - t
        text, img = [], None
        for c in r.get("content", []):
            if c.get("type") == "text":
                text.append(c["text"])
            elif c.get("type") == "image":
                img = base64.b64decode(c["data"])
        return "\n".join(text), img, bool(r.get("isError")), dt

    def close(self) -> None:
        try:
            self.p.stdin.close(); self.p.terminate()
        except Exception:
            pass


if __name__ == "__main__":
    import sys
    d = IPad()
    if len(sys.argv) == 1:
        for t in d.tools():
            print(t["name"], "-", json.dumps(list(t["inputSchema"].get("properties", {}).keys())))
    else:
        args = json.loads(sys.argv[2]) if len(sys.argv) > 2 else {}
        text, img, err, dt = d.call(sys.argv[1], **args)
        print(f"[{'ERR' if err else 'ok'} {dt:.2f}s]\n{text}")
        if img:
            out = ROOT / "evidence" / (sys.argv[3] if len(sys.argv) > 3 else "shot.png")
            out.write_bytes(img); print("image ->", out, len(img))
    d.close()
