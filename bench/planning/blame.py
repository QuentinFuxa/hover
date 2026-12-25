"""Ask Holo a recorded step again, as it was and with one thing changed: is an error Holo's, or Hover's?

usage: python3 bench/planning/blame.py PROBES.json [--runs 8]

A probe names a run and a step, the change to try, and what a right reply looks like:
  {"name": "...", "run": "build/Planning/...", "step": 23, "right": "regex", "wrong": "regex or null",
   "replace": [["old text", "new text"]], "append": "text after the last observation",
   "set": {"max_tokens": 8192}}
The right fact was in the request each time, so a step that stays wrong with a clear hint is a limit of the model. One that a change of
the text sent puts right is for Hover to fix.
"""

import argparse
import base64
import concurrent.futures as cf
import copy
import json
import re
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
URL = "https://api.hcompany.ai/v1/chat/completions"


def key() -> str:
    for line in (ROOT / ".env.holo").read_text().splitlines():
        if line.startswith("HOLO_API_KEY="):
            return line.split("=", 1)[1].strip().strip("\"'")
    raise SystemExit("No HOLO_API_KEY in .env.holo")


def body(probe: dict, helped: bool) -> dict:
    folder = next((ROOT / probe["run"]).glob("*/log.jsonl")).parent
    b = copy.deepcopy(json.loads((folder / f"request-{probe['step']}.json").read_text())["body"])
    b.pop("stream_options", None)
    b["stream"] = False
    text = [p for m in b["messages"] if isinstance(m["content"], list) for p in m["content"]]
    for part in text:
        if part.get("type") == "image_url" and not part["image_url"]["url"].startswith("data:"):
            data = base64.b64encode((folder / part["image_url"]["url"]).read_bytes()).decode()
            part["image_url"]["url"] = "data:image/jpeg;base64," + data
    if helped:
        for old, new in probe.get("replace", []):
            found = False
            for holder, field in [(m, "content") for m in b["messages"] if isinstance(m["content"], str)] + [
                (p, "text") for p in text if p.get("type") == "text"
            ]:
                if old in holder[field]:
                    holder[field], found = holder[field].replace(old, new), True
            assert found, f"{probe['name']}: “{old[:60]}” is not in the request"
        b.update(probe.get("set", {}))
        if probe.get("append"):
            b["messages"].append({"role": "user", "content": probe["append"]})
    return b


def ask(b: dict, secret: str) -> str:
    request = urllib.request.Request(
        URL, json.dumps(b).encode(), {"Content-Type": "application/json", "Authorization": f"Bearer {secret}"}
    )
    try:
        with urllib.request.urlopen(request, timeout=80) as reply:
            choice = json.load(reply)["choices"][0]
    except Exception as error:  # a refused call is neither right nor wrong
        return f"ERROR {type(error).__name__} {getattr(error, 'code', '')}"
    message = choice["message"]
    if choice.get("finish_reason") == "length":  # it thought until its tokens ran out: a failure of its own kind
        return "CUT " + str(message.get("content") or "")
    calls = [f"{c['function']['name']} {c['function']['arguments']}" for c in message.get("tool_calls") or []]
    return " | ".join(calls) or message.get("content") or ""


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("probes", type=Path)
    ap.add_argument("--runs", type=int, default=8)
    ap.add_argument("--show", action="store_true")
    ap.add_argument("--save", type=Path, help="every reply in full, to read what the patterns cannot judge")
    a = ap.parse_args()
    secret = key()
    probes = json.loads(a.probes.read_text())
    with cf.ThreadPoolExecutor(4) as pool:
        jobs = {}
        for i, probe in enumerate(probes):
            for helped in (False, True):
                b = body(probe, helped)
                jobs[i, helped] = [pool.submit(ask, b, secret) for _ in range(a.runs)]
        kept = []
        for (i, helped), futures in jobs.items():
            probe, replies = probes[i], [f.result() for f in futures]
            answered = [r for r in replies if not r.startswith("ERROR")]
            cut = sum(r.startswith("CUT") for r in replies)
            kept.append({"name": probe["name"], "helped": helped, "replies": replies})
            right = sum(
                bool(re.search(probe["right"], r, re.I | re.S))
                and not (probe.get("wrong") and re.search(probe["wrong"], r, re.I | re.S))
                for r in answered
            )
            print(
                f"{probe['name']:<34} {'with the change' if helped else 'as it was':<16} right {right}/{len(answered)}, cut short {cut}",
                flush=True,
            )
            if a.show:
                for r in replies:
                    print("     ", r[:220].replace("\n", " "))
    if a.save:
        a.save.write_text(json.dumps(kept, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
