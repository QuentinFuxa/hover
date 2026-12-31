#!/bin/bash
# The end of the demo: 15 s, 60 images a second. `make.sh draft` for a quick look.
set -e; cd "$(dirname "$0")"
python motion.py > /dev/null
if [ "$1" = draft ]; then python render.py frames/draft .4 2 0 900 2; python film.py frames/draft draft.mp4 2 18
else python render.py frames/final .8 6; python film.py frames/final outro.mp4 1 14; fi
