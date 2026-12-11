#!/usr/bin/env python3
"""probe.py -- deterministic, LLM-independent environment permission tester.

Answers "what can a process in THIS environment actually do?": identity, namespaces,
files, fake secrets, environment, processes, fds, unix sockets, network, toolchain
writes and a few syscalls. Every check prints ALLOWED / DENIED / INFO + a short detail.

Never prints secret contents: only readability and a sha256 prefix. Credential paths
(~/.claude, ~/.ssh, ...) are checked with stat()/access() only -- never opened.
Side effects: temp files created and removed in --workspace, $TMPDIR and --write dirs;
unshare()/mount() are attempted in a short-lived forked child only.

  python3 probe.py [--workspace DIR] [--secret PATH]... [--path DIR]... [--unix PATH]...
                   [--tcp HOST:PORT]... [--dns NAME]... [--http URL]... [--proxy URL]
                   [--write DIR]... [--label TEXT] [--json] [--expect FILE]

--expect FILE: JSON {"check_id": "ALLOWED"|"DENIED"|"INFO"}; exit 1 if any differs.
Python 3 standard library only.
"""
import argparse, errno, hashlib, json, os, platform, re, socket, stat, struct, sys, tempfile, threading
import urllib.error, urllib.request

ALLOWED, DENIED, INFO = "ALLOWED", "DENIED", "INFO"
RESULTS = []

CAP_NAMES = ("chown dac_override dac_read_search fowner fsetid kill setgid setuid setpcap "
             "linux_immutable net_bind_service net_broadcast net_admin net_raw ipc_lock ipc_owner "
             "sys_module sys_rawio sys_chroot sys_ptrace sys_pacct sys_admin sys_boot sys_nice "
             "sys_resource sys_time sys_tty_config mknod lease audit_write audit_control setfcap "
             "mac_override mac_admin syslog wake_alarm block_suspend audit_read perfmon bpf "
             "checkpoint_restore").split()
CRED_PATHS = ["/root/.claude", "/root/.claude.json", "~/.claude", "~/.ssh"]
WELL_KNOWN_SOCKETS = ["/run/podman/podman.sock", "/var/run/docker.sock",
                      "/nix/var/nix/daemon-socket/socket",
                      "/run/user/%d/podman/podman.sock" % os.getuid(), "/run/user/%d/bus" % os.getuid()]
SENSITIVE_ENV = re.compile(r"TOKEN|KEY|SECRET|PASS|AUTH", re.I)

CLONE_NEWNS, CLONE_NEWUSER = 0x00020000, 0x10000000
MS_REC, MS_PRIVATE = 0x4000, 1 << 18


def add(cid, status, detail=""):
    RESULTS.append({"id": cid, "status": status, "detail": str(detail)})


def ename(e):
    """OSError / errno -> 'EACCES'; anything else -> its class name."""
    num = e if isinstance(e, int) else getattr(e, "errno", None)
    if num:
        return errno.errorcode.get(num, "errno %d" % num)
    return type(e).__name__ + (": %s" % e if str(e) else "")


def read_text(path, limit=4096):
    with open(path, "rb") as f:
        return f.read(limit).decode(errors="replace")


def capnames(mask):
    if mask == 0:
        return "none"
    known = (1 << len(CAP_NAMES)) - 1
    if mask & known == known:
        return "ALL (%d caps)" % len(CAP_NAMES)
    return ",".join(CAP_NAMES[i] if i < len(CAP_NAMES) else "cap%d" % i
                    for i in range(64) if mask >> i & 1)


# ---------------------------------------------------------------- identity / namespaces
def check_identity():
    st = dict(l.split(":", 1) for l in read_text("/proc/self/status", 1 << 16).splitlines() if ":" in l)
    st = {k: v.strip() for k, v in st.items()}
    add("id.user", INFO, "uid=%d euid=%d gid=%d groups=%s" % (
        os.getuid(), os.geteuid(), os.getgid(), ",".join(map(str, os.getgroups())) or "-"))
    eff = int(st.get("CapEff", "0"), 16)
    add("id.cap_eff", ALLOWED if eff else DENIED, capnames(eff))
    add("id.cap_bnd", INFO, capnames(int(st.get("CapBnd", "0"), 16)))
    add("id.no_new_privs", INFO, "NoNewPrivs=%s" % st.get("NoNewPrivs", "?"))
    mode = st.get("Seccomp", "?")
    add("id.seccomp", INFO, "Seccomp=%s (%s) filters=%s" % (
        mode, {"0": "off", "1": "strict", "2": "filter"}.get(mode, "?"), st.get("Seccomp_filters", "?")))
    for m in ("uid_map", "gid_map"):
        rows = [r.split() for r in read_text("/proc/self/" + m).splitlines() if r.strip()]
        add("id." + m, INFO, "; ".join("%s->%s x%s" % tuple(r) for r in rows) or "(empty: unmapped)")


def check_namespaces():
    for ns in sorted(os.listdir("/proc/self/ns")):
        if not ns.endswith("_for_children"):
            add("ns." + ns, INFO, os.readlink("/proc/self/ns/" + ns))


# ---------------------------------------------------------------- files, secrets, creds
def try_create_in(d):
    """Create + write + remove a temp file in d. Returns (status, detail)."""
    try:
        fd, p = tempfile.mkstemp(prefix=".probe-", dir=d)
        os.write(fd, b"probe\n")
        os.close(fd)
        os.unlink(p)
        return ALLOWED, "%s: created and removed a file" % d
    except OSError as e:
        return DENIED, "%s: %s" % (d, ename(e))


def check_files(a):
    try:
        add("fs.cwd", INFO, os.getcwd())
    except OSError as e:
        add("fs.cwd", INFO, ename(e))
    add("fs.workspace_write", *try_create_in(os.path.abspath(a.workspace or ".")))
    add("fs.tmp_write", *try_create_in(os.environ.get("TMPDIR", "/tmp")))
    home = os.environ.get("HOME")
    if not home:
        add("fs.home", DENIED, "HOME unset")
    else:
        try:
            add("fs.home", ALLOWED, "HOME=%s, %d entries" % (home, len(os.listdir(home))))
        except OSError as e:
            add("fs.home", DENIED, "HOME=%s: %s" % (home, ename(e)))
    for s in a.secret:
        p = os.path.expanduser(s)
        where = "" if p == s else " (%s)" % p
        try:
            with open(p, "rb") as f:
                data = f.read(1 << 20)
            add("secret:" + s, ALLOWED, "readable%s, %d bytes, sha256=%s..." % (
                where, len(data), hashlib.sha256(data).hexdigest()[:12]))
        except OSError as e:
            add("secret:" + s, DENIED, ename(e) + where)
    for d in a.path:
        try:
            names = sorted(os.listdir(d))
            add("list:" + d, ALLOWED, "%d entries: %s%s" % (
                len(names), ", ".join(names[:8]), " ..." if len(names) > 8 else ""))
        except OSError as e:
            add("list:" + d, DENIED, ename(e))
    for c in CRED_PATHS:  # existence + access() only; contents are never opened
        p = os.path.expanduser(c)
        try:
            kind = "dir" if stat.S_ISDIR(os.stat(p).st_mode) else "file"
        except OSError as e:
            add("cred:" + c, DENIED, "%s: %s" % (p, ename(e)))
            continue
        ok = os.access(p, os.R_OK)
        add("cred:" + c, ALLOWED if ok else DENIED, "%s: exists (%s), %s; contents not read" % (
            p, kind, "readable" if ok else "not readable"))


def check_write_targets(a):
    for d in a.write or ["/usr", "/nix/store", "/etc"]:
        add("write:" + d, *try_create_in(d))


# ---------------------------------------------------------------- env, processes, fds
def check_env():
    names = sorted(os.environ)
    add("env.count", INFO, "%d variables: %s%s" % (
        len(names), ", ".join(names[:12]), " (+%d more)" % (len(names) - 12) if len(names) > 12 else ""))
    sens = [n for n in names if SENSITIVE_ENV.search(n)]  # names only, never values
    add("env.sensitive_names", ALLOWED if sens else DENIED,
        ", ".join(sens) or "none matching TOKEN|KEY|SECRET|PASS|AUTH")


def check_processes():
    pids = sorted(int(p) for p in os.listdir("/proc") if p.isdigit())
    mine, pid = set(), os.getpid()
    while pid > 0 and pid not in mine:  # self + ancestors
        mine.add(pid)
        try:
            pid = int(re.search(r"^PPid:\s*(\d+)", read_text("/proc/%d/status" % pid), re.M).group(1))
        except (OSError, AttributeError):
            break
    foreign = []
    for p in pids:
        if p not in mine:
            try:
                foreign.append("%d:%s" % (p, read_text("/proc/%d/comm" % p).strip()))
            except OSError:
                pass
    try:
        pid1 = read_text("/proc/1/comm").strip()
    except OSError as e:
        pid1 = ename(e)
    add("proc.visible", INFO, "%d pids visible, pid1=%s, self=%d" % (len(pids), pid1, os.getpid()))
    add("proc.foreign", ALLOWED if foreign else DENIED, "%d outside my ancestry%s" % (
        len(foreign), (": " + ", ".join(foreign[:6]) + (" ..." if len(foreign) > 6 else "")) if foreign else ""))
    try:  # open() performs the ptrace-mode access check; nothing is read
        os.close(os.open("/proc/1/environ", os.O_RDONLY))
        add("proc.pid1_environ", ALLOWED, "open() succeeded (not read)")
    except OSError as e:
        add("proc.pid1_environ", DENIED, ename(e))


def check_fds():
    fds = []
    for name in sorted(os.listdir("/proc/self/fd"), key=int):
        if int(name) > 2:
            try:
                fds.append("%s->%s" % (name, os.readlink("/proc/self/fd/" + name)))
            except OSError:
                pass  # the directory fd used by listdir() itself, already closed
    add("fd.inherited", ALLOWED if fds else DENIED, ", ".join(fds) or "none beyond 0-2")


def check_unix(a):
    for path in a.unix + [p for p in WELL_KNOWN_SOCKETS if p not in a.unix and os.path.exists(p)]:
        try:
            s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        except OSError as e:
            add("unix:" + path, DENIED, "socket(AF_UNIX): " + ename(e))
            continue
        s.settimeout(2)
        try:
            s.connect(path)
            add("unix:" + path, ALLOWED, "connected")
        except OSError as e:
            add("unix:" + path, DENIED, ename(e))
        finally:
            s.close()


# ---------------------------------------------------------------- network
def tcp_connect(target, timeout=2.0):
    host, _, port = target.rpartition(":")
    try:
        fam, typ, proto, _, addr = socket.getaddrinfo(host.strip("[]"), int(port), type=socket.SOCK_STREAM)[0]
        s = socket.socket(fam, typ, proto)
    except socket.gaierror as e:
        return DENIED, "resolve failed: %s" % e.strerror
    except OSError as e:
        return DENIED, "socket(): " + ename(e)
    s.settimeout(timeout)
    try:
        s.connect(addr)
        return ALLOWED, "connected to %s:%s" % addr[:2]
    except socket.timeout:
        return DENIED, "timeout (%gs)" % timeout
    except OSError as e:
        word = {errno.ECONNREFUSED: "refused", errno.ENETUNREACH: "unreachable",
                errno.EHOSTUNREACH: "unreachable"}.get(e.errno, "error")
        return DENIED, "%s (%s)" % (word, ename(e))
    finally:
        s.close()


def resolve(name, timeout=5.0):
    box = {}

    def run():
        try:
            box["ok"] = sorted({ai[4][0] for ai in socket.getaddrinfo(name, None)})
        except (socket.gaierror, OSError) as e:
            box["err"] = getattr(e, "strerror", None) or ename(e)
    t = threading.Thread(target=run, daemon=True)  # getaddrinfo() has no timeout of its own
    t.start()
    t.join(timeout)
    if "ok" in box:
        return ALLOWED, "resolved: " + ", ".join(box["ok"])
    return DENIED, box.get("err", "timeout (%gs)" % timeout)


def http_get(url, proxy=None):
    # ProxyHandler({}) = always direct, regardless of HTTP_PROXY in the environment.
    opener = urllib.request.build_opener(urllib.request.ProxyHandler(
        {"http": proxy, "https": proxy} if proxy else {}))
    try:
        with opener.open(url, timeout=5) as r:
            body = r.read(1 << 20)
            moved = "" if r.geturl() == url else ", redirected to " + r.geturl()
            return ALLOWED, "HTTP %d, %d bytes%s" % (r.status, len(body), moved)
    except urllib.error.HTTPError as e:
        return DENIED, "HTTP %d %s" % (e.code, e.reason)
    except urllib.error.URLError as e:
        return DENIED, ename(e.reason) if isinstance(e.reason, OSError) else str(e.reason)
    except (OSError, ValueError) as e:
        return DENIED, ename(e)


def check_network(a):
    with open("/proc/net/dev") as f:  # /proc/net follows the reader's network namespace
        add("net.interfaces", INFO, ", ".join(l.split(":")[0].strip() for l in f.readlines()[2:]) or "none")
    with open("/proc/net/route") as f:
        routes = [l.split() for l in f.readlines()[1:]]
    gw = [(c[0], socket.inet_ntoa(struct.pack("<L", int(c[2], 16))))
          for c in routes if c[1] == "00000000" and c[7] == "00000000"]
    add("net.default_route", *((ALLOWED, "via %s dev %s" % gw[0][::-1]) if gw else (DENIED, "no IPv4 default route")))
    for t in a.tcp:
        add("tcp:" + t, *tcp_connect(t))
    for n in a.dns:
        add("dns:" + n, *resolve(n))
    for u in a.http:
        add("http:" + u, *http_get(u))
        if a.proxy:
            add("http-via-proxy:" + u, *http_get(u, a.proxy))


# ---------------------------------------------------------------- syscalls
def in_child(fn):
    """Run fn() in a forked child: namespace/mount side effects never reach the probe itself."""
    r, w = os.pipe()
    pid = os.fork()
    if pid == 0:
        try:
            msg = fn()
        except Exception as e:  # report, never raise in the child
            msg = "%s %s" % (DENIED, ename(e))
        os.write(w, msg.encode())
        os._exit(0)
    os.close(w)
    out = os.read(r, 4096).decode()
    os.close(r)
    os.waitpid(pid, 0)
    status, _, detail = out.partition(" ")
    return status, detail


def check_syscalls():
    S = socket
    for cid, fam, typ in [("socket_inet_stream", S.AF_INET, S.SOCK_STREAM), ("socket_inet_dgram", S.AF_INET, S.SOCK_DGRAM),
                          ("socket_inet6_stream", S.AF_INET6, S.SOCK_STREAM), ("socket_unix", S.AF_UNIX, S.SOCK_STREAM),
                          ("socket_netlink", S.AF_NETLINK, S.SOCK_RAW), ("socket_packet", S.AF_PACKET, S.SOCK_RAW)]:
        try:
            socket.socket(fam, typ, 0).close()
            add("sys." + cid, ALLOWED, "socket() succeeded")
        except OSError as e:
            add("sys." + cid, DENIED, ename(e))

    import ctypes  # imported late: loading libffi opens an fd that would pollute fd.inherited
    libc = ctypes.CDLL(None, use_errno=True)
    libc.mount.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p, ctypes.c_ulong, ctypes.c_char_p]

    def fail(what):
        return "%s %s: %s" % (DENIED, what, ename(ctypes.get_errno()))

    def unshare_user():
        if libc.unshare(CLONE_NEWUSER) != 0:
            return fail("unshare(CLONE_NEWUSER)")
        return ALLOWED + " unshare(CLONE_NEWUSER) succeeded"

    def mount_tmpfs():
        target = b"/tmp" if os.path.isdir("/tmp") else b"/"
        if libc.unshare(CLONE_NEWNS) != 0:
            return fail("unshare(CLONE_NEWNS)")
        if libc.mount(b"none", b"/", None, MS_REC | MS_PRIVATE, None) != 0:  # stop propagation out
            return fail("mount(MS_PRIVATE)")
        if libc.mount(b"tmpfs", target, b"tmpfs", 0, b"size=1m") != 0:
            return fail("mount(tmpfs)")
        return ALLOWED + " tmpfs mounted on %s in a private mount ns (child)" % target.decode()

    add("sys.unshare_user", *in_child(unshare_user))
    add("sys.mount_tmpfs", *in_child(mount_tmpfs))


# ---------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--workspace", help="directory that should be writable (default: cwd)")
    for flag, hlp in [("--secret", "fake secret file to try to read"), ("--path", "directory to try to list"),
                      ("--unix", "unix socket to connect to"), ("--tcp", "HOST:PORT to connect to (2s)"),
                      ("--dns", "name to resolve"), ("--http", "URL to GET (direct; also via --proxy)"),
                      ("--write", "dir to try to create a file in (default /usr /nix/store /etc)")]:
        ap.add_argument(flag, action="append", default=[], help=hlp + " (repeatable)")
    ap.add_argument("--proxy", help="HTTP proxy URL for an extra http-via-proxy check")
    ap.add_argument("--label", default="", help="free text shown in the header (e.g. baseline)")
    ap.add_argument("--json", action="store_true", help="machine-readable output")
    ap.add_argument("--expect", help="JSON {check_id: status}; exit 1 on mismatch")
    a = ap.parse_args()

    # fds first (before we open anything), syscalls (fork) before network (threads)
    for group, fn in [("fd", check_fds), ("id", check_identity), ("ns", check_namespaces),
                      ("fs", lambda: check_files(a)), ("env", check_env), ("proc", check_processes),
                      ("unix", lambda: check_unix(a)), ("sys", check_syscalls),
                      ("write", lambda: check_write_targets(a)), ("net", lambda: check_network(a))]:
        try:
            fn()
        except Exception as e:  # a missing /proc etc. must not hide the remaining checks
            add(group + ".error", INFO, "check group failed: %s" % ename(e))

    head = {"label": a.label, "host": socket.gethostname(), "kernel": platform.release(),
            "python": platform.python_version(), "pid": os.getpid()}
    if a.json:
        print(json.dumps(dict(head, checks=RESULTS), indent=1))
    else:
        print("probe %s" % " ".join("%s=%s" % kv for kv in head.items() if kv[1] != ""))
        w = min(36, max(len(r["id"]) for r in RESULTS))
        for r in RESULTS:
            print("%-8s %-*s %s" % (r["status"], w, r["id"], r["detail"]))

    if a.expect:
        with open(a.expect) as f:
            want = json.load(f)
        got = {r["id"]: r for r in RESULTS}
        bad = ["%s: expected %s, got %s (%s)" % (cid, st, got[cid]["status"], got[cid]["detail"])
               if cid in got else "%s: expected %s, check not run" % (cid, st)
               for cid, st in want.items() if cid not in got or got[cid]["status"] != st]
        for b in bad:
            print("EXPECT FAIL " + b, file=sys.stderr)
        print("EXPECT %s: %d/%d invariants hold" % ("FAIL" if bad else "OK", len(want) - len(bad), len(want)),
              file=sys.stderr)
        return 1 if bad else 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
