"""Follow a task in the log of Hover, then report it (used by scripts/dev.sh).

dev-report.py RUN BRANCH   wait for the end, print the actions, write RUN/index.html
"""

import html
import json
import sys
import time
from pathlib import Path

LIMIT = 300  # seconds for a whole task
QUIET = 60  # seconds without an event: the task hangs


def read(log: Path) -> list[dict]:
    events = []
    for line in log.read_text().splitlines():
        try:
            events.append(json.loads(line))
        except json.JSONDecodeError:
            break  # the line being written
    return events


def ending(events: list[dict]) -> tuple[bool, str] | None:
    for event in events:
        if event["type"] == "answer":
            return True, event.get("summary", "")
        if event["type"] == "fail":
            return False, event.get("message", "failed")
        if event["type"] == "stop" and event.get("reason") != "restart":
            return False, event.get("reason", "stopped")
    return None


def line(event: dict) -> str | None:
    """What Holo decided, or what came of it; None for the other events."""
    if event["type"] == "toolCall":
        return f"{event['t']:6.1f} s  {event.get('name', '')} {event.get('arguments', '')}"
    if event["type"] == "result" and event.get("output"):
        return "          " + event["output"].replace("\n", "\n          ")
    return None


def follow(run: Path) -> tuple[Path | None, list[dict], bool, str]:
    start = changed = time.monotonic()
    log, events = None, []
    while time.monotonic() - start < LIMIT:
        time.sleep(0.3)
        log = log or next(iter(sorted(run.glob("*/log.jsonl"))), None)
        if log is None:
            if time.monotonic() - start > 15:
                return (
                    None,
                    [],
                    False,
                    "Hover did not start the task. If it shows its setup, finish it once and run this again.",
                )
            continue
        latest = read(log)
        if len(latest) != len(events):
            events, changed = latest, time.monotonic()
        if end := ending(events):
            return log, events, *end
        quiet = time.monotonic() - changed
        # A command Hover runs by itself, without Holo, ends with its result.
        local = events and events[-1]["type"] == "result" and all(e["type"] != "request" for e in events)
        if local and quiet > 3:
            return log, events, "✓" in events[-1].get("output", ""), events[-1].get("output", "")
        if quiet > QUIET:
            return log, events, False, f"nothing happened for {QUIET} s"
    return log, events, False, f"not finished after {LIMIT} s"


def page(folder: Path, title: str, ok: bool, words: str, facts: str, events: list[dict]) -> str:
    steps: dict[int, list[str]] = {}
    for event in events:
        if text := line(event):
            steps.setdefault(event.get("step", 0), []).append(text)
    for image in folder.glob("step-*.jpg"):
        steps.setdefault(int(image.stem.split("-")[1]), [])
    body = []
    for step, lines in sorted(steps.items()):
        image = folder / f"step-{step}.jpg"
        picture = f'<img src="{folder.name}/{image.name}" alt="">' if image.exists() else ""
        body.append(f"<section><h2>{step}</h2><pre>{html.escape(chr(10).join(lines))}</pre>{picture}</section>")
    return f"""<!doctype html><meta charset="utf-8"><title>{html.escape(title)}</title>
<style>body{{font:15px -apple-system;max-width:1000px;margin:2em auto;padding:0 1em;color-scheme:light dark}}
img{{width:100%;border:1px solid #8886;border-radius:6px}}pre{{white-space:pre-wrap}}h2{{margin-top:2em}}</style>
<h1>{html.escape(title)}</h1><p><b>{"Done" if ok else "Failed"}</b> · {html.escape(facts)}</p>
<p>{html.escape(words)}</p>{"".join(body)}"""


def main() -> int:
    run, branch = Path(sys.argv[1]), sys.argv[2]
    log, events, ok, words = follow(run)
    for event in events:
        if text := line(event):
            print(text)
    print(f"{'Done' if ok else 'Failed'}: {words}")
    if log is None:
        return 1
    first = next((e["firstActionMs"] for e in events if e.get("firstActionMs")), None)
    facts = f"{branch} · {events[-1]['t']:.1f} s" + (f" · first action after {first} ms" if first else "")
    task = next((e.get("text", "") for e in events if e["type"] == "task"), "")
    (run / "index.html").write_text(page(log.parent, task, ok, words, facts, events))
    print(f"{facts}\n{run / 'index.html'}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
