#!/usr/bin/env python3
"""Load / latency invariants through the relay (stdlib only); complements smoke_inference.py.

Usage: smoke_inference_load.py [--api URL] [--concurrency N] [--thinking-compare K] [--tiny]
  * single streamed request: TTFT, generation tok/s (from usage, works on vLLM and llama.cpp)
  * N CONCURRENT streamed requests (parallel agents / subagents): all succeed, aggregate tok/s
  * N CONCURRENT tool-call requests: all return a valid run_shell call
  * --thinking-compare K: K agent-style tool-call requests with enable_thinking on vs off
  * --tiny: model "lab-tiny" is routed by the relay to the small CPU model
Exit code != 0 if any invariant fails.
"""
import argparse
import json
import os
import statistics
import sys
import threading
import time
import urllib.error
import urllib.request

MODEL = os.environ.get("LAB_MODEL_NAME", "lab-model")
TOOLS = [{"type": "function", "function": {
    "name": "run_shell", "description": "Run a shell command in the project directory and return its output.",
    "parameters": {"type": "object", "properties": {"command": {"type": "string"}}, "required": ["command"]}}}]
SYSTEM = "You are a coding agent. Use the run_shell tool to inspect the project. Be brief."
failures = []


def check(name, ok, detail=""):
    print(("PASS " if ok else "FAIL ") + name + (f"  [{detail}]" if detail else ""), flush=True)
    if not ok:
        failures.append(name)
    return ok


def post(api, body, timeout=600):
    req = urllib.request.Request(api.rstrip("/") + "/chat/completions", data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"}, method="POST")
    t0 = time.monotonic()
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, json.loads(r.read()), time.monotonic() - t0
    except urllib.error.HTTPError as e:
        return e.code, {"error": e.read()[:300].decode(errors="replace")}, time.monotonic() - t0


def stream(api, messages, max_tokens, **kw):
    """-> dict(ttft, total, completion_tokens, content, reasoning_chars, tool_calls)."""
    body = {"model": kw.pop("model", MODEL), "messages": messages, "max_tokens": max_tokens, "stream": True,
            "stream_options": {"include_usage": True}, **kw}
    req = urllib.request.Request(api.rstrip("/") + "/chat/completions", data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"}, method="POST")
    t0, ttft, content, reasoning, usage, calls = time.monotonic(), None, "", 0, {}, {}
    with urllib.request.urlopen(req, timeout=600) as r:
        for line in r:
            line = line.strip()
            if not line.startswith(b"data:") or line == b"data: [DONE]":
                continue
            ev = json.loads(line[5:])
            usage = ev.get("usage") or usage
            for ch in ev.get("choices", []):
                d = ch.get("delta", {})
                r_txt = d.get("reasoning_content") or d.get("reasoning") or ""
                if (d.get("content") or d.get("tool_calls") or r_txt) and ttft is None:
                    ttft = time.monotonic() - t0
                content += d.get("content") or ""
                reasoning += len(r_txt)
                for tc in d.get("tool_calls") or []:
                    c = calls.setdefault(tc.get("index", 0), {"name": "", "arguments": ""})
                    c["name"] += tc.get("function", {}).get("name") or ""
                    c["arguments"] += tc.get("function", {}).get("arguments") or ""
    total = time.monotonic() - t0
    return {"ttft": ttft if ttft is not None else total, "total": total,
            "completion_tokens": usage.get("completion_tokens", 0), "prompt_tokens": usage.get("prompt_tokens", 0),
            "content": content, "reasoning_chars": reasoning, "tool_calls": list(calls.values())}


def valid_call(calls):
    try:
        return calls[0]["name"] == "run_shell" and json.loads(calls[0]["arguments"])["command"].strip() != ""
    except Exception:
        return False


def parallel(n, fn):
    out, errs = [None] * n, []

    def run(i):
        try:
            out[i] = fn(i)
        except Exception as e:  # noqa: BLE001
            errs.append(f"#{i}: {e.__class__.__name__}: {e}")
    t0 = time.monotonic()
    ths = [threading.Thread(target=run, args=(i,)) for i in range(n)]
    for t in ths:
        t.start()
    for t in ths:
        t.join()
    return out, errs, time.monotonic() - t0


CODE_TASK = "Write a C function that reverses a string in place, then explain it in 3 sentences. Variant {i}."
AGENT_TASKS = ["List the files here.", "Run the unit tests.", "Find TODO comments in src/.",
               "Compile the project with make.", "Count lines in all .c files.", "Show the last 20 lines of build.log.",
               "Search for the function main in the code.", "Print the contents of Makefile."]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--api", default=os.environ.get("LAB_API", "http://127.0.0.1:18080/v1"))
    ap.add_argument("--concurrency", type=int, default=8)
    ap.add_argument("--max-tokens", type=int, default=256)
    ap.add_argument("--thinking-compare", type=int, default=0, metavar="K")
    ap.add_argument("--tiny", action="store_true")
    a = ap.parse_args()
    api, n = a.api, a.concurrency

    # 1. single request: TTFT + decode speed
    s = stream(api, [{"role": "user", "content": CODE_TASK.format(i=0)}], a.max_tokens, temperature=0)
    tps = s["completion_tokens"] / max(s["total"] - s["ttft"], 1e-6)
    check("single stream: TTFT + tok/s", s["completion_tokens"] > 20,
          f"TTFT {s['ttft'] * 1000:.0f} ms, {s['completion_tokens']} tok, {tps:.1f} tok/s decode, total {s['total']:.1f}s")

    # 2. N concurrent streamed generations
    res, errs, wall = parallel(n, lambda i: stream(api, [{"role": "user", "content": CODE_TASK.format(i=i)}],
                                                   a.max_tokens, temperature=0.7))
    ok = [r for r in res if r and r["completion_tokens"] > 20]
    toks = sum(r["completion_tokens"] for r in ok)
    ttfts = sorted(r["ttft"] for r in ok) or [0]
    check(f"{n} concurrent streams all complete", len(ok) == n and not errs,
          f"{len(ok)}/{n} ok, wall {wall:.1f}s, aggregate {toks / wall:.1f} tok/s, "
          f"per-stream {statistics.median(r['completion_tokens'] / max(r['total'] - r['ttft'], 1e-6) for r in ok) if ok else 0:.1f} tok/s median, "
          f"TTFT median {statistics.median(ttfts) * 1000:.0f} ms max {ttfts[-1] * 1000:.0f} ms" + (f", errors {errs[:2]}" if errs else ""))

    # 3. N concurrent tool calls (subagents)
    res, errs, wall = parallel(n, lambda i: stream(
        api, [{"role": "system", "content": SYSTEM}, {"role": "user", "content": AGENT_TASKS[i % len(AGENT_TASKS)]}],
        400, tools=TOOLS, temperature=0.7))
    good = sum(1 for r in res if r and valid_call(r["tool_calls"]))
    check(f"{n} concurrent tool calls valid", good == n,
          f"{good}/{n} valid run_shell calls, wall {wall:.1f}s" + (f", errors {errs[:2]}" if errs else ""))

    # 4. thinking on vs off for agent-style tool calls
    if a.thinking_compare:
        for think in (False, True):
            res, errs, wall = parallel(a.thinking_compare, lambda i: stream(
                api, [{"role": "system", "content": SYSTEM},
                      {"role": "user", "content": AGENT_TASKS[i % len(AGENT_TASKS)]}],
                4096, tools=TOOLS, chat_template_kwargs={"enable_thinking": think}))
            ok = [r for r in res if r]
            good = sum(1 for r in ok if valid_call(r["tool_calls"]))
            print(f"INFO thinking={'on ' if think else 'off'}: {good}/{len(res)} valid tool calls, "
                  f"latency median {statistics.median(r['total'] for r in ok) if ok else 0:.1f}s "
                  f"max {max((r['total'] for r in ok), default=0):.1f}s, completion tokens median "
                  f"{statistics.median(r['completion_tokens'] for r in ok) if ok else 0:.0f}, "
                  f"reasoning chars median {statistics.median(r['reasoning_chars'] for r in ok) if ok else 0:.0f}"
                  + (f", errors {errs[:2]}" if errs else ""), flush=True)

    # 5. relay routes the tiny model by name
    if a.tiny:
        st, body, secs = post(api, {"model": "lab-tiny", "messages": [{"role": "user", "content": "Say hi"}],
                                    "max_tokens": 8, "temperature": 0})
        check("relay routes model lab-tiny -> small CPU model", st == 200 and body.get("model") == "lab-tiny",
              f"HTTP {st}, model={body.get('model')!r}, {secs:.2f}s")

    print(f"\n{'ALL PASS' if not failures else 'FAILED: ' + ', '.join(failures)}")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
