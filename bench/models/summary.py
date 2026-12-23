"""Tables from bench/models/run.sh: python3 bench/models/summary.py <label>"""

import json
import re
import statistics as st
import sys
from pathlib import Path

label = sys.argv[1]
root = Path(__file__).resolve().parents[1]
out = root / "models/results" / label


def q(v, p):
    return st.quantiles(v, n=10)[-1] if len(v) > 9 else max(v)


print(f"# Model benchmark · {label}\n\n## One decision (dark-mode screen, 6 runs) and clicks (30 targets)\n")
print(
    "| Model | First action, 1st run | First action, median | Clicks on target | Click decision, median |\n|---|---|---|---|---|"
)
for f in sorted(out.glob("first-*.txt")):
    m = f.stem[6:]
    t = f.read_text()
    g = (out / f"ground-{m}.txt").read_text() if (out / f"ground-{m}.txt").exists() else ""
    r1 = re.search(r"run 1: .*?first action\s+(\d+) ms", t)
    med = re.search(r"median: first action (\d+) ms", t)
    hits = re.search(r"HITS (\d+)/(\d+) \(\d+%\) · median (\d+) ms", g)
    print(
        f"| `{m}` | {int(r1.group(1)) / 1000:.2f} s | {int(med.group(1)) / 1000:.2f} s | {hits.group(1)}/{hits.group(2)} | {int(hits.group(3)) / 1000:.2f} s |"
        if r1 and med and hits
        else f"| `{m}` | ? | ? | ? | ? |"
    )
rows = [json.loads(l) for l in open(root / "night/out/results.jsonl")]
by = {}
for r in rows:
    if r.get("tag", "").startswith(label + ":"):
        by.setdefault(r["tag"].split(":", 1)[1], []).append(r)
print("\n## The 20-task battery (x2) and the reaction grid (60 s)\n")
print(
    "| Configuration | Tasks done | Decision p50 / p90 | Calls | Model time per task done (p50) | Grid: clicks/min, avg reaction |\n|---|---|---|---|---|---|"
)
for name, rs in sorted(
    by.items(), key=lambda kv: -sum(r["success"] for r in kv[1] if not r["task"].startswith("grid"))
):
    tasks = [r for r in rs if not r["task"].startswith("grid")]
    grid = [r for r in rs if r["task"].startswith("grid")]
    ms = [m for r in tasks for m in r.get("decision_ms", [])]
    wall = [sum(r.get("decision_ms", [])) for r in tasks if r["success"]]
    gr = ", ".join(
        f"{(r.get('detail') or {}).get('rate', '?')}/min {(r.get('detail') or {}).get('avg', '?')} ms" for r in grid
    )
    print(
        f"| {name} | {sum(r['success'] for r in tasks)}/{len(tasks)} | {st.median(ms) / 1000:.2f} / {q(ms, 0.9) / 1000:.2f} s | {len(ms)} | "
        f"{(st.median(wall) / 1000 if wall else 0):.1f} s | {gr or '—'} |"
    )
