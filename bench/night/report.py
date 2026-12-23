"""Morning report of the night bench: success and speed per task, and what the failures have in common."""

import collections
import json
import statistics
import sys
from pathlib import Path

OUT = Path(__file__).resolve().parent / "out"
rows = [json.loads(l) for l in open(OUT / "results.jsonl")]
since = sys.argv[sys.argv.index("--since") + 1] if "--since" in sys.argv else None
if since:
    rows = [r for r in rows if r["start"][11:16] >= since and r["start"][:10] == rows[-1]["start"][:10]]
by = collections.defaultdict(list)
for r in rows:
    by[r["task"]].append(r)


def med(xs):
    return int(statistics.median(xs)) if xs else 0


def p90(xs):
    return int(sorted(xs)[int(len(xs) * 0.9)]) if xs else 0


dec = [d for r in rows for d in r["decision_ms"]]
step = [d for r in rows for d in r["step_ms"]]
ok = sum(r["success"] for r in rows)
lines = [
    f"# Night bench — {rows[0]['start'][:16]} to {rows[-1]['start'][:16]}",
    "",
    f"{len(rows)} runs · {ok} succeeded ({ok * 100 // max(1, len(rows))} %) · model {rows[0]['model']} · "
    f"decision median {med(dec)} ms (p90 {p90(dec)}) · step median {med(step)} ms (p90 {p90(step)}) · {len(dec)} model calls",
    "",
    "| Task | Runs | Success | Steps (median) | Decision ms (median) | Step ms (median) | Signals |",
    "|---|---|---|---|---|---|---|",
]
for task in sorted(by):
    rs = by[task]
    s = sum(r["success"] for r in rs)
    signals = collections.Counter(n for r in rs for n in r["notes"])
    errs = collections.Counter((r["error"] or "").split(":")[0] for r in rs if r["error"])
    sig = ", ".join(f"{k} ×{v}" for k, v in (signals + errs).most_common(4))
    lines.append(
        f"| {task} | {len(rs)} | {s}/{len(rs)} | {med([r['steps'] for r in rs])} | "
        f"{med([d for r in rs for d in r['decision_ms']])} | {med([d for r in rs for d in r['step_ms']])} | {sig} |"
    )
lines += ["", "## Failures, by task", ""]
for task in sorted(by):
    fails = [r for r in by[task] if not r["success"]]
    if not fails:
        continue
    lines.append(f"### {task} ({len(fails)} of {len(by[task])})")
    for r in fails[:4]:
        acts = " → ".join(f"{a['name']}({(a.get('element') or '')[:30]})" for a in r["actions"][-6:])
        lines.append(
            f"- run {r['run']}: {r['error'] or 'not done'} · detail {str(r['detail'])[:140]} · last actions: {acts}"
            + (f" · answer: {r['answer'][:100]}" if r.get("answer") else "")
        )
    lines.append("")
(OUT / "report.md").write_text("\n".join(lines))
print("\n".join(lines[:40]))
