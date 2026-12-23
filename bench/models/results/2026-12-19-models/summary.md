# Model benchmark · 2026-12-19-models

## One decision (dark-mode screen, 6 runs) and clicks (30 targets)

| Model | First action, 1st run | First action, median | Clicks on target | Click decision, median |
|---|---|---|---|---|
| `holo4-27b` | 0.98 s | 0.65 s | 24/30 | 1.32 s |

## The 20-task battery (x2) and the reaction grid (60 s)

| Configuration | Tasks done | Decision p50 / p90 | Calls | Model time per task done (p50) | Grid: clicks/min, avg reaction |
|---|---|---|---|---|---|
| holo4-27b | 34/42 | 1.22 / 1.65 s | 194 | 4.5 s | 24/min 2266 ms, 28/min 2135 ms |
