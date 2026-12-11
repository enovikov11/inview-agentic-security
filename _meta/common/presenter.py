#!/usr/bin/env python3
"""Presenter mode: the whole lecture as numbered screens — title, then for each slide its README and each of its
N-*.sh. Keys: → / Enter next, ← back, ↑ ↓ list of screens, q q quit. Nothing else.
A step runs when you reach it going forward; while it runs the keyboard is locked and it cannot be stopped early;
its own time limit (`# timeout:` in the script, enforced by demo.sh, backstopped here) always ends it.
The top line shows screen N/M, the lecture clock against a sandbagged minute plan.
Position, clock and results are saved in $LAB_RUN/presenter.json: after a crash `present.sh` resumes.
Started by _meta/present.sh (enters nix develop first): present.sh [--new] [screen number | slide id like 2-3]
"""
import json
import os
import re
import select
import shutil
import signal
import subprocess
import sys
import termios
import time
import unicodedata

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))

# ---------- terminal styling ----------
TTY = sys.stdout.isatty() and os.environ.get("NO_COLOR") is None
def sgr(code):
    return f"\033[{code}m" if TTY else ""
R, B, DIM, IT, UL = sgr(0), sgr(1), sgr(2), sgr(3), sgr(4)
CYAN, YEL, GRN, MAG, BLUE, RED = sgr(36), sgr(33), sgr(32), sgr(35), sgr(34), sgr(31)
ANSI = re.compile(r"\033\[[0-9;]*m")

def width(s):
    s = ANSI.sub("", s)
    return sum(2 if unicodedata.east_asian_width(c) in "WF" else 0 if unicodedata.combining(c) else 1 for c in s)

def cols():
    return max(40, min(shutil.get_terminal_size((100, 30)).columns, 120))

def clear():
    if TTY:
        print("\033[2J\033[H", end="")

def inline(s):
    """Markdown inline -> ANSI. Spaces inside code spans become NBSP so wrapping keeps them whole."""
    s = re.sub(r"\[(`[^`]+`)\]\([^)]*\)", r"\1", s)   # [`code`](link) -> `code`
    out, i = [], 0
    for m in re.finditer(r"`([^`]+)`", s):
        out.append(_text(s[i:m.start()]))
        out.append(CYAN + m.group(1).replace(" ", " ") + R)
        i = m.end()
    out.append(_text(s[i:]))
    return "".join(out)

def _text(s):
    s = re.sub(r"\[([^\]]+)\]\([^)]*\)", lambda m: UL + m.group(1) + R, s)   # links -> underlined text
    s = re.sub(r"\*\*([^*]+)\*\*", lambda m: B + m.group(1) + R, s)
    return s

def wrap(text, first="", rest=None, w=None):
    """Wrap an ANSI string to the terminal width with a first-line prefix and a hanging prefix."""
    rest = first if rest is None else rest
    w = w or cols()
    lines, cur, empty = [], first, True
    for word in text.split(" "):
        if not word:
            continue
        if not empty and width(cur) + 1 + width(word) > w:
            lines.append(cur); cur, empty = rest, True
        cur += ("" if empty else " ") + word
        empty = False
    lines.append(cur)
    return "\n".join(lines)

# ---------- markdown -> terminal ----------
def render(md, stop_at=None):
    out, table, para, quo, fence = [], [], [], [], False
    def flush():
        if quo:
            out.append(quote(" ".join(quo))); quo.clear()
        if para:
            text = " ".join(para)
            if text.startswith("**Вывод:**"):
                out.append(wrap(inline(text[len("**Вывод:**"):].strip()), f"{B}{GRN}Вывод:{R} ", "       "))
            else:
                out.append(wrap(inline(text)))
            para.clear()
        if table:
            rows = [[c.strip() for c in r.strip().strip("|").split("|")] for r in table]
            head, body = rows[0], [r for r in rows[1:] if not set("".join(r)) <= set("-: ")]
            if head and head[0].lower().startswith("запуск"):
                for r in body:
                    where = f"  {DIM}[{_plain(r[1])}]{R}" if len(r) > 1 and r[1] else ""
                    out.append(f"  {B}{GRN}▶{R} " + inline(r[0]) + where)
                    if len(r) > 2 and r[2]:
                        out.append(wrap(inline(r[2]), "      ", "      "))
            else:
                for r in body:
                    out.append(wrap(f" {DIM}·{R} ".join(inline(c) for c in r if c), "  ", "    "))
            table.clear()
    for line in md.splitlines():
        if stop_at and line.startswith(stop_at):
            break
        s = line.rstrip()
        if s.startswith("```"):
            flush(); fence = not fence; continue
        if fence:
            out.append(f"  {DIM}{s}{R}"); continue
        if s.startswith("|"):
            if para: flush()
            table.append(s); continue
        if table or (quo and not s.startswith(">")): flush()
        if s.startswith("# "):
            flush(); out.append(f"{B}{CYAN}{inline(s[2:])}{R}")
            out.append(f"{CYAN}{chr(0x2501) * min(cols(), width(s[2:]) + 2)}{R}")
        elif s.startswith("## "):
            flush(); out.append(f"{B}{BLUE}{inline(s[3:])}{R}")
        elif s.startswith(">"):
            if para: flush()
            quo.append(s[1:].strip())
        elif re.match(r"^\s*[-*] ", s):
            flush(); out.append(wrap(inline(re.sub(r"^\s*[-*] ", "", s)), "  \u2022 ", "    "))
        elif not s:
            flush(); out.append("")
        else:
            para.append(s.strip())
    flush()
    text = "\n".join(out)
    text = re.sub(r"\n{3,}", "\n\n", text)
    return text.strip("\n")

def quote(md):
    return wrap(IT + YEL + inline(md).replace(R, R + IT + YEL) + R, f"{YEL}\u258c{R} ", f"{YEL}\u258c{R} ")

def _plain(s):
    return ANSI.sub("", inline(s)).replace(" ", " ")


# ---------- the lecture as a flat list of numbered screens ----------
SANDBAG = 0.9   # plan the content sections at 90 % of their minutes: ~6 min of reserve before the Q&A

def load():
    """Screens: title, then per slide its README and each N-*.sh. Plus the minute plan from the root README."""
    root_md = open(os.path.join(REPO, "README.md"), encoding="utf-8").read()
    gist, section_of, minutes, section = {}, {}, {}, ""
    for line in root_md.splitlines():
        cells = [c.strip() for c in line.strip().strip("|").split("|")] if line.startswith("|") else []
        if len(cells) >= 2 and not cells[0] and cells[1].startswith("**"):
            section = cells[1].strip("*")
            m = re.search(r"(\d+) мин", section)
            minutes[section] = int(m.group(1)) if m else 0
        elif len(cells) >= 3 and re.match(r"^\d+-\d+$", cells[0]):
            gist[cells[0]], section_of[cells[0]] = cells[2], section
    total = sum(minutes.values()) or 75
    opening = next((v for k, v in minutes.items() if k.startswith("Открытие")), 3)
    screens = [dict(kind="title", label="Титул и открытие", section="Открытие", md=root_md)]
    for d in sorted((d for d in os.listdir(REPO) if re.match(r"^\d+-\d+-", d) and os.path.isdir(os.path.join(REPO, d))),
                    key=lambda d: tuple(int(x) for x in d.split("-")[:2])):
        path, sid = os.path.join(REPO, d), "-".join(d.split("-")[:2])
        md = open(os.path.join(path, "README.md"), encoding="utf-8").read()
        title = next((l[2:].strip() for l in md.splitlines() if l.startswith("# ")), d)
        idea = next((l[1:].strip() for l in md.splitlines() if l.startswith(">")), "")
        steps = sorted((f for f in os.listdir(path) if re.match(r"^\d+-.*\.sh$", f)),
                       key=lambda f: int(f.split("-")[0]))
        sec = section_of.get(sid, "")
        screens.append(dict(kind="readme", label=f"{title}", section=sec, md=md, path=path, sid=sid))
        for k, f in enumerate(steps):
            row = next((l for l in md.splitlines() if l.startswith("|") and f"./{f}" in l), "")
            cells = [c.strip() for c in row.strip().strip("|").split("|")] if row else []
            head = open(os.path.join(path, f), encoding="utf-8").read(4000)
            m = re.search(r"^# timeout: (\d+)", head, re.M)
            screens.append(dict(kind="step", label=f"./{f}", section=sec, path=path, sid=sid, script=f,
                                title=title, idea=idea, k=k + 1, n=len(steps),
                                expect=cells[2] if len(cells) > 2 else "", limit=int(m.group(1)) if m else 300))
    # minute plan: the title screen is the opening; every section is spread evenly over its screens
    t = 0.0
    screens[0]["plan"] = 0.0
    t = opening
    by_sec = {}
    for s in screens[1:]:
        by_sec.setdefault(s["section"], []).append(s)
    for sec, group in by_sec.items():
        dur = minutes.get(sec, 0) * SANDBAG
        for n, s in enumerate(group):
            s["plan"] = t + dur * n / len(group)
        t += dur
    return screens, total

SCREENS, TOTAL_MIN = load()
N = len(SCREENS)

# ---------- persistent state: position, lecture clock, step results (survives a crash or a restart) ----------
STATE_FILE = os.path.join(os.environ.get("LAB_RUN") or os.path.join(REPO, "_meta", "run"), "presenter.json")
ST = {"pos": 0, "start": None, "results": {}}

def save():
    try:
        os.makedirs(os.path.dirname(STATE_FILE), exist_ok=True)
        tmp = STATE_FILE + ".tmp"
        with open(tmp, "w") as f:
            json.dump(ST, f)
        os.replace(tmp, STATE_FILE)
    except OSError:
        pass   # state is a convenience, never a reason to stop

def restore(fresh):
    if fresh:
        return False
    try:
        st = json.load(open(STATE_FILE))
        if st.get("start") and time.time() - st["start"] > 4 * 3600:   # an old lecture: start over
            return False
        ST.update(st)
        ST["pos"] = max(0, min(int(ST.get("pos", 0)), N - 1))
        return True
    except (OSError, ValueError, TypeError):
        return False

# ---------- drawing ----------
def mmss(sec):
    sec = int(round(sec))
    return f"{'-' if sec < 0 else ''}{abs(sec) // 60}:{abs(sec) % 60:02d}"

def status_line(p):
    s = SCREENS[p]
    where = {"title": "титул", "readme": s.get("sid", ""), "step": f"{s.get('sid', '')} · шаг {s.get('k')}/{s.get('n')}"}[s["kind"]]
    left = f" {p + 1}/{N}  {where} "
    if ST["start"] is None:
        right = f" ⏱ часы пойдут с первого → · {TOTAL_MIN}:00 "
    else:
        el = time.time() - ST["start"]
        d = el - s["plan"] * 60
        col = GRN if d <= 60 else YEL if d <= 180 else RED
        right = f" ⏱ {mmss(el)} / {TOTAL_MIN}:00 · план {mmss(s['plan'] * 60)} {col}{'+' if d >= 0 else ''}{mmss(d)}{R}{sgr(7)} "
    fill = max(1, cols() - width(left) - width(right))
    # progress bar between the two halves
    done = int(fill * (p + 1) / N)
    bar = "█" * done + "░" * (fill - done) if fill > 6 else " " * fill
    return f"{sgr(7)}{left}{DIM}{bar}{R}{sgr(7)}{right}{R}"

HINT = f"{DIM}→ / Enter — дальше   ← — назад   ↑ ↓ — список экранов   q q — выход{R}"

def last_result(p):
    r = ST["results"].get(str(p))
    if not r:
        return f"{DIM}не запускался · чтобы запустить: ← и снова →{R}"
    rc, secs = r
    return result_text(rc, secs, "последний запуск: ")

def result_text(rc, secs, prefix=""):
    if rc == 0:
        return f"{GRN}{B}✓ {prefix}готово за {secs} с{R}"
    if rc == 124:
        return f"{YEL}{B}⏱ {prefix}лимит времени исчерпан ({secs} с): шаг остановлен, процессы прибраны{R}"
    return f"{RED}{B}✗ {prefix}код выхода {rc} за {secs} с{R}"

def draw(p, running=False):
    s = SCREENS[p]
    clear()
    print(status_line(p))
    print()
    try:
        if s["kind"] == "title":
            print(render(s["md"], stop_at="## Программа"))
            print()
            print(f"{B}{BLUE}Программа{R} {DIM}({N} экранов; ↑ ↓ — список){R}")
            last = None
            for q in SCREENS[1:]:
                if q["kind"] != "readme":
                    continue
                if q["section"] != last:
                    last = q["section"]; print(f"  {B}{last}{R}")
                print(f"    {MAG}{q['sid']}{R}  {_plain(q['label']).split('. ', 1)[-1]}")
        elif s["kind"] == "readme":
            if s["section"]:
                print(f"{DIM}{s['section']}{R}\n")
            print(render(s["md"]))
        else:
            print(f"{B}{CYAN}{_plain(s['title'])}{R}")
            if s["idea"]:
                print(quote(s["idea"]))
            if s["expect"]:
                print(wrap(inline(s["expect"]), f"{DIM}ожидаем:{R} ", "         "))
            print(f"{B}{GRN}$ {s['label']}{R}  {DIM}лимит {mmss(s['limit'])}{R}")
            print(f"{DIM}{'─' * cols()}{R}")
            if not running:
                print(last_result(p))
    except Exception as e:   # a broken README must never kill the presenter: show it raw
        print(s.get("md", "") or s.get("label", ""))
        print(f"{RED}(ошибка отрисовки: {e}){R}")
    if not running:
        print("\n" + HINT)
    sys.stdout.flush()

# ---------- running a step: input locked, no early stop, time limit enforced ----------
def run_step(p):
    s = SCREENS[p]
    draw(p, running=True)
    print(f"{DIM}выполняется… клавиши заблокированы до конца шага (не дольше {mmss(s['limit'])}){R}\n", flush=True)
    t0 = time.time()
    env = dict(os.environ, LAB_PAUSE="0")
    try:
        # own session: Ctrl-C in this terminal cannot reach the step; stdin closed: it cannot wait for input
        child = subprocess.Popen(["bash", os.path.join(s["path"], s["script"])], cwd=s["path"], env=env,
                                 stdin=subprocess.DEVNULL, start_new_session=True)
    except OSError as e:
        print(f"{RED}не удалось запустить: {e}{R}")
        rc = 127
    else:
        # the script's own watchdog (demo.sh) stops it at the limit; this is only the backstop
        hard = s["limit"] + 30
        while True:
            try:
                rc = child.wait(timeout=1)
                break
            except subprocess.TimeoutExpired:
                el = time.time() - t0
                if el > hard + 20:
                    _signal_group(child.pid, signal.SIGKILL)
                elif el > hard:
                    _signal_group(child.pid, signal.SIGTERM)
        if rc < 0:
            rc = 124
    secs = int(round(time.time() - t0))
    ST["results"][str(p)] = [rc, secs]
    save()
    flush_input()
    print()
    print(result_text(rc, secs))
    print("\n" + HINT, flush=True)

def _signal_group(pid, sig):
    try:
        os.killpg(pid, sig)
    except OSError:
        pass

# ---------- keyboard ----------
FD = None
OLD_TTY = None

def tty_setup():
    global FD, OLD_TTY
    FD = sys.stdin.fileno()
    OLD_TTY = termios.tcgetattr(FD)
    new = termios.tcgetattr(FD)
    new[3] &= ~(termios.ICANON | termios.ECHO)      # key by key, no echo (also while a step runs)
    termios.tcsetattr(FD, termios.TCSADRAIN, new)
    print("\033[?25l", end="", flush=True)           # hide the cursor

def tty_restore():
    if OLD_TTY is not None:
        try:
            termios.tcsetattr(FD, termios.TCSADRAIN, OLD_TTY)
        except termios.error:
            pass
    print("\033[?25h", end="", flush=True)

def flush_input():
    try:
        termios.tcflush(FD, termios.TCIFLUSH)        # keys pressed while the step ran are dropped
    except (termios.error, TypeError):
        pass

KEYS = {"\x1b[A": "up", "\x1bOA": "up", "\x1b[B": "down", "\x1bOB": "down",
        "\x1b[C": "next", "\x1bOC": "next", "\x1b[D": "prev", "\x1bOD": "prev",
        "\x1b[6~": "next", "\x1b[5~": "prev", "\r": "enter", "\n": "enter", " ": "next",
        "\x7f": "prev", "\x08": "prev", "q": "q", "Q": "q", "й": "q", "Й": "q", "\x1b": "esc"}

def read_key(timeout=None):
    """One logical key, or None on timeout (used to refresh the clock)."""
    r, _, _ = select.select([FD], [], [], timeout)
    if not r:
        return None
    b = os.read(FD, 1)
    if b == b"\x1b":
        while select.select([FD], [], [], 0.03)[0]:
            b += os.read(FD, 1)
            if len(b) >= 4 or b[-1:].isalpha() or b[-1:] == b"~":
                break
    elif b and b[0] >= 0xC0:                        # UTF-8 lead byte (e.g. Cyrillic й)
        need = 1 if b[0] < 0xE0 else 2 if b[0] < 0xF0 else 3
        b += os.read(FD, need)
    return KEYS.get(b.decode("utf-8", "replace"), "other")

# ---------- list of screens ----------
def pick(p):
    """↑ ↓ through all screens, Enter / → to open, Esc / ← / q to stay. Returns the chosen index or None."""
    sel = p
    while True:
        rows = max(5, shutil.get_terminal_size((100, 30)).lines - 4)
        top = max(0, min(sel - rows // 2, N - rows))
        clear()
        print(status_line(p))
        print(f"{B}Экраны{R} {DIM}↑ ↓ — выбор, Enter / → — открыть (шаг запустится), Esc / ← — назад{R}")
        for q in range(top, min(N, top + rows)):
            s = SCREENS[q]
            if s["kind"] == "title":
                text = f"{B}Титул{R}"
            elif s["kind"] == "readme":
                text = f"{B}{_plain(s['label'])}{R}"
            else:
                r = ST["results"].get(str(q))
                mark = "  " if not r else f"{GRN}✓{R} " if r[0] == 0 else f"{YEL}⏱{R} " if r[0] == 124 else f"{RED}✗{R} "
                text = f"    {mark}{s['label']}"
            line = f"{q + 1:3d}  {DIM}{mmss(s['plan'] * 60):>5}{R}  {text}"
            if q == sel:
                line = f"{sgr(7)}{ANSI.sub('', line)}{R}"
            elif q == p:
                line = f"{CYAN}›{R}" + line[1:]
            print(line[:4000])
        sys.stdout.flush()
        k = read_key()
        if k == "up":
            sel = max(0, sel - 1)
        elif k == "down":
            sel = min(N - 1, sel + 1)
        elif k in ("enter", "next"):
            return sel
        elif k in ("esc", "prev", "q"):
            return None

# ---------- main loop ----------
def go(p, forward):
    """Show screen p; a step is run when reached going forward (→, Enter, choice in the list)."""
    ST["pos"] = p
    if forward and ST["start"] is None and p > 0:
        ST["start"] = time.time() - SCREENS[1]["plan"] * 60   # the title screen was the opening
    save()
    if forward and SCREENS[p]["kind"] == "step":
        run_step(p)
    else:
        draw(p)

def main():
    args = [a for a in sys.argv[1:] if a != "--new"]
    resumed = restore("--new" in sys.argv[1:])
    if args:
        a = args[0]
        if a.isdigit() and 1 <= int(a) <= N:
            ST["pos"] = int(a) - 1
        else:
            hit = [q for q, s in enumerate(SCREENS) if s.get("sid") == a and s["kind"] == "readme"]
            if not hit:
                sys.exit(f"нет такого экрана: {a} (номер 1..{N} или слайд вроде 2-3)")
            ST["pos"] = hit[0]
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        sys.exit("present.sh нужен интерактивный терминал")
    for sig in (signal.SIGINT, signal.SIGQUIT, signal.SIGTSTP):
        signal.signal(sig, signal.SIG_IGN)            # Ctrl-C / Ctrl-\ / Ctrl-Z do nothing here
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    signal.signal(signal.SIGHUP, lambda *_: sys.exit(0))
    tty_setup()
    try:
        p = ST["pos"]
        draw(p)
        if resumed:
            print(f"{DIM}(продолжение: экран {p + 1}, часы и результаты сохранены; заново — present.sh --new){R}", flush=True)
        armed_quit = False
        while True:
            k = read_key(timeout=5)
            if k is None:                             # idle: refresh the clock on the top line only
                print(f"\0337\033[H{status_line(p)}\0338", end="", flush=True)
                continue
            if k == "q":
                if armed_quit:
                    break
                armed_quit = True
                print(f"\r{YEL}выйти? q — да, любая другая клавиша — нет{R}\033[K", end="", flush=True)
                continue
            if armed_quit:
                armed_quit = False
                draw(p)
                continue
            try:
                if k in ("next", "enter"):
                    if p + 1 < N:
                        p += 1; go(p, forward=True)
                elif k == "prev":
                    if p > 0:
                        p -= 1; go(p, forward=False)
                elif k in ("up", "down"):
                    q = pick(p)
                    if q is None:
                        draw(p)
                    else:
                        p = q; go(p, forward=True)
            except Exception as e:                    # never die mid-lecture: log, redraw, carry on
                with open(STATE_FILE + ".err", "a") as f:
                    f.write(f"{time.ctime()} screen {p + 1}: {e!r}\n")
                draw(p)
                print(f"{RED}внутренняя ошибка презентера записана в {STATE_FILE}.err{R}")
    finally:
        tty_restore()
        print()

if __name__ == "__main__":
    if os.environ.get("PRESENTER_RENDER"):            # non-interactive preview of one screen (number), for tests
        ST["start"] = None
        draw(int(os.environ["PRESENTER_RENDER"]) - 1)
    else:
        main()
