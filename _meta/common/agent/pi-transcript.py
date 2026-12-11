#!/usr/bin/env python3
"""Turn pi's `--mode json` event stream (stdin, JSONL) into a short readable transcript (stdout).

Shows assistant text, every tool call with its arguments and the head of its result, and a final
summary line:  PI_SUMMARY tool_calls=N tool_errors=E turns=T stop=<reason> in_tokens=I out_tokens=O
Non-JSON lines are echoed as-is. Standard library only.
"""
import json
import sys

MAX_LINES = 12        # lines of each tool result to show
MAX_CHARS = 1500


def clip(text, lines=MAX_LINES, chars=MAX_CHARS):
    text = text[:chars]
    parts = text.splitlines()
    more = len(parts) - lines
    out = "\n".join("      " + p for p in parts[:lines])
    if more > 0:
        out += f"\n      ... ({more} more lines)"
    return out


def text_of(content):
    if isinstance(content, str):
        return content
    return "".join(c.get("text", "") for c in content or [] if c.get("type") == "text")


def fmt_args(name, args):
    if name == "bash":
        return args.get("command", "")
    if name in ("read", "write", "edit"):
        path = args.get("path") or args.get("file_path") or ""
        extra = ""
        if name == "write":
            extra = f" ({len(args.get('content', ''))} bytes)"
        if name == "edit":
            edits = args.get("edits") or [args]
            extra = f" ({len(edits)} edit(s))"
            for e in edits[:3]:
                old = (e.get("oldText") or e.get("old_string") or "").strip().splitlines()[:2]
                new = (e.get("newText") or e.get("new_string") or "").strip().splitlines()[:2]
                extra += "\n      - " + " | ".join(old) + "\n      + " + " | ".join(new)
        return path + extra
    return json.dumps(args, ensure_ascii=False)[:300]


def main():
    calls = errors = turns = 0
    stop = "?"
    tin = tout = 0
    for raw in sys.stdin:
        raw = raw.rstrip("\r\n")
        if not raw:
            continue
        try:
            ev = json.loads(raw)
        except ValueError:
            print(raw, flush=True)
            continue
        t = ev.get("type")
        if t == "session":
            print(f"[pi] session cwd={ev.get('cwd')}", flush=True)
        elif t == "turn_start":
            turns += 1
        elif t == "tool_execution_start":
            calls += 1
            name = ev.get("toolName")
            print(f">>> tool#{calls} {name}: {fmt_args(name, ev.get('args') or {})}", flush=True)
        elif t == "tool_execution_end":
            res = ev.get("result") or {}
            err = bool(ev.get("isError"))
            errors += err
            dur = ev.get("durationMs")
            dur = f" {dur:.0f}ms" if isinstance(dur, (int, float)) else ""
            print(f"<<< {'ERROR' if err else 'ok'}{dur}", flush=True)
            body = text_of(res.get("content"))
            if body.strip():
                print(clip(body), flush=True)
        elif t == "message_end":
            m = ev.get("message") or {}
            if m.get("role") != "assistant":
                continue
            u = m.get("usage") or {}
            tin += u.get("input", 0) or 0
            tout += u.get("output", 0) or 0
            stop = m.get("stopReason", stop)
            for c in m.get("content") or []:
                if c.get("type") == "text" and c.get("text", "").strip():
                    print("[assistant] " + c["text"].strip(), flush=True)
                elif c.get("type") == "thinking" and c.get("thinking", "").strip():
                    print("[thinking] " + c["thinking"].strip()[:400].replace("\n", " "), flush=True)
            if m.get("errorMessage"):
                print(f"[error] {m['errorMessage']}", flush=True)
    print(f"PI_SUMMARY tool_calls={calls} tool_errors={errors} turns={turns} stop={stop} "
          f"in_tokens={tin} out_tokens={tout}", flush=True)


if __name__ == "__main__":
    main()
