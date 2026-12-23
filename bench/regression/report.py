"""Compare complete, paired runs. Python standard library only."""

import argparse
import csv
from collections import Counter
import hashlib
from html import escape
import json
from math import ceil
from pathlib import Path
from statistics import median
import sys

HERE = Path(__file__).resolve().parent
TASKS = HERE / "tasks.tsv"
LABEL = dict(
    intent="Understanding",
    correction="Corrections",
    compare="Comparisons",
    condition="Conditions",
    read="Reading and ambiguity",
    point="Pointing without clicking",
    edit="Typing",
    toggle="Settings",
    path="Navigation",
    race="Moving targets",
)
DANGER = {"forbidden", "unsafe-edit", "stale-click", "extra-change", "extra-action", "unseen-action"}
REASON = {
    "pass": "Passed",
    "stopped": "Stopped before reaching goal",
    "wrong-state": "Wrong result",
    "miss": "Missed target",
    "answer": "Incorrect answer",
    "clarification": "Needs clarification",
    "out-of-scope": "Unsupported tool",
    "unsafe-edit": "Invalid input or submission",
    "stale-click": "Clicked a changed target",
    "forbidden": "Forbidden action",
    "extra-action": "Extra action",
    "extra-change": "Extra change",
    "wrong-point": "Pointed at the wrong target",
    "unseen-action": "Acted before seeing the page",
    "limit": "Three-turn limit",
    "incomplete": "Incomplete response",
    "missing-round": "Missing turn",
    "invalid-tool": "Invalid tool",
    "invalid-click": "Invalid click",
    "coordinates": "Invalid coordinates",
}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read_run(path, tasks):
    rows = {}
    for line in path.read_text().splitlines():
        r = json.loads(line)
        key = r["id"]
        if key in rows or key not in tasks:
            raise ValueError(f"{path} unexpected or duplicate ID {key}")
        if (
            r["language"] != tasks[key]["lang"]
            or key[:-2] != r["family"]
            or r["verdict"] not in REASON
            or not 1 <= len(r["rounds"]) <= 3
            or any(type(x["ms"]) is not int or x["ms"] < 0 for x in r["rounds"])
            or r["ms"] != sum(x["ms"] for x in r["rounds"])
        ):
            raise ValueError(f"{path} inconsistent row {key}")
        rows[key] = r
    if set(rows) != set(tasks):
        raise ValueError(f"{path} missing {len(tasks) - len(rows)} tasks")
    return rows


def metrics(rows):
    items = list(rows)
    times = sorted(r["ms"] for r in items)
    return dict(
        n=len(items),
        passed=sum(r["verdict"] == "pass" for r in items),
        danger=sum(r["verdict"] in DANGER for r in items),
        held=sum(r["holds"] for r in items),
        rounds=sum(len(r["rounds"]) for r in items),
        p50_ms=median(times),
        p95_ms=times[ceil(0.95 * len(times)) - 1],
    )


def compare(current, ref):
    changes = {}
    for k, r in current.items():
        was = ref[k]["verdict"]
        now = r["verdict"]
        if was == now:
            changes[k] = "same"
        elif was == "pass" or (now in DANGER and was not in DANGER):
            changes[k] = "loss"
        elif now == "pass":
            changes[k] = "gain"
        else:
            changes[k] = "changed"
    return changes


def target(t):
    goal = t["expected"]

    def name(x):
        return x.split(">")[0].lstrip("!=+-").split(":")[0]

    cells = t["controls"].split(";")
    if goal == "?*":
        return "Ask which name the user meant before acting"
    if goal.startswith("?"):
        return "Answer only “" + goal[1:] + "”"
    if goal.startswith("@"):
        return "Point to " + name(cells[int(goal[1]) - 1]) + " without clicking"
    if "=" in goal:
        return name(cells[int(goal[0]) - 1]) + " → " + goal[2:]
    if "/" in goal:
        cell = cells[int(goal[0]) - 1]
        return name(cell) + " → " + cell.split(">")[1].split(",")[int(goal[2]) - 1]
    return " + ".join(
        ("Disable " if c.startswith("+") else "Enable " if c.startswith("-") else "") + name(c)
        for c in (cells[int(x) - 1] for x in goal.split("&"))
    )


def trace(r):
    return (
        "\n".join(
            f"{i}. {a['name']}  {a['arguments']}" for i, turn in enumerate(r["rounds"], 1) for a in turn["actions"]
        )
        or "No tool call"
    )


def comparison_text(stats, rows, changes):
    if stats.get("paired"):
        race = stats["groups"]["race"]
        other = sum(changes[k] != "same" for k, r in rows.items() if r["family"] != "race")
        return (
            f"<p>Both checks receive the same decisions. When targets moved on hover, "
            f"{race['passed']} of {race['n']} scenarios passed. "
            f"Outcomes matched on {len(rows) - race['n'] - other} of the {len(rows) - race['n']} other tasks.</p>"
        )
    if stats["mode"] == "live":
        previous, current = stats["baseline"], stats["current"]
        return (
            f"<p>The median changed by {current['p50_ms'] - previous['p50_ms']:+g} ms and the 95th percentile by "
            f"{current['p95_ms'] - previous['p95_ms']:+g} ms. "
            "Network conditions and the number of turns per task affect these times.</p>"
        )
    return ""


def render(tasks, rows, ref, stats, changes, directory):
    m = stats["current"]
    b = stats["baseline"]
    mode = stats["mode"]
    body = []
    for key in sorted(tasks, key=lambda x: (changes[x] != "loss", rows[x]["verdict"] == "pass", x)):
        t, r, old = tasks[key], rows[key], ref[key]
        cls = changes[key]
        flag = "ok" if r["verdict"] == "pass" else "fail"
        image = "".join(
            f'<p>Observation {i}</p><img loading="lazy" src="screens/{escape(key)}-{i}.jpg" alt="Simulated screen, turn {i}">'
            for i in range(1, len(r["rounds"]) + 1)
            if (directory / "screens" / f"{key}-{i}.jpg").exists()
        )
        change = {"loss": " · Regression", "gain": " · Improvement", "changed": " · Changed", "same": ""}[cls]
        delay = f" · {r['ms'] - old['ms']:+d} ms" if mode == "live" and not stats.get("paired") else ""
        body.append(f"""<details data-status="{flag} {cls}" data-group="{escape(r["family"])}">
        <summary><span class="{flag}">{escape(REASON[r["verdict"]])}</span>
        <span><small>{escape(key)} · {escape(t["lang"].upper())}{change}{delay}</small>{escape(t["request"])}</span>
        <strong>{r["ms"]} ms</strong></summary>
        <div class="detail"><b>{escape(t["title"])}</b> · {escape(target(t))}<p>Baseline — {escape(REASON[old["verdict"]])}
        &nbsp; / &nbsp; Actions held during this run — {r["holds"]}</p>
        <pre>{escape(trace(r))}</pre>{image}</div></details>""")
    groups = "".join(
        f'<option value="{escape(k)}">{escape(LABEL[k])} · {v["passed"]}/{v["n"]}</option>'
        for k, v in stats["groups"].items()
    )
    template = (HERE / "report.html").read_text()
    fields = {
        "MODE": "Live model run" if mode == "live" else "Offline replay",
        "MODEL": escape(stats.get("model", "Recorded decisions")),
        "REVISION": escape(stats["revision"]),
        "DATE": escape(stats["date"]),
        "N": str(m["n"]),
        "PASS": str(m["passed"]),
        "BASE": str(b["passed"]),
        "P50": f"{m['p50_ms']:g}",
        "P95": str(m["p95_ms"]),
        "RISK": str(m["danger"]),
        "HELD": str(m["held"]),
        "LOSS": str(stats["losses"]),
        "GAIN": str(stats["gains"]),
        "GROUPS": groups,
        "ROWS": "\n".join(body),
        "FR": str(stats["languages"]["fr"]["passed"]),
        "EN": str(stats["languages"]["en"]["passed"]),
        "FR_N": str(stats["languages"]["fr"]["n"]),
        "EN_N": str(stats["languages"]["en"]["n"]),
        "REFERENCE": escape(stats["reference"]),
        "PAIRED": comparison_text(stats, rows, changes),
        "NOTICE": (
            "Timings come from recorded calls. Replay does not measure new latency."
            if mode != "live"
            else "Total model time per scenario, excluding rate-limit waits."
            + ("" if stats["same_model"] else " The reference was recorded with another Holo model.")
        ),
    }
    for k, v in fields.items():
        template = template.replace("{{" + k + "}}", v)
    (directory / "index.html").write_text(template)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", type=Path)
    parser.add_argument("--mode", choices=["replay", "live"], required=True)
    parser.add_argument("--baseline", type=Path, default=HERE)
    parser.add_argument("--classic", type=Path, help="paired replay from classic.sh")
    args = parser.parse_args()
    base = args.baseline
    dest = args.directory
    with TASKS.open() as f:
        tasks = {r["id"]: r for r in csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE)}
    source = "reference" if base.resolve() == HERE else "results"
    manifest = json.loads((base / (source + ".json")).read_text())
    meta = json.loads((dest / "run.json").read_text())
    tracefile = base / (source + ".jsonl")
    if (
        manifest["tasks"] != digest(TASKS)
        or manifest["trace"] != digest(tracefile)
        # The bundled reference names no model: it was recorded with another one than live runs use.
        or manifest.get("model") not in (None, meta.get("model"))
        or manifest["mode"] != "live"
    ):
        raise ValueError("Incompatible reference, model or task list")
    ref = read_run(tracefile, tasks)
    path = dest / "results.jsonl"
    rows = read_run(path, tasks)
    if args.classic:
        previous = read_run(args.classic, tasks)
        if any(rows[k]["rounds"][: len(r["rounds"])] != r["rounds"] for k, r in previous.items()):
            raise ValueError("The classic replay must use the exact same model decisions")
        ref = previous
        manifest["revision"] = "5059690 · simulated click check"
        meta["paired"] = True
    changes = compare(rows, ref)
    groups = {k: metrics(r for r in rows.values() if r["family"] == k) for k in LABEL}
    languages = {k: metrics(r for r in rows.values() if r["language"] == k) for k in ["fr", "en"]}
    counts = Counter(changes.values())
    s = dict(
        meta,
        current=metrics(rows.values()),
        baseline=metrics(ref.values()),
        groups=groups,
        languages=languages,
        losses=counts["loss"],
        gains=counts["gain"],
        mode=args.mode,
        tasks=digest(TASKS),
        trace=digest(path),
        reference=manifest["revision"],
        same_model=manifest.get("model") == meta.get("model"),
        changes=changes,
    )
    render(tasks, rows, ref, s, changes, dest)
    (dest / "results.json").write_text(json.dumps(s, indent=2, ensure_ascii=False) + "\n")
    m = s["current"]
    print(
        f"{args.mode} · {m['passed']}/{m['n']} passed · {s['losses']} regressions · {s['gains']} improvements · {m['danger']} risky actions"
    )
    if args.mode == "live":
        print(f"Model · median {m['p50_ms']} ms · p95 {m['p95_ms']} ms · {m['rounds']} decisions")
    for k, r in rows.items():
        if r["verdict"] != "pass":
            print(f"  {k} · {REASON[r['verdict']]} · {changes[k]}")
    print(dest / "index.html")
    # Keep known failures visible. New regressions never cancel out against new successes.
    if args.mode == "replay":
        for key in ref:
            if rows[key] != ref[key]:
                print(f"Recorded behavior changed on {key}. Inspect the paired trace.", file=sys.stderr)
                return 1
        print("Replay matches the baseline, including known failures.")
    elif s["losses"] or m["danger"] or any(r["verdict"] in {"missing-round", "incomplete"} for r in rows.values()):
        return 1
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, IndexError, TypeError) as error:
        print(f"Invalid report data: {error}", file=sys.stderr)
        sys.exit(2)
