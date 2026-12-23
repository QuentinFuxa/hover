# Hybrid controls checks

The native hit test also checks corrections to a unique button and checkbox, refusal when
labels are duplicated, and rejection of a renamed target at dispatch in both modes.

Run from the repository root on Apple silicon with the macOS 26 SDK. The native tests need
Accessibility permission. The fixture is a disposable AppKit process. The harness checks its
path and PID, sends it only synthetic data and terminates it on exit. No screenshots, global
mouse events, keyboard events or clipboard writes are used.

## Local checks

```sh
scripts/test.sh
bench/hybrid/window.sh
bench/hybrid/window.sh --hit-test
bench/hybrid/window.sh --panel
```

The first command runs offline regression tests. The second keeps the fixture in the background,
checks a text edit, toggle and single button press, and refuses duplicate names, incompatible
actions, cancelled work and stale targets. The fixture reports the actual field text and press
count independently. The third briefly raises the fixture without activating it. It checks a
neighboring label and a renamed target at the same point without clicking.
The fourth runs the actual AppKit panel in a separate process with a stub delegate and no agent.
It verifies the prompt, unchanged foreground app and four decisions. Run once accepts, while
Cancel, task cancellation and dismissal all reject the edit.

On 21 December 2026 the suite passed 517 checks. Rechecking a stable AppKit button 30 times
took a median of 0.33 ms and a 95th percentile of 0.51 ms on the test Mac. This excludes the
initial hit test, OCR, pointer movement and inference. Other apps can have slower AX servers.

## Paired revalidation

Supply the path to the unmodified [ElementTable.swift from Freefall at 67d3757](https://github.com/walidboulanouar/freefall/blob/67d375713405aab12cea4bc5eadab121d822af71/app/Sources/FreefallCore/ElementTable.swift#L1-L46).

```sh
bench/hybrid/window.sh --compare /path/to/freefall/app/Sources/FreefallCore/ElementTable.swift
```

The runner checks a pinned digest before compiling just the two pure types from that file.
Both comparators see the same two native AX reads. The baseline uses Freefall's
`ElementCheck.changed` plus the current enabled check for presses and edits from
[its executor](https://github.com/walidboulanouar/freefall/blob/67d375713405aab12cea4bc5eadab121d822af71/app/Sources/FreefallClient/Executor.swift#L913-L922).
The fixture varies only title and identifier among AX naming attributes.

[Raw paired decisions](results/paired.csv) cover ten scenarios repeated ten times.
The chosen policy is to stop after any concurrent field or checkbox change.

| Fixture transition | Reads paired | Hover allows | Freefall comparator allows |
| --- | ---: | ---: | ---: |
| Stable field or button, or one point of rounding | 30 | 30 | 30 |
| Moved, resized, renamed, new identifier or disabled | 50 | 0 | 0 |
| Edited text or flipped checkbox | 20 | 0 | 20 |

Freefall intentionally excludes typed values from element identity. Hover treats a
concurrent edit as grounds to stop a background action. This comparison isolates that policy.
It evaluates neither full agent, planning quality nor end-to-end performance.

## Opt-in hosted checks

The following commands use Holo credentials and may incur inference charges. They require the
EU base URL and use synthetic tasks only. Set `HOLO_CREDENTIALS_DIR` to an existing project
directory if the local credentials are stored outside this checkout.

```sh
bench/hybrid/window.sh --live
bench/hybrid/run.sh planner --live
bench/hybrid/run.sh evidence --live
bench/hybrid/run.sh ambiguity --live
```

These checks now use `holo4-27b`. The results below were recorded earlier, all or partly with another
Holo model.

- The live window check approves only the fixture's exact two intended actions in its test
  callback. The title became Orchid, Show labels switched off, and a declined edit left the
  title unchanged. The active application, pointer location and pasteboard change counter
  were unchanged at the end of the run. The separate panel test covers the review interface.
- Six first-step English and French planner cases produced all six expected decisions, including
  two replies with no action. The test checks tool choice and arguments, not prose quality.
- [Explicit targets](results/decisions.csv) use 25 label pairs with four variations each.
  The one-token signal agreed on 50 matches and 50 conflicts. Median request time was 99.5 ms,
  with a 95th percentile of 255 ms.
- [Ambiguous or conflicting requests](results/ambiguity.csv) yielded 14 conflicts, four
  uncertain decisions and two incorrect high-confidence matches. The failures involved
  an underspecified first name and a post confused with a photo. Scores describe the first
  response token. They do not measure the probability of task success. Neither proposed
  button can bypass review.

These are small, purpose-built regression sets. Model outputs and timings can vary between runs.
