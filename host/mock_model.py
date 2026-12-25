"""Mock OpenAI-compatible vision endpoint for plumbing tests (no real model).
Replies with a scripted action for the SkydivePad test page and records what it received."""
import base64, json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer

LOG = sys.argv[2] if len(sys.argv) > 2 else "mock_model.log"

class H(BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        user = body["messages"][-1]["content"]
        text = next(p["text"] for p in user if p["type"] == "text")
        img = next(p["image_url"]["url"] for p in user if p["type"] == "image_url")
        jpg = base64.b64decode(img.split(",", 1)[1])
        already = "(none)" not in text
        reply = "done tapped the test button" if already else "click 125 239"
        with open(LOG, "a") as f:
            f.write(json.dumps({"path": self.path, "model": body.get("model"), "auth": bool(self.headers.get("Authorization")),
                                "jpeg_bytes": len(jpg), "jpeg_magic_ok": jpg[:2] == b"\xff\xd8",
                                "request_line": text.splitlines()[0], "had_history": already, "reply": reply}) + "\n")
        out = json.dumps({"choices": [{"message": {"role": "assistant", "content": reply}}]}).encode()
        self.send_response(200); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(out))); self.end_headers()
        self.wfile.write(out)
    def log_message(self, *a): pass

HTTPServer(("0.0.0.0", int(sys.argv[1]) if len(sys.argv) > 1 else 8766), H).serve_forever()
