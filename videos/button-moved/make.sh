#!/bin/bash
# 30 images a second. `make.sh draft` for a quick look.
set -e; cd "$(dirname "$0")"; export NODE_PATH="${NODE_PATH:-$(npm root -g)}"
size=.75 rays=6 name=final; if [ "$1" = draft ]; then size=.4 rays=2 name=draft; fi
python motion.py; python dump.py; python sound.py
for r in "0 154" "240 334" "607 667" "921 1080"; do python render.py frames/$name $size $rays $r 1; done
node shoot.js frames/$name shots all 4
ffmpeg -v error -y -framerate 30 -i shots/%04d.png -i sound.wav -vf "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p" \
  -colorspace bt709 -color_primaries bt709 -color_trc bt709 -c:v libx264 -preset slow -crf 14 -c:a aac -b:a 192k -shortest -movflags +faststart $name.mp4
