"""Give a request to the Hover built in this checkout, follow its log until it ends, and sum up the run.

usage: python3 bench/planning/run.py ID|"REQUEST" [--minutes 20] [--tag NAME] [--as-is]

Hover works on this screen, with your pointer. The run goes to build/Planning/, which git ignores.
"""

import argparse
import json
import subprocess
import sys
import time
from collections import Counter
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "build/Hover.app"
sys.path.insert(0, str(ROOT / "scripts"))
report = __import__("dev-report")


def quit_hover():
    subprocess.run(["pkill", "-f", f"^{APP}/Contents/MacOS/Hover"])


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("task")
    ap.add_argument("--minutes", type=float, default=20)
    ap.add_argument("--tag", default="run")
    ap.add_argument("--as-is", action="store_true", help="start on the page the browser shows, not in a new tab")
    a = ap.parse_args()
    cases = {c["id"]: c["request"] for c in json.loads((ROOT / "bench/planning/cases.json").read_text())}
    task = cases.get(a.task, a.task)
    run = ROOT / "build/Planning" / f"{datetime.now():%m%d-%H%M%S}-{a.tag}"
    run.mkdir(parents=True)
    quit_hover()
    if not a.as_is:
        # The results of the run before, still open, would do part of this one.
        subprocess.run(["open", "-a", "Google Chrome", "https://www.google.com/"], check=True)
        time.sleep(2)
    time.sleep(1)
    subprocess.run(
        [
            "open",
            "--env",
            f"HOVER_LOG_ROOT={run}",
            "--env",
            f"HOVER_TASK={task}",
            str(APP),
            "--args",
            "-logLevel",
            "debug",
        ],
        check=True,
    )
    report.LIMIT, report.QUIET = a.minutes * 60, 120
    log, events, ok, words = report.follow(run)
    quit_hover()
    if log is None:
        print(words)
        return 1
    branch = subprocess.check_output(["git", "-C", str(ROOT), "branch", "--show-current"], text=True).strip()
    calls = Counter(e.get("name") for e in events if e["type"] == "toolCall")
    facts = f"{branch} · {events[-1]['t']:.0f} s · {sum(e['type'] == 'request' for e in events)} steps · {dict(calls)}"
    (run / "index.html").write_text(report.page(log.parent, task, ok, words, facts, events))
    (run / "steps.txt").write_text("\n".join(filter(None, map(report.line, events))))
    print(f"{'Done' if ok else 'Failed'}: {words}\n{facts}\n{run}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
