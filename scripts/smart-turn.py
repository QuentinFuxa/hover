#!/usr/bin/env -S uv run --script
# /// script
# requires-python = "==3.12.*"
# dependencies = [
#   "coremltools==9.0", "torch==2.7.0", "torchvision==0.22.0", "onnx==1.24.0", "onnx2torch==1.5.15",
#   "onnxruntime==1.32.0", "transformers==5.27.1", "numpy==2.3.5", "soundfile==0.14.0", "scipy==1.18.1",
# ]
# ///
"""Install Smart Turn for Hover (see Sources/DiveKit/Audio/SmartTurn.swift).

    uv run scripts/smart-turn.py

Downloads pipecat-ai's Smart Turn v3.2 weights (BSD 2-Clause, 32 MB), converts them to a Core ML
model that takes the last 8 s of 16 kHz audio (Whisper's feature extraction is part of the model),
checks it against the published recipe on the bench recordings, and writes
~/.cache/smart-turn/SmartTurn.mlmodelc. To enable it, run
`defaults write io.holodive.agent smartTurn -bool YES` and restart Hover.
"""

import glob
import hashlib
import shutil
import sys
import tempfile
import urllib.request
from math import gcd
from pathlib import Path

import coremltools as ct
import numpy as np
import onnx
import onnx2torch
import onnxruntime
import soundfile
import torch
import torch.nn.functional as F
from scipy.signal import resample_poly
from transformers import WhisperFeatureExtractor

REVISION = "f766f81d3cfdf7737ac64aad813d91bbfd56bf93"
WEIGHTS = "smart-turn-v3.2-gpu.onnx"  # the unquantized weights
SHA256 = "ab8dc64b88713f90b571c15b714bd1330e6c883cad8763dacf65c9376dc539be"
RATE, WINDOW, N_FFT, HOP = 16_000, 128_000, 400, 160
HOME = Path.home() / ".cache/smart-turn"
REPO = Path(__file__).resolve().parent.parent


def weights() -> Path:
    path = HOME / WEIGHTS
    if not path.exists():
        HOME.mkdir(parents=True, exist_ok=True)
        urllib.request.urlretrieve(
            f"https://huggingface.co/pipecat-ai/smart-turn-v3/resolve/{REVISION}/{WEIGHTS}", path
        )
    if hashlib.sha256(path.read_bytes()).hexdigest() != SHA256:
        path.unlink()
        sys.exit(f"{WEIGHTS}: not the expected file")
    return path


class SmartTurn(torch.nn.Module):
    """The published network behind Whisper's feature extraction, written with plain tensor operations."""

    def __init__(self, path: Path):
        super().__init__()
        graph = onnx.load(str(path))
        # The export marks every Reshape allowzero=1, which onnx2torch refuses. No target shape here
        # holds a zero, so the flag changes nothing; check() compares the result with ONNX Runtime.
        for node in graph.graph.node:
            for attribute in node.attribute:
                if node.op_type == "Reshape" and attribute.name == "allowzero":
                    attribute.i = 0
        self.network = onnx2torch.convert(graph)
        n, k = np.arange(N_FFT), np.arange(N_FFT // 2 + 1)[:, None]
        hann = 0.5 - 0.5 * np.cos(2 * np.pi * n / N_FFT)
        fourier = np.concatenate([np.cos(2 * np.pi * k * n / N_FFT), -np.sin(2 * np.pi * k * n / N_FFT)]) * hann
        self.register_buffer("fourier", torch.tensor(fourier[:, None, :], dtype=torch.float32))
        self.register_buffer(
            "mel", torch.tensor(WhisperFeatureExtractor(chunk_length=8).mel_filters.T, dtype=torch.float32)
        )

    def forward(self, audio):  # (1, WINDOW) → (1,)
        x = audio - audio.mean(dim=1, keepdim=True)
        x = x / torch.sqrt((x * x).mean(dim=1, keepdim=True) + 1e-7)
        x = F.pad(x.unsqueeze(1), (N_FFT // 2, N_FFT // 2), mode="reflect")
        spectrum = F.conv1d(x, self.fourier, stride=HOP)  # real parts, then imaginary parts
        half = N_FFT // 2 + 1
        power = spectrum[:, :half] ** 2 + spectrum[:, half:] ** 2
        log = torch.log10(torch.clamp(torch.matmul(self.mel, power[:, :, :-1]), min=1e-10))
        log = torch.maximum(log, log.amax(dim=(1, 2), keepdim=True) - 8.0)
        return self.network((log + 4.0) / 4.0).reshape(1)


def convert(path: Path) -> ct.models.MLModel:
    model = SmartTurn(path).eval()
    with torch.no_grad():
        traced = torch.jit.trace(model, torch.randn(1, WINDOW) * 0.05)
    # 32-bit throughout: the power spectrum of a quiet recording overflows 16-bit floats.
    return ct.convert(
        traced,
        inputs=[ct.TensorType(name="audio", shape=(1, WINDOW), dtype=np.float32)],
        outputs=[ct.TensorType(name="probability", dtype=np.float32)],
        minimum_deployment_target=ct.target.macOS15,
        compute_precision=ct.precision.FLOAT32,
    )


def window(path: str) -> np.ndarray:
    audio, rate = soundfile.read(path, dtype="float32", always_2d=True)
    audio = audio.mean(axis=1)
    if rate != RATE:
        audio = resample_poly(audio, RATE // gcd(rate, RATE), rate // gcd(rate, RATE)).astype(np.float32)
    audio = audio[-WINDOW:]
    return np.pad(audio, (WINDOW - len(audio), 0))


def check(path: Path, converted: ct.models.MLModel) -> None:
    """The converted model against the model card's recipe: WhisperFeatureExtractor, then ONNX Runtime."""
    extractor = WhisperFeatureExtractor(chunk_length=8)
    session = onnxruntime.InferenceSession(str(path), providers=["CPUExecutionProvider"])
    worst, clips = 0.0, sorted(glob.glob(str(REPO / "bench/e2e*/*.aiff")))
    if not clips:
        sys.exit("no recordings to compare on: run bench/make-speech.sh first")
    for clip in clips:
        audio = window(clip)
        features = extractor(
            audio,
            sampling_rate=RATE,
            return_tensors="np",
            padding="max_length",
            max_length=WINDOW,
            truncation=True,
            do_normalize=True,
        ).input_features.astype(np.float32)
        published = float(np.asarray(session.run(None, {"input_features": features})[0]).reshape(-1)[0])
        ours = float(np.asarray(converted.predict({"audio": audio[None]})["probability"]).reshape(-1)[0])
        worst = max(worst, abs(ours - published))
    if worst > 1e-3:
        sys.exit(f"the converted model differs from the published one by {worst:.4f} on {len(clips)} recordings")
    print(f"matches the published model on {len(clips)} recordings (largest difference {worst:.1e})")


if __name__ == "__main__":
    source = weights()
    converted = convert(source)
    check(source, converted)
    with tempfile.TemporaryDirectory() as tmp:
        package = Path(tmp) / "SmartTurn.mlpackage"
        converted.save(str(package))
        target = HOME / "SmartTurn.mlmodelc"
        shutil.rmtree(target, ignore_errors=True)
        ct.utils.compile_model(str(package), str(target))
    print(f"installed {target}")
