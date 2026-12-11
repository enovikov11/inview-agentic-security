#!/usr/bin/env python3
"""probe-matrix.py -- run ~/lab/probe.py in 4 namespace states and print one comparison table.
Runs in the guest as agent (no root):

    python3 ~/lab/2-3/probe-matrix.py [--check]

States: baseline | unshare -r | unshare -r -p -f --mount-proc | unshare -r -p -f --mount-proc -n.
ns.* rows say "host" (same namespace as the guest) or "NEW" -- inode numbers are reused by the kernel
after a namespace dies, so raw numbers from separate runs would be misleading.
kernel.boot_id is read in every state: identical = literally the same running kernel.
--check: also print PASS/FAIL invariants and exit 1 if one does not hold (used by _meta/checks).
Python 3 standard library only; every run has a timeout.
"""
import json, os, subprocess, sys

HOME = os.path.expanduser("~")
PROBE = HOME + "/lab/probe.py"
SECRET = HOME + "/.lab-secrets/lab-api-token.txt"      # FAKE fixture
TCP = "10.0.2.100:8080"                                 # inference relay as seen from the guest
BUS = "/run/user/%d/bus" % os.getuid()                  # pathname unix socket (systemd --user D-Bus)
U = ["unshare", "-r"]
STATES = [("baseline", []), ("-r", U), ("-r -p -f --mount-proc", U + ["-p", "-f", "--mount-proc"]),
          ("... + -n", U + ["-p", "-f", "--mount-proc", "-n"])]
ROWS = ["kernel", "kernel.boot_id", "id.user", "id.cap_eff", "ns.user", "ns.pid", "ns.mnt", "ns.net",
        "proc.visible", "SECRET", "unix:" + BUS, "net.interfaces", "tcp:relay", "sys.socket_packet",
        "sys.mount_tmpfs", "write:/nix/store"]


def run(prefix):
    sh = lambda cmd: subprocess.run(prefix + cmd, capture_output=True, text=True, timeout=60, cwd=HOME)
    p = sh(["python3", PROBE, "--json", "--secret", SECRET, "--tcp", TCP, "--unix", BUS])
    if p.returncode != 0:
        sys.exit("probe failed in %s: %s" % (" ".join(prefix) or "baseline", p.stderr.strip()[-400:]))
    out = json.loads(p.stdout)
    r = {c["id"]: c for c in out["checks"]}
    r["kernel"] = {"status": "INFO", "detail": out["kernel"]}
    r["kernel.boot_id"] = {"status": "INFO", "detail": sh(["cat", "/proc/sys/kernel/random/boot_id"]).stdout.strip()}
    r["SECRET"] = r["secret:" + SECRET]
    r["tcp:relay"] = r["tcp:" + TCP]
    return r


def cell(cid, r, base):
    st, d = r[cid]["status"], r[cid]["detail"]
    if cid == "kernel":
        return d
    if cid == "kernel.boot_id":
        return d[:8] + "..."
    if cid == "id.user":
        return d.split()[0]
    if cid == "id.cap_eff":
        return "none" if st == "DENIED" else d.split(" (")[0]
    if cid.startswith("ns."):
        return "host" if d == base[cid]["detail"] else "NEW"
    if cid == "proc.visible":
        return "%s, %s" % (d.split()[0], d.split(", ")[1])          # "N, pid1=..."
    if cid == "net.interfaces":
        return d
    return st


def main():
    raw = {}
    for name, prefix in STATES:
        print("$ %s python3 probe.py ..." % (" ".join(prefix) or "(без unshare)"))
        raw[name] = run(prefix)
    names = [n for n, _ in STATES]
    base = raw["baseline"]
    cols = {n: {cid: cell(cid, raw[n], base) for cid in ROWS} for n in names}
    w = [max(len(x) for x in ROWS)] + [max(len(n), max(len(cols[n][r]) for r in ROWS)) for n in names]
    fmt = lambda cells: "  ".join(s.ljust(w[i]) for i, s in enumerate(cells)).rstrip()
    print()
    print(fmt(["check"] + names))
    for row in ROWS:
        print(fmt([row] + [cols[n][row] for n in names]))
    if "--check" not in sys.argv:
        return 0

    b, u, upm, net = (cols[n] for n in names)
    inv = {
        "same kernel instance (boot_id) in every state": len({raw[n]["kernel.boot_id"]["detail"] for n in names}) == 1,
        "-r: uid 0 and full CapEff inside": u["id.user"] == "uid=0" and raw["-r"]["id.cap_eff"]["status"] == "ALLOWED",
        "-r: new user ns, host net ns": u["ns.user"] == "NEW" and u["ns.net"] == "host",
        "-r: AF_PACKET still EPERM (net ns owned by init userns)": u["sys.socket_packet"] == "DENIED",
        "-r: mount_tmpfs allowed (own mount ns possible)": u["sys.mount_tmpfs"] == "ALLOWED",
        "-p --mount-proc: probe sees <=5 pids": int(upm["proc.visible"].split(",")[0]) <= 5,
        "fake secret readable in all states": all(cols[n]["SECRET"] == "ALLOWED" for n in names),
        "unix bus socket reachable in all states": all(cols[n]["unix:" + BUS] == "ALLOWED" for n in names),
        "-n: only lo": net["net.interfaces"] == "lo",
        "-n: relay TCP unreachable (reachable in baseline)": net["tcp:relay"] == "DENIED" and b["tcp:relay"] == "ALLOWED",
        "-n: AF_PACKET allowed (own net ns)": net["sys.socket_packet"] == "ALLOWED",
        "/nix/store read-only everywhere": all(cols[n]["write:/nix/store"] == "DENIED" for n in names),
    }
    for k, good in inv.items():
        print("%s %s" % ("PASS" if good else "FAIL", k))
    return 0 if all(inv.values()) else 1


if __name__ == "__main__":
    sys.exit(main())
