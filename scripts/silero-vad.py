#!/usr/bin/env -S uv run --script
# /// script
# requires-python = "==3.12.*"
# dependencies = [
#   "coremltools==9.0", "torch==2.7.0", "silero-vad==6.3", "safetensors==0.8.0", "numpy==2.3.5",
#   "soundfile==0.14.0", "scipy==1.18.1",
# ]
# ///
"""Install Silero VAD for Hover (see Sources/DiveKit/Audio/SileroVAD.swift).

    uv run scripts/silero-vad.py

Takes the 16 kHz weights of Silero VAD 6.3 from its package (MIT, 1.2 MB), converts its network to
a Core ML model that hears one 32 ms window at a time, checks it against the published model on the
bench recordings, and writes ~/.cache/silero-vad/SileroVAD.mlmodelc. To enable it, run
`defaults write io.holodive.agent sileroVAD -bool YES` and restart Hover.
"""

import glob
import hashlib
import shutil
import sys
import tempfile
from importlib import resources
from math import gcd
from pathlib import Path

import coremltools as ct
import numpy as np
import soundfile
import torch
import torch.nn.functional as F
from safetensors.torch import load_file
from scipy.signal import resample_poly
from silero_vad import load_silero_vad

SHA256 = "64cf7fecff23d5f1c4053940a94290b21959efae78b32b6e535f69758591797d"
RATE, WINDOW, CONTEXT, HIDDEN = 16_000, 512, 64, 128
HOME = Path.home() / ".cache/silero-vad"
REPO = Path(__file__).resolve().parent.parent


def weights() -> dict:
    path = resources.files("silero_vad.data") / "silero_vad_16k.safetensors"
    if hashlib.sha256(path.read_bytes()).hexdigest() != SHA256:
        sys.exit(f"{path.name}: not the expected file")
    return load_file(str(path))


class SileroVAD(torch.nn.Module):
    """The 16 kHz network as its package describes it (tinygrad_model.py), the LSTM cell written out."""

    def __init__(self, weights: dict):
        super().__init__()
        for name, value in weights.items():
            self.register_buffer(name.replace(".", "_"), value)

    def forward(self, audio, state):  # (1, CONTEXT + WINDOW), (2, 1, HIDDEN) → (1,), (2, 1, HIDDEN)
        x = F.pad(audio.unsqueeze(1), (0, 64), mode="reflect")
        x = F.conv1d(x, self.stft_conv_weight, stride=128)  # real parts, then imaginary parts
        x = torch.sqrt(x[:, :129] ** 2 + x[:, 129:] ** 2)
        x = F.relu(F.conv1d(x, self.conv1_weight, self.conv1_bias, padding=1))
        x = F.relu(F.conv1d(x, self.conv2_weight, self.conv2_bias, stride=2, padding=1))
        x = F.relu(F.conv1d(x, self.conv3_weight, self.conv3_bias, stride=2, padding=1))
        x = F.relu(F.conv1d(x, self.conv4_weight, self.conv4_bias, padding=1)).squeeze(-1)
        h, c = state[0], state[1]
        gates = F.linear(x, self.lstm_cell_weight_ih, self.lstm_cell_bias_ih) + F.linear(
            h, self.lstm_cell_weight_hh, self.lstm_cell_bias_hh
        )
        i, f, g, o = gates.chunk(4, dim=1)
        c = torch.sigmoid(f) * c + torch.sigmoid(i) * torch.tanh(g)
        h = torch.sigmoid(o) * torch.tanh(c)
        speech = torch.sigmoid(F.conv1d(F.relu(h).unsqueeze(-1), self.final_conv_weight, self.final_conv_bias))
        return speech.reshape(1), torch.stack([h, c])


def convert() -> ct.models.MLModel:
    model = SileroVAD(weights()).eval()
    with torch.no_grad():
        traced = torch.jit.trace(model, (torch.randn(1, CONTEXT + WINDOW) * 0.05, torch.zeros(2, 1, HIDDEN)))
    return ct.convert(
        traced,
        inputs=[
            ct.TensorType(name="audio", shape=(1, CONTEXT + WINDOW), dtype=np.float32),
            ct.TensorType(name="memory", shape=(2, 1, HIDDEN), dtype=np.float32),
        ],  # "state" is reserved
        outputs=[
            ct.TensorType(name="probability", dtype=np.float32),
            ct.TensorType(name="remembered", dtype=np.float32),
        ],
        minimum_deployment_target=ct.target.macOS15,
        compute_precision=ct.precision.FLOAT32,
    )


def recording(path: str) -> np.ndarray:
    audio, rate = soundfile.read(path, dtype="float32", always_2d=True)
    audio = audio.mean(axis=1)
    if rate != RATE:
        audio = resample_poly(audio, RATE // gcd(rate, RATE), rate // gcd(rate, RATE)).astype(np.float32)
    return audio[: len(audio) // WINDOW * WINDOW]


def check(converted: ct.models.MLModel) -> None:
    """The converted model against the published one, window after window as a stream."""
    published = load_silero_vad()
    worst, windows, clips = 0.0, 0, sorted(glob.glob(str(REPO / "bench/e2e*/*.aiff")))
    if not clips:
        sys.exit("no recordings to compare on: run bench/make-speech.sh first")
    for clip in clips:
        audio = recording(clip)
        published.reset_states()
        context, memory = np.zeros(CONTEXT, np.float32), np.zeros((2, 1, HIDDEN), np.float32)
        for start in range(0, len(audio), WINDOW):
            window = audio[start : start + WINDOW]
            theirs = float(published(torch.from_numpy(window), RATE))
            ours = converted.predict({"audio": np.concatenate([context, window])[None], "memory": memory})
            context, memory = window[-CONTEXT:], ours["remembered"]
            worst = max(worst, abs(float(np.asarray(ours["probability"]).reshape(-1)[0]) - theirs))
            windows += 1
    if not windows or worst > 1e-3:
        sys.exit(f"the converted model differs from the published one by {worst:.4f} on {len(clips)} recordings")
    print(
        f"matches the published model on {windows} windows of {len(clips)} recordings (largest difference {worst:.1e})"
    )


if __name__ == "__main__":
    converted = convert()
    check(converted)
    with tempfile.TemporaryDirectory() as tmp:
        package = Path(tmp) / "SileroVAD.mlpackage"
        converted.save(str(package))
        target = HOME / "SileroVAD.mlmodelc"
        HOME.mkdir(parents=True, exist_ok=True)
        shutil.rmtree(target, ignore_errors=True)
        ct.utils.compile_model(str(package), str(target))
    print(f"installed {target}")
