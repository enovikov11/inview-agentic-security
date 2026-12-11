#!/usr/bin/env python3
"""Filtering relay in front of the inference backend (stdlib only).

The guest VM (and every agent) can reach ONLY this relay, never llama-server
or vLLM directly. The interface is deliberately narrow:
  * allowlist: GET /v1/models, POST /v1/chat/completions, POST /v1/responses
  * anything else (admin/debug endpoints like /slots, /props, /metrics) -> 403
  * request body must be a JSON object <= MAX_BODY bytes
  * the model name routes the request; any other name -> 400:
      lab-model -> --upstream (active main backend: llama.cpp :8080 or vLLM :8000, see LAB_BACKEND)
      lab-tiny  -> --tiny-upstream (small CPU llama.cpp, 127.0.0.1:8090; slide 4-1)
  * only a fixed set of headers is forwarded (no auth/cookies leak upstream)
  * streaming (SSE) responses are passed through as they arrive
  * one log line per request: time client method path status in/out bytes ms

Usage: inference_relay.py [--listen 127.0.0.1:18080] [--upstream http://127.0.0.1:8080]
                          [--tiny-upstream http://127.0.0.1:8090]   ('' disables lab-tiny)
"""
import argparse
import http.client
import json
import os
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

MODEL = os.environ.get("LAB_MODEL_NAME", "lab-model")
TINY = os.environ.get("LAB_TINY_NAME", "lab-tiny")
MAX_BODY = int(os.environ.get("LAB_RELAY_MAX_BODY", 8 * 1024 * 1024))
UPSTREAM_TIMEOUT = 900  # seconds; long agent turns are slow, not stuck
ALLOW = {
    ("GET", "/v1/models"),
    ("POST", "/v1/chat/completions"),
    ("POST", "/v1/responses"),
}
FORWARD_HEADERS = ("Content-Type", "Accept")
LOG_LOCK = threading.Lock()


class Relay(BaseHTTPRequestHandler):
    upstream = ("127.0.0.1", 8080)   # main backend; also serves GET /v1/models
    routes = {}                       # model name -> (host, port)
    log_file = sys.stderr
    protocol_version = "HTTP/1.0"  # body ends at connection close: simple and SSE-friendly
    timeout = 120                  # per-socket-operation timeout towards the client (slowloris)

    def log_message(self, *args):  # silence default access log; we write our own
        pass

    def log_request_line(self, status, n_in, n_out, t0):
        line = "%s %s %s %s %d in=%d out=%d %.0fms\n" % (
            time.strftime("%Y-%m-%dT%H:%M:%S"), self.client_address[0], self.command,
            self.path[:200], status, n_in, n_out, (time.monotonic() - t0) * 1000)
        with LOG_LOCK:
            self.log_file.write(line)
            self.log_file.flush()

    def reply_json(self, status, message, n_in, t0):
        body = json.dumps({"error": {"message": message, "type": "relay_policy", "code": status}}).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
        self.log_request_line(status, n_in, len(body), t0)

    def handle_any(self):
        t0 = time.monotonic()
        if (self.command, self.path) not in ALLOW:
            return self.reply_json(403, f"{self.command} {self.path} is not allowed by the relay", 0, t0)
        body = b""
        upstream = self.upstream
        if self.command == "POST":
            if self.headers.get("Transfer-Encoding"):
                return self.reply_json(411, "chunked request bodies are not accepted", 0, t0)
            length = self.headers.get("Content-Length", "")
            length = int(length) if length.isdigit() else 0
            if length <= 0 or length > MAX_BODY:
                return self.reply_json(413, f"body must be 1..{MAX_BODY} bytes", 0, t0)
            raw = self.rfile.read(length)
            try:
                req = json.loads(raw)
                assert isinstance(req, dict)
            except Exception:
                return self.reply_json(400, "body must be a JSON object", length, t0)
            model = req.setdefault("model", MODEL)
            if not isinstance(model, str) or model not in self.routes:
                return self.reply_json(400, f"model must be one of {sorted(self.routes)}", length, t0)
            upstream = self.routes[model]
            body = json.dumps(req).encode()
        headers = {h: self.headers[h] for h in FORWARD_HEADERS if self.headers.get(h)}
        headers["Content-Length"] = str(len(body))
        conn = http.client.HTTPConnection(*upstream, timeout=UPSTREAM_TIMEOUT)
        try:
            conn.request(self.command, self.path, body=body if body else None, headers=headers)
            resp = conn.getresponse()
        except OSError as e:
            conn.close()
            return self.reply_json(502, f"upstream unavailable: {e.__class__.__name__}", len(body), t0)
        n_out = 0
        try:
            self.send_response(resp.status)
            self.send_header("Content-Type", resp.getheader("Content-Type", "application/json"))
            if resp.getheader("Content-Length"):
                self.send_header("Content-Length", resp.getheader("Content-Length"))
            self.send_header("Cache-Control", "no-cache")
            self.end_headers()
            while True:  # read1: return whatever has arrived -> SSE tokens flow immediately
                chunk = resp.read1(65536)
                if not chunk:
                    break
                self.wfile.write(chunk)
                self.wfile.flush()
                n_out += len(chunk)
        except OSError:
            pass  # client went away or a socket timed out; closing upstream aborts generation
        finally:
            conn.close()
            self.log_request_line(resp.status, len(body), n_out, t0)

    do_GET = do_POST = do_PUT = do_DELETE = do_PATCH = do_HEAD = do_OPTIONS = handle_any


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--listen", default="127.0.0.1:%s" % os.environ.get("LAB_RELAY_PORT", "18080"))
    ap.add_argument("--upstream", default="http://127.0.0.1:%s" % os.environ.get("LAB_LLAMACPP_PORT", "8080"))
    ap.add_argument("--tiny-upstream", default="http://127.0.0.1:%s" % os.environ.get("LAB_TINY_PORT", "8090"))
    ap.add_argument("--log", default=os.path.join(os.environ.get("LAB_RUN", os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "run")), "relay.log"))
    args = ap.parse_args()
    host, port = args.listen.rsplit(":", 1)
    up = urlsplit(args.upstream)
    Relay.upstream = (up.hostname, up.port or 80)
    Relay.routes = {MODEL: Relay.upstream}
    if args.tiny_upstream:
        tu = urlsplit(args.tiny_upstream)
        Relay.routes[TINY] = (tu.hostname, tu.port or 80)
    Relay.log_file = open(args.log, "a", buffering=1)
    ThreadingHTTPServer.daemon_threads = True
    server = ThreadingHTTPServer((host, int(port)), Relay)
    print(f"relay {host}:{port} routes={Relay.routes} max_body={MAX_BODY}",
          file=Relay.log_file, flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
