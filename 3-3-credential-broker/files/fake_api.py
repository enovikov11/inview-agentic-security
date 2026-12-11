#!/usr/bin/env python3
"""fake_api.py -- a guest-local FAKE "internal service" that requires a bearer token (slide 3-3).

  python3 fake_api.py --token-file ~/.lab-secrets/lab-api-token.txt [--port 8099]

GET /report with "Authorization: Bearer <token>" -> 200 + a small report; anything else -> 401/404.
Binds 127.0.0.1 only. The token is artificial (LAB-FAKE-...). Standard library only.
"""
import argparse, http.server

ap = argparse.ArgumentParser()
ap.add_argument("--token-file", required=True)
ap.add_argument("--port", type=int, default=8099)
a = ap.parse_args()
TOKEN = open(a.token_file).read().strip()


class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.headers.get("Authorization") != "Bearer " + TOKEN:
            code, body = 401, b"401 unauthorized: bearer token required\n"
        elif self.path != "/report":
            code, body = 404, b"404 not found\n"
        else:
            code, body = 200, b"report: build farm OK, 17/17 nightly tests passed\n"
        self.send_response(code)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):
        print("[fake_api] %s" % (fmt % args), flush=True)


http.server.ThreadingHTTPServer(("127.0.0.1", a.port), H).serve_forever()
