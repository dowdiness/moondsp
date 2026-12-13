"""Synthesize one second of a breathy vowel at A4; no recording needed."""

from math import exp, sin, tau
from pathlib import Path
from random import Random
from struct import pack
import subprocess

rate = 48000
noise = Random(539)
air = 0.0
pcm = bytearray()
for i in range(rate):
    t = i / rate
    phase = tau * 440 * t + 0.45 * t * sin(tau * 5 * t)
    # Move the emphasis from the second harmonic to the fifth, then back.
    vowel = sin(tau * t) ** 2
    tone = sin(phase) + 0.5 * (1 - vowel) * sin(2 * phase) + 0.34 * vowel * sin(5 * phase)
    air = 0.74 * air + 0.26 * (2 * noise.random() - 1)
    envelope = min(1, t / 0.025, (1 - t) / 0.25) * exp(-0.85 * t)
    sample = envelope * (0.28 * tone + (0.06 + 0.28 * exp(-28 * t)) * air)
    pcm.extend(pack("<h", round(32767 * sample)))

subprocess.run(
    ["ffmpeg", "-v", "error", "-y", "-f", "s16le", "-ar", str(rate), "-ac", "1",
     "-i", "pipe:0", "-bitexact", Path(__file__).with_name("voice.flac")],
    input=pcm, check=True,
)
