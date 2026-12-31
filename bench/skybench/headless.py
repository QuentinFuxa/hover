"""Hover on SkyBench, without a screen. The decisions come from Hover's own code (the bridge of bench/general: its prompt,
tools, reasoning, OCR and memory); headless Chrome carries them out; SkyBench's runner keeps the clock and the grade.

usage: headless.py --model holo4-27b [--europe | --url http://127.0.0.1:8080/v1] [--seeds 2,4,5] [--no-thinking] [--out DIR]
"""

import argparse
import base64
import io
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
BRIDGE = ROOT / ".build/swiftc/debug/GeneralBench"
W, H = 1280, 800
KEYS = {
    "return": "Enter",
    "enter": "Enter",
    "space": "Space",
    "escape": "Escape",
    "esc": "Escape",
    "tab": "Tab",
    "backspace": "Backspace",
    "delete": "Delete",
    "up": "ArrowUp",
    "down": "ArrowDown",
    "left": "ArrowLeft",
    "right": "ArrowRight",
    "home": "Home",
    "end": "End",
    "pageup": "PageUp",
    "pagedown": "PageDown",
    "cmd": "Meta",
    "command": "Meta",
    "ctrl": "Control",
    "control": "Control",
    "alt": "Alt",
    "option": "Alt",
    "shift": "Shift",
}
# Headless Chrome does not draw the menu of a <select>: its options open over the page instead, whole on the screen as on a Mac.
# A click on an option or Return picks it; the arrows only move in the menu.
MENUS = """(() => {
  let room = null, from = 0;
  const open = s => {
    if (room) return;
    const b = s.getBoundingClientRect();
    from = scrollY;
    room = document.createElement('div');
    room.style.height = b.height + 'px';
    s.after(room);
    s.size = Math.max(2, Math.min(12, s.options.length));
    Object.assign(s.style, { position: 'fixed', zIndex: 9999, left: b.left + 'px', width: b.width + 'px', height: 'auto' });
    s.style.top = Math.max(0, Math.min(b.top, innerHeight - s.offsetHeight - 8)) + 'px';
  };
  const close = s => { if (!room) return; room.remove(); room = null; s.size = 1; s.removeAttribute('style'); scrollTo(0, from); };
  const on = (kind, act) => document.addEventListener(kind, e => {
    const s = e.target.closest?.('select');
    if (s && !s.multiple) act(s, e);
  }, true);
  on('focusin', open);
  on('focusout', close);
  on('click', (s, e) => { if (e.target.tagName === 'OPTION') s.blur(); });
  on('keydown', (s, e) => { if (['Enter', 'Escape'].includes(e.key)) s.blur(); });
})()"""
# What the app reads of the field in focus, through macOS.
FIELD = """() => { const e = document.activeElement, kind = e?.type;
  const text = e?.tagName === 'TEXTAREA' || (e?.tagName === 'INPUT' && ['text', 'search', 'email', 'tel', 'url', 'number'].includes(kind));
  const label = e?.labels?.[0]?.cloneNode(true);
  label?.querySelector('input, textarea')?.remove();  // the name of the field, not its text
  return { text, kind, one: e?.tagName === 'INPUT', protected: kind === 'password' || !!e?.disabled || !!e?.readOnly, value: e?.value ?? '',
    label: label?.textContent?.trim() || e?.getAttribute?.('aria-label') || e?.placeholder || '' }; }"""


class Hover:
    """The bridge: one JSON line in, one decision out."""

    def __init__(self, model, url, europe):
        # A server left in the environment would answer in the place of H's, under its name.
        servers = ("HOLO_BENCH_OWN_SERVER", "HOLO_BASE_URL", "HOLO_ENDPOINTS")
        env = {k: v for k, v in os.environ.items() if k not in servers}
        env |= {"HOLO_BENCH_MODEL": model, "HOLO_CREDENTIALS_DIR": str(ROOT)}
        if url:
            env |= {"HOLO_BENCH_OWN_SERVER": "1", "HOLO_BASE_URL": url}
        self.process = subprocess.Popen(
            [BRIDGE, *(["-server", "europe"] if europe else [])],
            cwd=ROOT,
            env=env,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            text=True,
        )

    def ask(self, **line):
        self.process.stdin.write(json.dumps(line) + "\n")
        self.process.stdin.flush()
        reply = json.loads(self.process.stdout.readline() or '{"error": "the bridge stopped"}')
        if "error" in reply:
            raise RuntimeError(reply["error"])
        return reply

    def close(self):
        self.process.stdin.close()
        self.process.wait(10)


def press(page, keys):
    page.keyboard.press("+".join(KEYS.get(k.strip().lower(), k.strip()) for k in str(keys).split("+")))


def write(page, hover, a, pointed):
    field, text = page.evaluate(FIELD), str(a.get("text", ""))
    if not field["text"] and field["kind"] in ("date", "time", "month"):  # its parts take the keys one by one
        page.keyboard.type(text)
        return "OK"
    mode = (
        "append" if a.get("mode") == "append" else "replace" if field["one"] or a.get("mode") == "replace" else "insert"
    )
    probe = {
        "text": text,
        "mode": mode,
        "label": field["label"],
        "description": a.get("element", ""),
        "pointed": pointed,
    }
    allowed = hover.ask(probe={**probe, "editable": field["text"], "protected": field["protected"]})
    if not allowed["allowed"]:
        return allowed["note"]
    if mode == "replace":
        page.evaluate("() => document.activeElement.select()")
    elif mode == "append":
        page.keyboard.press("End")
    page.keyboard.type(text)
    result = hover.ask(probe={**probe, "before": field["value"], "after": page.evaluate(FIELD)["value"], "same": True})
    if a.get("submit") and result["allowed"]:
        page.keyboard.press("Enter")
    return result["note"]


def act(page, hover, name, a):
    def at(x="x", y="y"):
        return min(W - 1, a[x] * W / 1000), min(H - 1, a[y] * H / 1000)

    pointed = a.get("x") is not None and a.get("y") is not None
    if name in ("click", "double_click", "right_click"):
        held = KEYS.get(a.get("hold", ""))
        if held:
            page.keyboard.down(held)
        page.mouse.click(
            *at(), click_count=2 if name == "double_click" else 1, button="right" if name == "right_click" else "left"
        )
        if held:
            page.keyboard.up(held)
    elif name == "write":
        if pointed:
            page.mouse.click(*at())
        return write(page, hover, a, pointed)
    elif name == "hotkey":
        press(page, a["keys"])
    elif name == "press_keys":
        for key in a["keys"][:12]:
            press(page, key)
    elif name in ("scroll", "scroll_to_end", "center"):
        page.mouse.move(*(at() if pointed else (W / 2, H / 2)))
        far = 20_000 if name == "scroll_to_end" else min(int(a.get("amount") or 5) * 100, int(0.8 * H))
        if name == "center":
            far = (a["y"] - 500) * H / 1000
        far = -far if a.get("direction") in ("up", "left") else far
        page.mouse.wheel(*((far, 0) if a.get("direction") in ("left", "right") else (0, far)))
    elif name == "drag_and_drop":
        page.mouse.move(*at("x1", "y1"))
        page.mouse.down()
        page.mouse.move(*at("x2", "y2"), steps=10)
        page.mouse.up()
    elif name == "mark_screen":
        pass  # for the eyes of a user
    elif name in ("move_to", "point_at"):
        page.mouse.move(*at())
    elif name == "wait":
        page.wait_for_timeout(min(5000, 1000 * float(a.get("seconds") or 1)))
    else:
        return f"{name} is not available on this page"
    return "OK"


def settled(page, limit=1.2):
    """The screen once it no longer moves."""
    last, end = page.screenshot(type="jpeg", quality=85), time.monotonic() + limit
    while time.monotonic() < end:
        page.wait_for_timeout(80)
        now = page.screenshot(type="jpeg", quality=85)
        a, b = (Image.open(io.BytesIO(shot)).convert("L").resize((160, 100)) for shot in (last, now))
        last = now
        if ImageChops.difference(a, b).getextrema()[1] < 12:
            break
    return last


def over(page):
    """SkyBench covers the page once the draft is saved or the time is up."""
    return page.evaluate("() => document.documentElement.innerText.includes('Run finished')")


def task(page, hover, prompt, thinking, turns):
    """One request, up to its answer, its last step or the end of the run. Returns its rounds."""
    page.wait_for_function("() => !document.body.inert")
    rounds, outputs, request = [], [], prompt
    while len(rounds) < turns and not over(page):
        shot = settled(page)
        title = page.title()
        line = {"image": base64.b64encode(shot).decode(), "title": title, "outputs": outputs, "turns": turns}
        line |= {"context": f"Frontmost app: Google Chrome (window: {title})", "thinking": thinking}
        line |= {"evidence": True, "checks": True}
        start = time.monotonic()
        decision = hover.ask(**line, **({"request": request} if request else {}))
        request, outputs = None, []
        rounds.append({**decision, "outputs": outputs, "wallMs": round((time.monotonic() - start) * 1000)})
        if not decision["actions"]:
            rounds[-1]["error"] = "no action"
            break
        for action in decision["actions"]:
            if action["name"] == "answer" and (action.get("unverified") or not action.get("invalid")):
                return rounds
            try:
                outputs.append(action.get("invalid") or act(page, hover, action["name"], action["args"]))
            except Exception as error:
                outputs.append(f"Not done: {str(error)[:120]}")
    return rounds


def version():
    """Of the code that runs: read once for all the seeds, and marked when it has changes that are not committed."""
    sources = [ROOT / "bench/general/main.swift", *(ROOT / "Sources/DiveKit").rglob("*.swift")]
    if not BRIDGE.exists() or BRIDGE.stat().st_mtime < max(s.stat().st_mtime for s in sources):
        sys.exit("The bridge is missing or older than the code: bench/general/live.sh --build-only")
    script = (ROOT / "scripts/build.sh").read_text()
    describe = ["git", "describe", "--always", "--dirty", "--exclude=*"]
    commit = subprocess.run(describe, cwd=ROOT, capture_output=True, text=True, check=True).stdout
    return re.search(r"CFBundleShortVersionString</key><string>([\d.]+)", script)[1] + "+" + commit.strip()


def attempt(seed, opts):
    info = json.loads((opts.skybench / "challenges" / opts.challenge / "challenge.json").read_text())
    limit = opts.limit or info["limit_seconds"]
    where = ["--where", "offline", "--billing", "local"] if opts.url else ["--where", "cloud", "--billing", "api"]
    command = [sys.executable, "-u", "skybench.py", "run", "--no-open", "--challenge", opts.challenge, "--seed", seed]
    command += ["--agent", "hover-headless", "--agent-version", opts.version, "--model", opts.model, *where]
    # SkyBench starts the clock when the page is open. The agent is this script, so its command waits for the end of the task.
    # {steps} is the step limit of the challenge, which `task` keeps to: SkyBench notes in the result that it was given.
    stop = opts.out / f".stop-{seed}-{os.getpid()}"
    wait = f"sh -c 'until [ -e \"{stop.resolve()}\" ]; do sleep 0.2; done; exit 1' hover {{steps}}"
    command += ["--helped", "0", "--limit", str(limit), "--out", str(opts.out.resolve()), "--cmd", wait]
    runner = subprocess.Popen(command, cwd=opts.skybench, stdout=subprocess.PIPE, text=True)
    url = next(m[1] for line in runner.stdout if (m := re.search(r"Page: (\S+)", line)))
    hover, rounds, error = Hover(opts.model, opts.url, opts.europe), [], ""
    with sync_playwright() as pw:
        browser = pw.chromium.launch(channel="chrome", headless=True)
        page = browser.new_page(viewport={"width": W, "height": H}, locale="en-US")
        page.add_init_script(MENUS)
        page.goto(url)
        try:
            rounds = task(page, hover, info["prompt"], opts.thinking, info["max_steps"])
        except Exception as failure:
            error = str(failure)[:200]
        page.wait_for_timeout(1500)
        page.screenshot(path=opts.out / f"end-{seed}.jpg", type="jpeg")
        browser.close()
    hover.close()
    stop.touch()
    text = runner.communicate()[0]
    stop.unlink()
    trace = {
        "model": opts.model,
        "seed": seed,
        "thinking": opts.thinking,
        "error": error,
        "rounds": rounds,
        "graded": text,
    }
    (opts.out / f"trace-{seed}.json").write_text(json.dumps(trace, indent=1))
    verdict = re.search(r"(PASS|FAIL) .*", text)
    times = sorted(r["ms"] for r in rounds) or [0]
    wrong = ", ".join(re.findall(r"wrong (\w+)", text)) or "none"
    print(
        f"seed {seed}: {verdict[0] if verdict else text} · {len(rounds)} steps, median {times[len(times) // 2]} ms · wrong: {wrong} {error}"
    )


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", required=True)
    ap.add_argument("--url", help="an OpenAI-compatible server; the H Models API without it")
    ap.add_argument("--europe", action="store_true", help="H's server in Europe instead of the one in the US")
    ap.add_argument("--seeds", default="2,4,5")
    ap.add_argument("--challenge", default="job-application")
    ap.add_argument("--no-thinking", dest="thinking", action="store_false")
    ap.add_argument("--limit", type=int, help="seconds, for practice only")
    ap.add_argument("--out", type=Path, default=HERE / "out")
    ap.add_argument("--skybench", type=Path, default=os.environ.get("SKYBENCH"), help="a checkout of SkyBench")
    options = ap.parse_args()
    if not options.skybench:
        ap.error("--skybench or SKYBENCH: the path of a checkout of https://github.com/0xtigerclaw/skybench")
    options.out.mkdir(parents=True, exist_ok=True)
    options.version = version()
    for number in options.seeds.split(","):
        attempt(number, options)
        sys.stdout.flush()
