# The videos of Hover

| Folder | What it is | Result |
|---|---|---|
| `outro` | The end of the demo, 15 s, 60 images a second, no sound | `out/outro.mp4` |
| `one-click` | One click, traced: what runs on the Mac, what goes to Holo, 45 s | `out/one-click.mp4` |
| `button-moved` | The four checks before a click, 36 s. An earlier version of `one-click` | `out/button-moved.mp4` |

The thumbnails are in `out` too.

## Change something

The images of the octopus take hours to draw, so they are kept, in `frames/final` of each video. They are not in git: unzip
the `frames-*.zip` files in this folder once.

```sh
cd videos
python3 -m venv .venv && source .venv/bin/activate && pip install -r requirements.txt
npm install -g playwright && npx playwright install chromium   # not for the outro
```

It also needs `ffmpeg`.

| To change | Edit | Then | Draws the octopus again |
|---|---|---|---|
| The changelog | `outro/changelog.json`: the version, one to five lines | `outro/make.sh` | no: a minute or two |
| Words, buttons, the trace | `film.html` of the video | `one-click/make.sh` | no: a few minutes |
| A gesture of the octopus | `motion.py`: `poses`, `path`, `JUMP`, `HITS` (outro); `BODY`, `SIZE`, `WAVE` (the others) | `make.sh` | only the images that move |
| Where it looks, when it blinks | `LOOKS`, `BLINKS`, `HAPPY` in `outro/draw.py`; `LOOK`, `BLINK`, `HAPPY` in `motion.py` of the others | `make.sh` | only those images |
| The gel itself | `shader.py`, `octopus.glsl` | `make.sh` | everything |

`render.py` keeps the pose of each image beside it (`poses.npz`) and draws the ones whose pose has changed. It says how many before it starts.
Stop it when you like: it goes on where it was.

To look before the long part, from the folder of the video:

```sh
python motion.py && python draw.py 2 .35 12.6 12.8 13.0 13.2    # outro: the octopus at these seconds, small, in sheet.png
python still.py frames/final 3 4.9 8 14                         # outro: whole images, in still.png
python stills.py 0 11.5 23.6                                    # the others: whole images, in tile.png
./make.sh draft                                                 # the whole film, small
```

## How it works

- `motion.py`: the octopus as a simulation, 240 steps a second. Six arms of 17 beads whose muscles pull towards a pose, in water that holds
  them back more across than along; a mantle on springs. The choreography is at the top: where it goes, where it looks, when it blinks.
- `shader.py`: the gel of the app (`octopus.glsl`), with longer arms and a body that turns.
- `draw.py`, `render.py`: one image of the octopus, then all of them. Several moments per image make the motion blur. Open Image Denoise
  takes the grain out.
- `one-click/pix.py`: the difference shown in the video, 109.5, is computed on the mock-up as Hover's `FrameDiff.change` does: 48 x 48, in
  grey, radius 70 of 1000. The limit is 7.
- `sound.py`: the sound, made from nothing.
- `button-moved/pointer.py`: the studies of the gel arrow. The one of the app is drawn by `scripts/octopus.py pointer`.

## What is true in `one-click`

The steps, the limits (0.60, 0.40, 0.90, 7) and the order of the durations come from the code and the docs of Hover. The probabilities
(0.98, 0.96…) are examples, not a recorded task.
