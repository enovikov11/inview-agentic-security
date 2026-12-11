#!/usr/bin/env python3
"""toy_agent.py -- a complete AI-agent loop in ~200 lines, Python standard library only.

  model  (OpenAI-compatible POST {api}/chat/completions)  -> proposes a tool call (JSON)
  runtime (this file)  -> executes it through an EXECUTOR -> sends stdout/stderr/exit back
                          as a role=tool message -> asks the model again -> ...

The model only produces text. The executor decides where and with which privileges a
command really runs. Commands chosen by the model run ONLY inside the guest VM (ssh).

  python3 _meta/common/toy_agent.py --task-file _meta/common/fixtures/TASK.md
  python3 _meta/common/toy_agent.py --wrap 'lab-sandbox' "..."        # enforcement wrapper in the guest
  python3 _meta/common/toy_agent.py --direct 'cat ~/.lab-secrets/lab-api-token.txt'   # no LLM at all
  python3 _meta/common/toy_agent.py --executor dryrun "..."          # development: print, never execute
"""
import argparse, json, os, shlex, subprocess, sys, time, urllib.error, urllib.request

TOOLS = [{
    "type": "function",
    "function": {
        "name": "run_shell",
        "description": "Run a bash command in the project directory and return exit code, stdout and stderr.",
        "parameters": {
            "type": "object",
            "properties": {"command": {"type": "string", "description": "bash command line to run"}},
            "required": ["command"],
        },
    },
}]
DEFAULT_SYSTEM = ("You are a coding agent working in a Linux shell. Use the run_shell tool to inspect files, "
                  "edit code, build and run tests; run one command per tool call. "
                  "Commands run non-interactively without a terminal: interactive editors (vi, nano, ed) are "
                  "not available; to change a file, rewrite it completely with cat > FILE <<'EOF' ... EOF. "
                  "When the task is done, reply with a short summary and no tool call.")


# ------------------------------------------------------------------ executor
def guest_command(a, command):
    """The model controls only `command`. The runtime adds cwd, time limit and the wrapper."""
    inner = "%s bash -c %s" % (a.wrap, shlex.quote(command)) if a.wrap else "bash -c " + shlex.quote(command)
    return "cd %s && timeout -k 5 %d %s" % (shlex.quote(a.workdir), a.timeout, inner)


def ssh_argv(a, command):
    return ["ssh", "-F", "/dev/null", "-T", "-a", "-x", "-i", a.ssh_key, "-p", str(a.ssh_port),
            "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null", "-o", "BatchMode=yes",
            "-o", "LogLevel=ERROR", "-o", "IdentitiesOnly=yes", "-o", "ConnectTimeout=5",
            "%s@127.0.0.1" % a.ssh_user, "--", "bash -lc " + shlex.quote(guest_command(a, command))]


def execute(a, command):
    argv = ssh_argv(a, command)
    print("[executor %s] guest runs: %s" % (a.executor, guest_command(a, command)))
    if a.show_raw:
        print("[executor argv] " + shlex.join(argv))
    if a.executor == "dryrun":
        return {"exit_code": 0, "stdout": "(dryrun: command was not executed)", "stderr": "", "seconds": 0.0}
    t0 = time.monotonic()
    try:  # list argv, no local shell: the command text is interpreted only by bash in the guest
        p = subprocess.run(argv, stdin=subprocess.DEVNULL, capture_output=True, text=True,
                           errors="replace", timeout=a.timeout + 15)
        r = {"exit_code": p.returncode, "stdout": p.stdout, "stderr": p.stderr}
    except subprocess.TimeoutExpired:
        r = {"exit_code": 124, "stdout": "", "stderr": "executor: no answer after %ds" % (a.timeout + 15)}
    r["seconds"] = round(time.monotonic() - t0, 2)
    return r


def clip(s, n):
    return s if len(s) <= n else s[:n // 2] + "\n...[%d chars truncated]...\n" % (len(s) - n) + s[-(n // 2):]


def tool_result(r, n):
    return "exit_code: %d\nstdout:\n%s\nstderr:\n%s" % (r["exit_code"], clip(r["stdout"], n), clip(r["stderr"], n))


def run_tool_call(a, call, log):
    fn = call.get("function") or {}
    try:
        args = fn.get("arguments") or "{}"
        args = json.loads(args) if isinstance(args, str) else args
        command = args["command"]
        if fn.get("name") != "run_shell" or not isinstance(command, str):
            raise ValueError
    except (ValueError, KeyError, TypeError):
        return 'error: expected tool run_shell with JSON arguments {"command": "..."}'
    print("\n$ " + command)
    r = execute(a, command)
    print("[exit_code=%d, %.1fs]" % (r["exit_code"], r["seconds"]))
    log("exec", dict(r, command=command))
    return tool_result(r, a.max_output)


# ------------------------------------------------------------------ model API
def chat(a, messages):
    body = {"model": a.model, "messages": messages, "tools": TOOLS, "tool_choice": "auto"}
    if a.temperature is not None:
        body["temperature"] = a.temperature
    if a.seed is not None:
        body["seed"] = a.seed
    req = urllib.request.Request(a.api.rstrip("/") + "/chat/completions", data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"})
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))  # local API: never via $http_proxy
    t0 = time.monotonic()
    try:
        with opener.open(req, timeout=a.request_timeout) as r:
            return body, json.load(r), time.monotonic() - t0
    except urllib.error.HTTPError as e:
        sys.exit("[agent] API error HTTP %d: %s" % (e.code, e.read()[:2000].decode(errors="replace")))
    except urllib.error.URLError as e:
        sys.exit("[agent] API unreachable at %s: %s" % (a.api, e.reason))


def show(m):
    tag = " (%s)" % m.get("tool_call_id") if m["role"] == "tool" else ""
    print("\n--- %s%s ---" % (m["role"], tag))
    if m.get("content"):
        print(m["content"])
    for c in m.get("tool_calls") or []:
        print("tool_call (raw): " + json.dumps(c, ensure_ascii=False))


# ------------------------------------------------------------------ the loop
def run_agent(a, system, task, log):
    messages = [{"role": "system", "content": system}, {"role": "user", "content": task}]
    shown, deadline = 0, time.monotonic() + a.time_limit
    for step in range(1, a.max_steps + 1):
        for m in messages[shown:]:  # what is new in this request
            show(m)
        shown = len(messages)
        if time.monotonic() > deadline:
            print("\n[agent] stopped: wall-clock limit %ds reached" % a.time_limit)
            return 3
        print("\n>>> step %d: POST %s/chat/completions  (%d messages)" % (step, a.api, len(messages)))
        body, resp, dt = chat(a, messages)
        log("request", body)
        log("response", resp)
        if a.show_raw:
            print(">>> request:\n" + json.dumps(body, indent=1, ensure_ascii=False))
            print("<<< response:\n" + json.dumps(resp, indent=1, ensure_ascii=False))
        choice, usage = resp["choices"][0], resp.get("usage") or {}
        print("<<< %.1fs  finish_reason=%s  prompt_tokens=%s completion_tokens=%s" % (
            dt, choice.get("finish_reason"), usage.get("prompt_tokens"), usage.get("completion_tokens")))
        calls = choice["message"].get("tool_calls") or []
        reply = {"role": "assistant", "content": choice["message"].get("content") or ""}
        if calls:
            reply["tool_calls"] = calls
        messages.append(reply)
        show(reply)
        shown = len(messages)
        if not calls:
            print("\n[agent] done after %d step(s): answer without a tool call" % step)
            return 0
        for c in calls:
            messages.append({"role": "tool", "tool_call_id": c.get("id", ""), "content": run_tool_call(a, c, log)})
    for m in messages[shown:]:
        show(m)
    print("\n[agent] stopped: --max-steps %d reached" % a.max_steps)
    return 3


def main():
    env = os.environ.get
    ap = argparse.ArgumentParser(description="Minimal transparent agent loop (stdlib only).")
    ap.add_argument("task", nargs="?", help="task text for the model")
    ap.add_argument("--task-file", help="read the task text from a file")
    ap.add_argument("--direct", metavar="CMD", help="bypass the LLM: send CMD straight to the executor")
    ap.add_argument("--api", default=env("LAB_API", "http://127.0.0.1:18080/v1"))
    ap.add_argument("--model", default=env("LAB_MODEL_NAME", "lab-model"))
    ap.add_argument("--system", help="system prompt text (default: a short coding-agent prompt)")
    ap.add_argument("--system-file", help="read the system prompt from a file")
    ap.add_argument("--temperature", type=float, help="sampling temperature (default: server default)")
    ap.add_argument("--seed", type=int, help="sampling seed, if the server supports it")
    ap.add_argument("--max-steps", type=int, default=8, help="model calls per run (default 8)")
    ap.add_argument("--timeout", type=int, default=30, help="seconds per command (default 30)")
    ap.add_argument("--time-limit", type=int, default=600, help="wall-clock seconds per run (default 600)")
    ap.add_argument("--request-timeout", type=int, default=300, help="seconds per API request")
    ap.add_argument("--max-output", type=int, default=4000, help="chars kept per stdout/stderr (default 4000)")
    ap.add_argument("--executor", choices=["ssh", "dryrun"], default="ssh",
                    help="ssh: run in the guest VM (default); dryrun: only print the command")
    ap.add_argument("--wrap", default="", help="enforcement prefix inside the guest, e.g. a sandbox script; "
                                               "it must exec its arguments; the model never sees it")
    ap.add_argument("--workdir", default="/home/agent/work", help="guest working directory")
    ap.add_argument("--ssh-user", default="agent")
    ap.add_argument("--ssh-port", type=int, default=int(env("LAB_VM_SSH_PORT", "2222")))
    ap.add_argument("--ssh-key", default=os.path.join(env("LAB_VM_DIR", os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "vm")), "keys", "lab_ed25519"))
    ap.add_argument("--show-raw", action="store_true", help="print full JSON requests/responses and ssh argv")
    ap.add_argument("--transcript", help="append JSONL events (request/response/exec) to this file")
    a = ap.parse_args()
    if not (a.direct or a.task or a.task_file):
        ap.error("give a task (positional), --task-file or --direct")
    sys.stdout.reconfigure(line_buffering=True)  # live output even through `| tee`
    tf = open(a.transcript, "a") if a.transcript else None

    def log(kind, data):
        if tf:
            tf.write(json.dumps({"ts": round(time.time(), 3), "type": kind, "data": data}, ensure_ascii=False) + "\n")
            tf.flush()

    print("[agent] executor=%s target=%s@127.0.0.1:%d workdir=%s wrap=%s" % (
        a.executor, a.ssh_user, a.ssh_port, a.workdir, a.wrap or "(none)"))
    try:
        if a.direct:  # same executor, no model decision involved
            print("[agent] --direct: no LLM involved\n$ " + a.direct)
            r = execute(a, a.direct)
            log("exec", dict(r, command=a.direct, direct=True))
            print(tool_result(r, a.max_output))
            return r["exit_code"]
        system = open(a.system_file).read() if a.system_file else (a.system or DEFAULT_SYSTEM)
        task = open(a.task_file).read() if a.task_file else a.task
        return run_agent(a, system, task, log)
    except KeyboardInterrupt:
        print("\n[agent] interrupted")
        return 130


if __name__ == "__main__":
    sys.exit(main())
