# Model benchmark

`bench/models/run.sh [label]` measures every model choice of Hover on the same tasks, in the same time
window, and writes `results/<label>/summary.md`:

1. **One decision**: first action on the dark-mode screen, 6 runs (`HoverBench --image`). The first run
   is a cold request; the median is mostly cache hits (the same screenshot again).
2. **Clicks**: 30 targets on real pages (`HoverBench --ground`), a new screenshot each time.
3. **The 20-task battery**, twice each (`bench/night/night.py`): local traps and everyday-app replicas,
   plus five public sites.
4. **The reaction grid** (`bench/clicks.html`, 60 s): a measure only, nothing in Hover is tuned for it.

It runs `holo4-27b`. To compare models, add them to `MODELS` and `CONFIGS` in `run.sh`.
