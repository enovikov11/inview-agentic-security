#!/usr/bin/env python3
"""broker.py -- minimal credential broker on a Unix socket (slide 3-3). Runs OUTSIDE the sandbox.

  python3 broker.py --socket /tmp/broker.sock --token-file ~/.lab-secrets/lab-api-token.txt \
                    [--upstream http://127.0.0.1:8099/report]

Speaks plain HTTP over the Unix socket, so the sandboxed client needs only curl:
  curl --unix-socket /run/broker.sock http://broker/report
Exactly ONE operation exists: GET /report -> the broker calls the upstream service with
"Authorization: Bearer <token>" and returns ONLY the response body. The token never crosses
the socket; there is no generic "proxy any URL" or "give me the token" operation.
"""
import argparse, os, socketserver, http.server, urllib.request, urllib.error

ap = argparse.ArgumentParser()
ap.add_argument("--socket", required=True)
ap.add_argument("--token-file", required=True)
ap.add_argument("--upstream", default="http://127.0.0.1:8099/report")
a = ap.parse_args()
TOKEN = open(a.token_file).read().strip()        # read once; the file stays outside the sandbox


class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/report":                  # allowlist of operations: one entry
            code, body = 403, b"403 broker: only GET /report is allowed\n"
        else:
            req = urllib.request.Request(a.upstream, headers={"Authorization": "Bearer " + TOKEN})
            try:
                with urllib.request.urlopen(req, timeout=5) as r:
                    code, body = r.status, r.read(65536)
            except urllib.error.HTTPError as e:
                code, body = 502, b"502 broker: upstream said %d\n" % e.code
        self.send_response(code)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def address_string(self):                         # Unix-socket peers have no (host, port)
        return "unix"

    def log_message(self, fmt, *args):
        print("[broker] %s" % (fmt % args), flush=True)


class Server(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True


if os.path.exists(a.socket):
    os.unlink(a.socket)
old = os.umask(0o077)                                 # socket 0600: only our uid may connect
srv = Server(a.socket, H)
os.umask(old)
print("[broker] listening on %s, upstream %s" % (a.socket, a.upstream), flush=True)
srv.serve_forever()
