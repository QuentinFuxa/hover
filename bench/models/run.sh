#!/bin/zsh
# Benchmark of Hover's model choices, all on the same tasks and in the same time window.
#   1. first action on the dark-mode screen (6 runs)      HoverBench --image
#   2. click accuracy on 30 targets                       HoverBench --ground
#   3. the 20-task battery, twice each                    bench/night/night.py
#   4. the reaction grid, 60 s, nothing grid-specific     bench/night/night.py grid/clicks
# Usage: bench/models/run.sh [label]   → bench/models/results/<label>/*, then summary.py <label>
set -u
cd "${0:A:h}/../.."
LABEL=${1:-$(date +%Y-%m-%d-%H%M)}
OUT=bench/models/results/$LABEL; mkdir -p $OUT
BIN=.build/swiftc/release/HoverBench
SET="trap/search-prefilled,trap/animated-dialog,trap/toggle-menu,trap/settings-switch,trap/form-replace,trap/booking,trap/long-list,trap/tabs-invoice,trap/app-mail,trap/app-calendar,trap/app-chat,trap/app-shop,trap/app-sheet,trap/app-meeting,trap/app-longmail,site/wiki-eiffel,site/osm-bike,site/github-license,site/maps-where-i-am,site/scroll-end"

MODELS=(holo4-27b)
# Battery configurations: name → environment for night.py. For another model: my-model "HP_MODEL=my-model".
typeset -A CONFIGS=(
  holo4-27b ""
)

echo "== 1-2. first action and clicks"
for m in $MODELS; do
  $BIN --image bench/screen.png --task "Turn on dark mode" --runs 6 --width 1120 --model $m -rpm 1000 -hedge NO > $OUT/first-$m.txt 2>&1
  $BIN --ground bench/ground/tasks.json --width 1120 --model $m -rpm 1000 -hedge NO > $OUT/ground-$m.txt 2>&1
  echo "  $m done"
done

echo "== 3-4. battery and grid (three configurations at a time)"
cd bench/night
names=(${(k)CONFIGS})
for ((i = 1; i <= ${#names}; i += 3)); do
  for name in ${names[@]:$((i-1)):3}; do
    ( env HP_TAG="$LABEL:$name" ${=CONFIGS[$name]} uv run -q --python 3.12 --with playwright --with pillow python night.py \
        --only "$SET,grid/clicks" --workers 2 --rounds 2 --max-calls 3000 --until 23:59 > /dev/null 2>&1 ) &
  done
  wait
  echo "  batch $i done"
done
cd ../..
python3 bench/models/summary.py "$LABEL" | tee $OUT/summary.md
