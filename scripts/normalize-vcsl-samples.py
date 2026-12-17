#!/usr/bin/env python3
"""Normalize built-in VCSL FLAC recordings to a consistent active loudness.

Applies pure linear gain (no compression or limiting) to each mono 48 kHz FLAC
under web/live/public/samples/vcsl/ so its active 0.5 s RMS targets -16.0 dBFS
while keeping its peak strictly at or below -1.0 dBFS, then regenerates
internal/recordings/bank.mbt with maximum lossless FLAC compression.
"""

import os
import pathlib
import subprocess
import sys
import tempfile

import numpy as np
from scipy.io import wavfile

TARGET_RMS_DB = -16.0
PEAK_CEIL_DB = -1.0
ACTIVE_WINDOW_SEC = 0.5


def normalize_file(path: pathlib.Path) -> None:
    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tf_in:
        wav_in = tf_in.name
    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tf_out:
        wav_out = tf_out.name
    try:
        subprocess.run(
            ["ffmpeg", "-y", "-i", str(path), "-c:a", "pcm_f32le", wav_in],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=True,
        )
        sr, x = wavfile.read(wav_in)
        x = x.astype(np.float64)
        n_win = min(len(x), int(ACTIVE_WINDOW_SEC * sr))
        cur_rms_db = 20.0 * np.log10(np.sqrt(np.mean(x[:n_win] ** 2)) + 1e-12)
        cur_peak_db = 20.0 * np.log10(np.max(np.abs(x)) + 1e-12)
        gain_db = min(TARGET_RMS_DB - cur_rms_db, PEAK_CEIL_DB - cur_peak_db)
        y = (x * (10.0 ** (gain_db / 20.0))).astype(np.float32)
        wavfile.write(wav_out, sr, y)
        subprocess.run(
            [
                "ffmpeg",
                "-y",
                "-i",
                wav_out,
                "-ar",
                str(sr),
                "-ac",
                "1",
                "-c:a",
                "flac",
                "-compression_level",
                "12",
                "-sample_fmt",
                "s16",
                str(path),
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=True,
        )
        new_peak_db = 20.0 * np.log10(np.max(np.abs(y)) + 1e-12)
        new_rms_db = 20.0 * np.log10(
            np.sqrt(np.mean(y[:n_win].astype(np.float64) ** 2)) + 1e-12
        )
        print(
            f"{path.name:18s} | gain={gain_db:+5.2f} dB | "
            f"peak={new_peak_db:6.2f} dB | rms(0.5s)={new_rms_db:6.2f} dB"
        )
    finally:
        for p in (wav_in, wav_out):
            if os.path.exists(p):
                os.unlink(p)


def main() -> None:
    root = pathlib.Path(__file__).resolve().parent.parent
    flacs = sorted((root / "web/live/public/samples/vcsl").glob("*.flac"))
    for flac in flacs:
        normalize_file(flac)
    subprocess.run(
        [sys.executable, str(root / "scripts/gen-recordings.py")], check=True
    )


if __name__ == "__main__":
    main()
