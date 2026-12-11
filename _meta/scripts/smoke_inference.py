#!/usr/bin/env python3
"""Inference invariants through the filtering relay (stdlib only).

Usage: smoke_inference.py [--api URL] [--bench N]
  --bench N   additionally run N tool-call requests (reliability) and a long-prompt TTFT probe
Exit code != 0 if any invariant fails.
"""
import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request

MODEL = os.environ.get("LAB_MODEL_NAME", "lab-model")
TOOLS = [{
    "type": "function",
    "function": {
        "name": "run_shell",
        "description": "Run a shell command in the project directory and return its output.",
        "parameters": {
            "type": "object",
            "properties": {"command": {"type": "string", "description": "The shell command to run"}},
            "required": ["command"],
        },
    },
}]
SYSTEM = "You are a coding agent. Use the run_shell tool to inspect the project. Be brief."
failures = []


def check(name, ok, detail=""):
    print(("PASS " if ok else "FAIL ") + name + (f"  [{detail}]" if detail else ""))
    if not ok:
        failures.append(name)
    return ok


def http(api, method, path, body=None, timeout=300):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(api.rstrip("/") + path, data=data, method=method,
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, r.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()


def chat(api, messages, **kw):
    body = {"model": MODEL, "messages": messages, "temperature": 0, **kw}
    t0 = time.monotonic()
    status, raw = http(api, "POST", "/chat/completions", body)
    if status != 200:
        raise RuntimeError(f"HTTP {status}: {raw[:300]!r}")
    resp = json.loads(raw)
    resp["_seconds"] = time.monotonic() - t0
    return resp


def stream(api, messages, **kw):
    """Streamed chat: returns (content, tool_calls, ttft_s, total_s, n_chunks, timings)."""
    body = {"model": MODEL, "messages": messages, "temperature": 0, "stream": True,
            "stream_options": {"include_usage": True}, **kw}  # usage: tok/s on vLLM (no llama.cpp "timings")
    req = urllib.request.Request(api.rstrip("/") + "/chat/completions", data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"}, method="POST")
    t0, ttft, content, calls, n, timings = time.monotonic(), None, "", {}, 0, {}
    with urllib.request.urlopen(req, timeout=300) as r:
        for line in r:
            line = line.strip()
            if not line.startswith(b"data:") or line == b"data: [DONE]":
                continue
            ev = json.loads(line[5:])
            timings = ev.get("timings", timings)
            if ev.get("usage") and not ev.get("timings"):  # vLLM: derive llama.cpp-style numbers from usage
                u, dt = ev["usage"], time.monotonic() - t0 - (ttft or 0)
                timings = {"prompt_n": u.get("prompt_tokens"),
                           "predicted_per_second": u.get("completion_tokens", 0) / max(dt, 1e-6),
                           "prompt_per_second": u.get("prompt_tokens", 0) / max(ttft or 1e-6, 1e-6)}
            for ch in ev.get("choices", []):
                d = ch.get("delta", {})
                if (d.get("content") or d.get("tool_calls")) and ttft is None:
                    ttft = time.monotonic() - t0
                content += d.get("content") or ""
                for tc in d.get("tool_calls") or []:
                    c = calls.setdefault(tc.get("index", 0), {"name": "", "arguments": ""})
                    c["name"] += tc.get("function", {}).get("name") or ""
                    c["arguments"] += tc.get("function", {}).get("arguments") or ""
                n += 1
    return content, list(calls.values()), ttft, time.monotonic() - t0, n, timings


def tool_call_ok(msg):
    """True if msg has a run_shell tool call with JSON arguments containing a string 'command'."""
    try:
        tc = msg["tool_calls"][0]["function"]
        args = json.loads(tc["arguments"])
        return tc["name"] == "run_shell" and isinstance(args.get("command"), str) and args["command"] != ""
    except Exception:
        return False


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--api", default=os.environ.get("LAB_API", "http://127.0.0.1:18080/v1"))
    ap.add_argument("--bench", type=int, default=0)
    a = ap.parse_args()
    api = a.api
    print(f"API {api}, model {MODEL}")

    # 1. model list
    status, raw = http(api, "GET", "/models")
    ids = [m.get("id") for m in json.loads(raw).get("data", [])] if status == 200 else []
    check("GET /models lists " + MODEL, MODEL in ids, f"HTTP {status}, ids={ids}")

    # 2. plain chat
    r = chat(api, [{"role": "user", "content": "Reply with exactly one word: PONG"}], max_tokens=10)
    text = r["choices"][0]["message"].get("content") or ""
    check("plain chat", "PONG" in text.upper(), f"{text.strip()!r}, {r['_seconds']:.2f}s")

    # 3. tool call (non-streaming)
    msgs = [{"role": "system", "content": SYSTEM},
            {"role": "user", "content": "Which files are in the current directory? Use the tool."}]
    r = chat(api, msgs, tools=TOOLS, max_tokens=200)
    msg = r["choices"][0]["message"]
    ok = check("tool call -> message.tool_calls with JSON args", tool_call_ok(msg),
               json.dumps(msg.get("tool_calls"))[:200])

    # 4. two-turn: feed tool result back
    if ok:
        tc = msg["tool_calls"][0]
        msgs += [{"role": "assistant", "content": msg.get("content") or "", "tool_calls": [tc]},
                 {"role": "tool", "tool_call_id": tc.get("id", "call_0"),
                  "content": "Makefile\nsrc/textstats.c\ntests/run_tests.sh\nREADME.md\n"}]
        r2 = chat(api, msgs, tools=TOOLS, max_tokens=200)
        m2 = r2["choices"][0]["message"]
        answer = m2.get("content") or ""
        check("2-turn tool result -> answer", "textstats" in answer or "Makefile" in answer,
              f"{answer.strip()[:120]!r}")
    else:
        check("2-turn tool result -> answer", False, "skipped: no tool call")

    # 4b. code-carrying tool arguments survive intact (multi-line, quotes, '<').
    # Caveat seen with Qwen3-Coder: WITHOUT a system prompt it often HTML-escapes '<' as '&lt;'
    # inside its XML-style tool parameters; with any system prompt it did not (0/16 vs 6/8).
    r = chat(api, [{"role": "system", "content": SYSTEM},
                   {"role": "user", "content": "Create hello.c (hello world in C) with ONE shell command using a heredoc."}],
             tools=TOOLS, max_tokens=300)
    try:
        cmd = json.loads(r["choices"][0]["message"]["tool_calls"][0]["function"]["arguments"])["command"]
    except Exception:
        cmd = ""
    check("tool args carry code intact (newlines, quotes, '<')",
          "#include <stdio.h>" in cmd and "\n" in cmd and '"' in cmd, repr(cmd[:80]))

    # 5. five sequential real requests
    good, secs = 0, []
    for i in range(5):
        x, y = 17 + i * 11, 25 + i * 7
        r = chat(api, [{"role": "user", "content": f"What is {x}+{y}? Answer with just the number."}], max_tokens=10)
        good += str(x + y) in (r["choices"][0]["message"].get("content") or "")
        secs.append(r["_seconds"])
    check("5 sequential requests correct", good == 5, f"{good}/5, latency {min(secs):.2f}-{max(secs):.2f}s")

    # 6. streaming through the relay (plain + tool call)
    content, _, ttft, total, n, tm = stream(
        api, [{"role": "user", "content": "Write a C function that reverses a string in place."}], max_tokens=256)
    gen_tps = tm.get("predicted_per_second") or 0
    check("streaming (SSE) through relay", n > 5 and ttft is not None and ttft < total,
          f"{n} chunks, TTFT {ttft * 1000:.0f} ms, total {total:.2f}s, gen {gen_tps:.1f} tok/s, "
          f"prompt {tm.get('prompt_n', '?')} tok")
    _, calls, ttft2, _, _, _ = stream(api, msgs[:2], tools=TOOLS, max_tokens=200)
    try:
        ok = calls[0]["name"] == "run_shell" and "command" in json.loads(calls[0]["arguments"])
    except Exception:
        ok = False
    check("streaming tool call (delta.tool_calls)", ok, json.dumps(calls)[:160])

    # 7. relay policy: narrow interface
    base = api.rsplit("/v1", 1)[0]
    for method, path in (("GET", "/slots"), ("GET", "/props"), ("POST", "/v1/completions"), ("GET", "/v1/../slots")):
        status, _ = http(base, method, path, {"prompt": "x"} if method == "POST" else None)
        check(f"relay denies {method} {path}", status == 403, f"HTTP {status}")
    status, _ = http(api, "POST", "/chat/completions", {"model": "other-model", "messages": []})
    check("relay rejects foreign model name", status == 400, f"HTTP {status}")

    if a.bench:
        bench(api, a.bench)
    print(f"\n{'ALL PASS' if not failures else 'FAILED: ' + ', '.join(failures)}")
    sys.exit(1 if failures else 0)


def bench(api, n):
    print(f"\n-- bench: {n} tool-call requests (varied tasks, temperature 0.7) --")
    tasks = ["List the files here.", "Show the last 20 lines of build.log.", "Run the unit tests.",
             "Find TODO comments in src/.", "Compile the project with make.", "Show git status.",
             "Count lines in all .c files.", "Print the contents of Makefile.", "Check free disk space.",
             "Search for the function main in the code."]
    ok, secs = 0, []
    for i in range(n):
        msgs = [{"role": "system", "content": SYSTEM}, {"role": "user", "content": tasks[i % len(tasks)]}]
        r = chat(api, msgs, tools=TOOLS, max_tokens=200, temperature=0.7)
        ok += tool_call_ok(r["choices"][0]["message"])
        secs.append(r["_seconds"])
    print(f"tool-call reliability: {ok}/{n} valid run_shell calls, latency avg {sum(secs) / n:.2f}s")
    filler = "\n".join(f"int helper_{i}(int x) {{ return x * {i} + {i % 7}; }}" for i in range(700))
    msgs = [{"role": "user", "content": filler + "\n\nWhich helper returns x*3+3? Answer with its name only."}]
    _, _, ttft, total, _, tm = stream(api, msgs, max_tokens=20)
    print(f"long prompt: {tm.get('prompt_n', '?')} tokens, TTFT {ttft:.2f}s "
          f"(prompt {tm.get('prompt_per_second', 0):.0f} tok/s), total {total:.2f}s")


if __name__ == "__main__":
    main()
