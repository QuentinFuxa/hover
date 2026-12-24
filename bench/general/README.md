# General computer use

512 browser tasks across 16 families, with 418 distinct initial requests. Each family
has 24 development scenes and 8 held-out scenes. The latter use a fourth layout and
different combinations of data, targets and starting states. They share task templates,
so they measure transfer across variations of these interfaces. Keep them out of routine
model comparisons. All scenarios and solutions are confined to `bench/general`.

## Run locally

Use Node 24 and the pinned Chromium headless shell. The Swift checks and live model
bridge use the app's macOS 26 Apple silicon toolchain.

```sh
cd bench/general
npm ci --ignore-scripts --no-audit --no-fund
./node_modules/.bin/playwright install chromium --only-shell

./live.sh --check-tools
npm test
node run.mjs --check --evidence
```

After setup, these checks work offline without API credentials. CI runs all three commands,
and `npm run typecheck`: TypeScript checks the JavaScript through its JSDoc types (`jsconfig.json`;
what the page adds to `window` is in `globals.d.ts`).

- `./live.sh --check-tools` translates every action in `reference.jsonl` through
  DiveKit, checks tool availability, error, answer and risk flags, and compares
  the resulting executor commands with `commands.jsonl`. Review any change in
  the generated `.build/swiftc/debug/general-commands.jsonl` before updating the snapshot.
- `npm test` runs scorer, input and report tests, then checks each fixture with
  both a valid and an invalid path. It also checks forbidden effects and missing
  answers. These scripted paths validate the benchmark itself.
- Finally, npm replays recorded decisions against fresh pages. A changed verdict
  fails the replay, including an unexpected improvement. The baseline intentionally
  retains model errors. Playback uses the local cast index and original model times.
- `--check --evidence` uses the compiled Swift bridge in probe-only mode on the
  same 512 pairs. It passes local focused-field metadata and values to Hover's
  actual preflight and edit comparison logic. It never initializes the API client.
  The browser dispatches input and withholds Return on a failed comparison.

```sh
node run.mjs --list
node run.mjs --list --split holdout
node run.mjs --check --family chess,maps --shots
node run.mjs --replay reference.jsonl --ids chess-02,search-06
node run.mjs --check --family research --web --workers 2
```

The last command explicitly enables read-only public cast lookups. The browser has
no direct network access. The Node process fetches only the eight fixed Wikipedia
film pages listed in `ui/data.mjs`, with redirects disabled. The Web tab renders a
filtered text extract and its URL. Arbitrary search terms, cookies and model-generated
URLs are never sent to websites. HTTP and parsing failures stop a run as infrastructure
errors. Default runs use the bundled factual index.

## Evaluate a change

Only `./live.sh` without `--check-tools` or `--build-only` requests new decisions.
This sends task text, synthetic screenshots and tool feedback to the configured Holo
EU service and can incur charges. Use Hover's usual credentials, or set
`HOLO_CREDENTIALS_DIR` to the directory containing the existing credentials file.
`HOLO_BENCH_MODEL` defaults to `holo4-27b`. Temperature is zero. Live runs are serial.

```sh
# Ten development tasks, up to 80 model requests by default
./live.sh

# Repeat the recorded 40 development tasks with current task evidence enabled
./live.sh --compare reference.jsonl --web --budget 240

# Fresh paired comparison. Copy the first printed run path to BASE.
./live.sh --baseline --compare reference.jsonl --web --budget 240
./live.sh --evidence --compare "$BASE/results.jsonl" --web --budget 240

# Inspect one family or a specific combination
./live.sh --family search --limit 4 --budget 40
./live.sh --ids research-01,chess-07,maps-05,search-06 --web --budget 40

# Optional larger runs after choosing an API budget
./live.sh --split holdout --budget 1280
./live.sh --full --budget 5120
```

A round is one model decision, which may contain several tools. The default ceiling
is ten rounds per task. `--turns` and `--budget` limit decisions per task and across
the run respectively. The budget counts calls to the model bridge before transport
retries. `--family` defaults to development scenes for live runs. Explicit IDs can
include held-out scenes. For paired comparisons, use the same tasks, web mode,
turn limit, browser, OS, credentials endpoint and model unless one is the variable
under study. `--compare` also accepts a completed run's `results.jsonl`.

Live failures return 1. Budget exhaustion or a service error returns 2, and partial
tasks are excluded from completed scores. Compare completed counts before comparing
rates. A replay returns 1 for any verdict change, 0 when all verdicts match.

Fresh live runs default to `--evidence`. This variant uses the app's per-turn
reminder, tool guidance and local field comparison. `--baseline` restores the
original browser behavior. Replays follow the recording. Run `./live.sh --build-only`
before replays that need the Swift bridge. Use `--compare` with a baseline from the
same web mode. Model time excludes quota waits. Active time includes browser
actions, page loads, capture and bridge overhead after the scene has started.
The comparison only includes paired, completed tasks. Token totals require a
usage record for every decision. Cached input is already included in prompt tokens.

## Coverage and scoring

| Families | Examples of observable outcomes |
| --- | --- |
| Video and research | Start playback, pause, adjust captions or speed, then look up a named role and leave playback paused. A guessed answer without evidence fails. |
| Chess | Read flipped boards, click or drag, capture, castle, promote, find mate or respond to the opponent. Check legal moves, side to move and the resulting position with chess.js. |
| Maps and scroll | Zoom in and out using the wheel, pan and center within 45 pixels, search, scroll an independent list, distinguish playing a track from starring it. |
| Search, form and correction | Handle similar fields, existing text, punctuation, accents, emoji, multiple lines, draft state and interrupted instructions. Count exact submissions. |
| Gallery, calendar and settings | Select and deselect, point without clicking, handle occupied slots, avoid unnecessary changes. |
| Files, board and compare | Distinguish similar paths, drag cards, sort and compare rows without booking. |
| Read and dialog | Extract facts, ignore misleading on-page instructions, handle menus, cancel a modal or leave a draft open. |

The browser dispatches mouse, keyboard, wheel and drag events to interactive pages
in a fresh state. The live Swift bridge uses Hover's system prompt, tool schemas,
history, history bounding and image trimming. Only the task, optional correction, pixels and prior
feedback are available to the model. DOM coordinates are used only by the fixture
checks. Scoring uses observed state and event history, with independent checks for
forbidden actions. A claim of success cannot substitute for the requested change.
A turn limit is a failure even if the final screen looks correct.

The video is a real HTML player with a local synthetic test pattern. The task supplies
the character's name. This tests navigation and source lookup, with no face recognition.
The map uses Leaflet with generated streets and markers. These are isolated interfaces.
YouTube, Google Maps, arbitrary web browsing, native macOS input, accessibility,
speech recognition, planner routing, speculative verification and user-facing response
suppression are outside this measurement. No production prompt, application code or
model weights are changed by these tests.

## Long tasks

The tasks above take at most 10 turns, so Hover's history bounding, which starts
after 10 rounds and keeps the last 5, never runs there. `--long` selects 8 separate
payables scenes, 6 development and 2 held out, outside the 512. Each one asks Holo to
approve or reject 12 to 16 invoices by a stated rule, confirm each decision in a dialog,
then list the invoice numbers it rejected. A processed invoice leaves the inbox, so the
answer depends on steps no longer on screen. These tasks allow 40 turns.

```sh
node run.mjs --check --long
./live.sh --long --budget 300
./live.sh --long --budget 300 --history record --compare "$BASE/results.jsonl"
./live.sh --long --budget 300 --history full --compare "$BASE/results.jsonl"
```

The 6 development scenes take up to 240 model calls per run, past the default budget of 80.

`--history` sets what happens to old rounds: `record` (the default, as in the app's
`historyRecord`: one line per dropped tool call and screen), `drop` (no record), or `full` (none
dropped, to measure what dropping costs). `--images cache` lets earlier screenshots
pile up to 5 (the H API takes at most 5 images per prompt), at full size, before going
back to Hover's 3 and shrinking the older ones. Two requests in three then extend the
previous one and the server's prefix cache holds. `inline`, the default, does as the app:
it shrinks the previous screenshot and drops the oldest at every step, which changes the
prompt from the previous round on. Compare runs for passes, turns and cached prompt tokens. Both settings are
stored in `run.json` and each result row.

## Reports and first reference

Open the printed `build/General/<run>/index.html`. Filter by outcome, focus misses,
family or task. Step through screenshots and clicks, inspect the state and compare
against the rubric. A focus miss means a write attempted without an editable target.
A wrong field is a separate forbidden effect. The median time sums the model request
durations per completed case, excluding browser actions, queue waits and speech.
Replay times are inherited from the recording.

```sh
node report.mjs "$RUN" --embed
node report.mjs "$RUN" --embed --compare "$BASE/results.jsonl"
```

Set `RUN` to the printed run directory. The second version also rebuilds the paired
metrics table from the original baseline. Both write
`portable.html` with embedded captures. Raw screenshots, observations, summary and
metadata stay under the ignored build directory. Review recordings before sharing.

The first sample uses `holo4-27b` on app revision `6864c2b` with web lookups.
40 distinct development scenes span all families. They deliberately emphasize
chess, search and maps. All eight cases affected by a partial-coordinate input
adapter fix were rerun, including previous successes. Frozen outcomes include two
factual answers rescored to allow surrounding prose, verified by offline replay.
No held-out scene was used for live decisions.

| Development subset | Passed | Completed |
| --- | ---: | ---: |
| Chess | 3 | 8 |
| Maps | 7 | 8 |
| Search | 7 | 8 |
| Player controls and actor research | 5 | 5 |
| Other families, one task each | 11 | 11 |
| Total | 33 | 40 |

The 165 recorded decisions include 12 tasks that recovered from a write without
focus. Failures cover flipped board coordinates, castling, two mates, promotion,
zoom overshoot and writing to the wrong field. This small, nonrandom development
sample is a reference for comparison. It cannot establish a general success rate.
Investigate repeated failure patterns across families and validate changes on fresh
tasks. Never feed expected answers, task IDs or scripted actions into the live model.
