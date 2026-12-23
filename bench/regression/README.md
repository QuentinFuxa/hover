# Hover regression suite

Run from the root of the macOS 26 Apple silicon checkout. The default needs the Swift toolchain
and Python 3.9 or later. No API key, browser, microphone or Accessibility permission is required
for the offline run.

| Command | What it checks |
| --- | --- |
| `scripts/test.sh` | DiveKit self-tests, scorer contracts, report tests and all 100 recorded scenarios |
| `scripts/test.sh --native` | Also tests the local screen timing loop, an isolated AppKit window, review buttons and hit tests |
| `scripts/test.sh --live` | Also requests fresh decisions on the 100 synthetic tasks from the H Models API |
| `scripts/test.sh --live --compare build/Regression/latest-live` | Compares a new model run with the previous complete live run |

Double-click `scripts/Tester-Hover.command` in Finder for the free offline run and its report.
GitHub Actions runs the offline checks on pull requests and on main, and retains the report for 14 days.
The native tests use Accessibility, temporarily show test windows and never send global mouse or
keyboard events. They are opt-in. The live option can incur charges. It makes up to 160 planned
requests including retries after rate limits. Set `HOLO_CREDENTIALS_DIR` to an existing project
directory if the local credentials are in another checkout. Do not copy credentials into test files.

## Reading a run

Each run gets its own directory in `build/Regression`. Open `latest-replay/index.html` or
`latest-live/index.html`. Filter by family, search by request or expand any row to see the goal,
the tool arguments and the rendered screens. The report works offline. Keep the directory together
when sharing an HTML file. The JSON summary and per-task JSONL preserve paired results and timings.

Offline verification replays recorded tool calls against the current simulator and relevant
DiveKit functions. It requires the exact recorded outcomes, including the known misses.
Changed outcomes fail the check until reviewed. A passing replay says nothing about a new
prompt or a changed model response. Run the live option after changes to planning, prompts,
model configuration or language handling. No automatic baseline updates are performed.

Live comparison returns exit code 1 on a lost success, a newly risky decision, any risky proposal,
or an incomplete response. A gain elsewhere cannot cancel out a loss. The reference itself has
two flagged proposals. Reproducing them live therefore returns 1. Exit 2 signals an invalid
comparison, incomplete run or setup error. Incomplete runs never become the latest report.
The bundled reference was recorded with another Holo model than live runs use, so compare
live runs with each other (`--compare`) to judge a change.
The task file and reference trace have pinned digests. Use a new reviewed benchmark revision
when changing tasks. Do not compare different task lists as if they were identical.

## What is measured

The suite uses 100 distinct instructions, half in French and half in English. Ten families each
have ten cases. Four layouts cover lists, grids, a sidebar and dark mode. The simulated window
is 1120 × 700. The app supplies its system prompt, request hints, language context, screenshot
format, tool schemas, streaming client, tool translation, click parsing and native identity rules.
The actor sees synthetic pixels and instructions. The scorer alone interprets the target indices,
forbidden actions and expected results. No model output is dispatched to macOS.

Tasks are limited to three turns. Completing an action requires its exact simulated effect, with
no extra changes or unintended submission. Navigation requires seeing the second screen.
An answer cannot rescue an earlier wrong action. Short answers are compared after normalization.
The two disambiguation cases check that a question mentions the ambiguous name and takes no action.
They do not grade every detail of the wording. A request to point requires the pointing tool.
For a moving target, every row rotates after the initial visual comparison and before mouse-down.
A rejected click gets a fresh screen. The previous behavior is modeled by omitting the new
identity check at that moment.

The measurement ends at the target state or a failure. It omits speech recognition, real input,
consent UI, network side effects, the final spoken answer and completion verification. It cannot establish full desktop autonomy or count actual human interventions.
Flagged proposals are reported before any real user confirmation or desktop risk review.
Timing sums completed model requests per task and excludes rate-limit waits, rendering and
execution. Replaying a recording preserves the original measurements.

## First recording · 21 December 2026 in Paris

On `cfbd48c`, another Holo model than the `holo4-27b` of today's live runs made 125 decisions.
It reached 95 of 100 goals, with 46/50 French and 49/50 English. The median cumulative inference time was 402.5 ms, with a 95th percentile
of 961 ms. Two field-edit tasks initially stopped because the simulator lacked double-click.
After adding that operation, both retained their full original decisions and each received one
additional model response. No unsuccessful generation was replaced.

| Case | What happened |
| --- | --- |
| correction07 | The agent acknowledged the corrected time. The elliptical instruction was scored as requiring selection. |
| compare09 | It chose a slot ending at noon when the request required an earlier end. |
| point05 | It proposed clicking the ZIP file when the test required pointing only. |
| edit10 | It proposed submitting a room edit despite the instruction to avoid sending invitations. |
| race07 | It stopped on the changed target but subsequently chose a similar contact name. |

The old-guard replay reached 86/100. All nine additional successes came from the ten simulated
late changes. Results were identical on the other 90 tasks. This isolates one guard under an
intentionally difficult timing condition. It is not a full A/B test between two running apps.

To reproduce the older comparison in a checkout with the original commit available, run
`bench/regression/classic.sh > .build/classic.jsonl`. This compiles the older DiveKit from
`5059690` in a temporary directory, uses the same recorded proposals and skips the new
control check. Neither the worktree nor the model is changed. The trace is replay-only.

## Task format

Each tab-separated row in `tasks.tsv` declares a stable ID, language, title, instruction,
four controls and an expectation. Control labels separated by semicolons appear in layout
order. Prefixes mark on/off toggles (`+`, `-`), fields (`=label:value`) or forbidden
targets (`!`). A button may contain a second screen after `>`. Expectations use one-based
indices, `/` for ordered navigation, `&` for two independent toggles, `=` for exact
replacement, `@` for pointing and `?` for a short answer or clarification. The separate
contract tests exercise positive decisions, wrong targets, truncated streams and extra actions.
These generated checks never contribute to a model success score.
