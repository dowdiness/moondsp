"""Render a standalone mimium 4.1.4 score to 48 kHz PCM16, with fixed gain."""
import argparse
import array
import csv
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import wave

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("score", type=Path)
parser.add_argument("output", type=Path)
parser.add_argument("--seconds", required=True, type=int)
args = parser.parse_args()
if args.seconds < 1:
    parser.error("--seconds must be positive")
if args.output.exists():
    parser.error("output already exists")
frames = args.seconds * 48000
with tempfile.TemporaryDirectory() as work:
    config = Path(work) / "config.toml"
    config.touch()
    samples = Path(work) / "samples.csv"
    subprocess.run([os.getenv("MIMIUM_CLI", "mimium-cli"), str(args.score),
                    "--no-gui", "--config", str(config), "--times", str(frames),
                    "-o", str(samples)], check=True)
    with samples.open(newline="") as source:
        rows = csv.reader(source)
        channels = len(next(rows))
        pcm = array.array("h")
        for row in rows:
            if len(row) != channels:
                raise ValueError("unexpected channel count")
            for value in map(float, row):
                if not math.isfinite(value) or abs(value) >= 1:
                    raise ValueError("invalid or full-scale sample")
                pcm.append(round(value * 32767))
        if len(pcm) != frames * channels:
            raise ValueError("unexpected render length")
    if sys.byteorder != "little":
        pcm.byteswap()
    with wave.open(str(args.output), "wb") as output:
        output.setparams((channels, 2, 48000, frames, "NONE", ""))
        output.writeframes(pcm.tobytes())
