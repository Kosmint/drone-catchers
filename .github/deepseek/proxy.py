"""Local DeepSeek proxy for the DeepSeek helper (.github/workflows/deepseek-helper.yml).

Runs as its own Linux user and holds the API key; the agent (another user, firewalled to this port
only) talks to it with a dummy key. It forwards only chat completions for the allowed model, caps
the number of requests and the output size per request, and never logs headers or bodies.

  DS_KEY=<key> DS_MODELS=deepseek-flash DS_MAX_REQUESTS=150 DS_MAX_INPUT_MB=40 python3 -I proxy.py 8787
"""
import http.client
import http.server
import json
import os
import sys
import threading

UPSTREAM_HOST = "api.deepseek.com"
UPSTREAM_PATH = "/chat/completions"
ALLOWED_PATHS = {"/v1/chat/completions", "/chat/completions"}
MAX_BODY = 1536 * 1024  # bytes per request from the agent (about 400K tokens at most)
MAX_OUTPUT_TOKENS = 16384

KEY = os.environ.pop("DS_KEY", "")
MODELS = set(filter(None, os.environ.get("DS_MODELS", "deepseek-flash").split(",")))
MAX_REQUESTS = int(os.environ.get("DS_MAX_REQUESTS", "300"))
# total request bytes per run: caps input tokens even if something floods the proxy
MAX_INPUT_BYTES = int(os.environ.get("DS_MAX_INPUT_MB", "40")) * 1024 * 1024

lock = threading.Lock()
count = {"n": 0, "bytes": 0}


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"  # the body ends when the connection closes: simple streaming

    def log_message(self, fmt, *args):  # no request logging (paths only, below)
        pass

    def deny(self, code, msg):
        body = json.dumps({"error": {"message": msg}}).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.deny(404, "not available")

    def do_POST(self):
        if self.path not in ALLOWED_PATHS:
            return self.deny(404, "not available")
        try:
            n = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            return self.deny(400, "bad length")
        if n <= 0 or n > MAX_BODY:
            return self.deny(413, "body too large")
        try:
            req = json.loads(self.rfile.read(n))
        except ValueError:
            return self.deny(400, "bad json")
        if not isinstance(req, dict) or req.get("model") not in MODELS:
            return self.deny(403, "model not allowed")
        mt = req.get("max_tokens")
        if not isinstance(mt, int) or mt <= 0 or mt > MAX_OUTPUT_TOKENS:
            req["max_tokens"] = MAX_OUTPUT_TOKENS
        data = json.dumps(req).encode()
        with lock:
            if count["n"] >= MAX_REQUESTS or count["bytes"] + len(data) > MAX_INPUT_BYTES:
                print("proxy: budget for this run reached", flush=True)
                return self.deny(429, "request budget for this run reached")
            count["n"] += 1
            count["bytes"] += len(data)
            k = count["n"]
        conn = http.client.HTTPSConnection(UPSTREAM_HOST, timeout=300)
        try:
            conn.request("POST", UPSTREAM_PATH, body=data, headers={
                "Content-Type": "application/json",
                "Accept": self.headers.get("Accept", "application/json"),
                "Authorization": "Bearer " + KEY,
            })
            resp = conn.getresponse()
            print(f"proxy: request {k} -> {resp.status}", flush=True)
            if resp.status in (401, 403):
                # DeepSeek's auth errors quote part of the key: never pass them on
                resp.read()
                return self.deny(resp.status, "upstream authentication failed (check the repo secret)")
            self.send_response(resp.status)
            self.send_header("Content-Type", resp.getheader("Content-Type", "application/json"))
            self.end_headers()
            while True:
                chunk = resp.read1(65536)
                if not chunk:
                    break
                self.wfile.write(chunk)
                self.wfile.flush()
        except Exception as e:  # never echo details that could carry headers
            print(f"proxy: request {k} failed: {type(e).__name__}", flush=True)
            try:
                self.deny(502, "upstream error")
            except Exception:
                pass
        finally:
            conn.close()


if __name__ == "__main__":
    if not KEY:
        sys.exit("proxy: DS_KEY is empty")
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8787
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler)
    print(f"proxy: listening on 127.0.0.1:{port}, models {sorted(MODELS)}, cap {MAX_REQUESTS}", flush=True)
    srv.serve_forever()
