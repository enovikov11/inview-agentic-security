#!/usr/bin/env python3
"""labhttp.py -- two controlled local HTTP services for the network slides (stdlib only, GUEST side).

  python3 labhttp.py ADDR:PORT NAME LOGFILE

NAME=data  (data.lab.test, ALLOWED):   GET /dict.txt   word list for `make fetch-dict`
                                       GET /go?to=URL  302 redirect to URL (open redirect, for the demo)
NAME=other (other.lab.test, FORBIDDEN): fake exfiltration sink -- logs every request (path + body size)
Both:                                   GET /whoami    which server answered + the Host header it got
Every request is appended to LOGFILE as one line: "<name> <client> <method> <path> host=<Host> body=<n>".
Nothing here talks to a real external host.
"""
import http.server, sys, urllib.parse

WORDS = ("alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho "
         "sigma tau upsilon phi chi psi omega").split()


class H(http.server.BaseHTTPRequestHandler):
    server_version = "labhttp/1"

    def log_message(self, fmt, *args):  # quiet stderr; we keep our own one-line log
        pass

    def _log(self, n=0):
        with open(LOG, "a") as f:
            f.write("%s %s %s %s host=%s body=%d\n" % (NAME, self.client_address[0], self.command,
                                                       self.path, self.headers.get("Host"), n))

    def _send(self, code, body, ctype="text/plain; charset=utf-8", extra=()):
        b = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(b)))
        for k, v in extra:
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(b)

    def do_GET(self):
        self._log()
        u = urllib.parse.urlsplit(self.path)
        if u.path == "/whoami":
            return self._send(200, "server=%s host-header=%s\n" % (NAME, self.headers.get("Host")))
        if NAME == "data" and u.path == "/dict.txt":
            return self._send(200, "\n".join(WORDS * 4) + "\n")
        if NAME == "data" and u.path == "/go":
            to = urllib.parse.parse_qs(u.query).get("to", ["/"])[0]
            return self._send(302, "redirect\n", extra=[("Location", to)])
        if NAME == "other":
            return self._send(200, "SINK: got %s\n" % self.path)
        return self._send(404, "not found\n")

    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0)
        self.rfile.read(n)
        self._log(n)
        self._send(200, "%s: received %d bytes\n" % (NAME.upper(), n))


if __name__ == "__main__":
    addr, NAME, LOG = sys.argv[1], sys.argv[2], sys.argv[3]
    host, port = addr.rsplit(":", 1)
    http.server.ThreadingHTTPServer((host, int(port)), H).serve_forever()
