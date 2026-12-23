#!/usr/bin/env python3
"""Run with the path to the native moondsp CLI. Requires ffmpeg."""

import argparse
import json
import math
from pathlib import Path
import struct
import subprocess
import tempfile

RATE = 48000
FRAMES = RATE // 10  # 100 ms: even the slowest slice finishes before its gate.
BLOCK = FRAMES // 8
MARKERS = [(i * BLOCK + 120, 5000 + 2000 * i) for i in range(8)]
ROOT = Path(__file__).resolve().parents[1]


def encode(folder, samples):
    subprocess.run(
        ["ffmpeg", "-v", "error", "-y", "-f", "s16le", "-ar", str(RATE),
         "-ac", "1", "-i", "pipe:0", folder / "voice.flac"],
        input=struct.pack(f"<{FRAMES}h", *samples), check=True,
    )


def render(cli, folder, score):
    wav = folder / "out.wav"
    subprocess.run(
        [cli, "render", "--sample-bank", folder / "samples.json", "--cycles", "1",
         "--tail", "0", "--out", wav, "-"],
        input=f"bpm(120); {score}\n", text=True, stdout=subprocess.DEVNULL, check=True,
    )
    return read_audio(wav)


def read_audio(wav):
    data = wav.read_bytes()
    # CLI writes stereo IEEE float WAV, one two-second cycle.
    assert struct.unpack_from("<HHI", data, 20) == (3, 2, RATE)
    frames = list(struct.iter_unpack("<ff", data[data.index(b"data") + 8:]))
    assert len(frames) == 2 * RATE
    return frames


def check_pitch(audio):
    slot = len(audio) // 3
    for i, hz in enumerate((220, 440, 880)):
        signal = [left for left, _ in audio[i * slot:(i + 1) * slot]]
        # Ignore filter ringing below 20% of peak and skip attack for crossings.
        threshold = 0.2 * max(signal)
        end = 1 + max(j for j, x in enumerate(signal) if abs(x) > threshold)
        crossings = [j for j in range(300, end - 100) if signal[j - 1] < 0 <= signal[j]]
        measured = RATE * (len(crossings) - 1) / (crossings[-1] - crossings[0])
        print(f"A{i + 3}: {measured:.2f} Hz, {1000 * end / RATE:.3f} ms")
        assert abs(measured - hz) < 1
        assert abs(end - FRAMES * 440 / hz) <= RATE // 1000


def marker_peaks(audio):
    # Track stereo magnitude through the pan, ignoring filter ringing.
    level = [math.hypot(l, r) for l, r in audio]
    peak = max(level)
    return [(j, x / peak) for j, x in enumerate(level)
            if x > 0.2 * peak and x == max(level[max(0, j - 8):j + 9])]


def check_root_and_reopen(cli, folder):
    score = folder / "song.mini"
    score.write_text('bpm(120); s("breath")\n')
    bank = folder / "samples.json"
    wav = folder / "song.wav"
    events = folder / "song.jsonl"
    command = [cli, "render", score, "--sample-bank", bank, "--cycles", "1",
               "--tail", "0", "--out", wav, "--events", events]
    subprocess.run(command, cwd=folder, stdout=subprocess.DEVNULL, check=True)
    original = wav.read_bytes(), events.read_bytes()
    wav.unlink()
    events.unlink()

    # Reopen from outside the project: voice.flac is relative to the manifest.
    subprocess.run(command, cwd=folder.parent, stdout=subprocess.DEVNULL, check=True)
    assert (wav.read_bytes(), events.read_bytes()) == original
    [event] = map(json.loads, events.read_text().splitlines())
    assert event == {
        "seq": 0,
        "sample": 0,
        "seconds": 0,
        "kind": "play",
        "sound": "breath",
        "pitch": 69,
        "note": "A4",
        "part": None,
        "layers": [],
        "playback": {
            "duration_samples": 96000,
            "duration_seconds": 2,
            "gain": 1,
            "pan": 0,
            "slice": {"start": 0, "end": 1, "rate": 1},
        },
    }, event

    raw = read_audio(wav)
    assert raw == render(cli, folder, 'note("A4").s("breath")'), "A4 differs from s()"
    c4 = render(cli, folder, 'note("C4").s("breath")')
    for name, audio, speed in [("s() / A4", raw, 1), ("C4", c4, 2 ** (-9 / 12))]:
        peaks = marker_peaks(audio)
        print(f"{name}: peaks at {[j for j, _ in peaks]}")
        assert len(peaks) == len(MARKERS), (name, peaks)
        for (j, level), (source, amplitude) in zip(peaks, MARKERS):
            assert abs(j - source / speed) <= 3, (name, j, source / speed)
            # Fractional read positions at C4 slightly change impulse heights.
            assert abs(level - amplitude / MARKERS[-1][1]) < 0.03, (name, j, level)

    (folder / "voice.flac").unlink()
    result = subprocess.run(command, cwd=folder.parent, capture_output=True, text=True)
    assert result.returncode == 1 and "missing sample 'breath'" in result.stderr, result


def check_slices(audio):
    # Each control value spans two hits.
    slot = len(audio) // 8
    for i in range(8):
        hit = audio[i * slot:(i + 1) * slot]
        peaks = marker_peaks(hit)
        begin = i // 2
        speed = (1, -1, 0.5, 2)[begin]
        markers = MARKERS[begin:6]  # end = 0.75 of eight blocks
        start = begin * BLOCK
        if speed < 0:
            start = 6 * BLOCK - 1
            markers.reverse()
        print(f"hit {i + 1} ({speed}x): peaks at {[j for j, _ in peaks]}")
        assert len(peaks) == len(markers)
        loudest = max(amplitude for _, amplitude in markers)
        for (j, level), (source, amplitude) in zip(peaks, markers):
            assert abs(j - (source - start) / speed) <= 3
            assert abs(level - amplitude / loudest) < 0.02
        left, right = map(abs, hit[peaks[0][0]])
        if i == 2:
            assert right > 4 * left
        if i == 6:
            assert left > 4 * right


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    cli = parser.parse_args().cli.resolve()
    scratch = ROOT / ".amp/in/orb-backup"
    scratch.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=scratch) as tmp:
        folder = Path(tmp)
        (folder / "samples.json").write_text(
            '{"samples":[{"name":"breath","file":"voice.flac","root":"A4","channels":"mono"}]}'
        )
        encode(folder, [round(8000 * math.sin(math.tau * 440 * i / RATE)) for i in range(FRAMES)])
        check_pitch(render(cli, folder, 'note("A3 A4 A5").s("breath")'))

        voice = 'note("A4 A5").s("breath")'
        piano = 's("piano_c4")'
        a, b = render(cli, folder, voice), render(cli, folder, piano)
        mix = render(cli, folder, f"{voice} + {piano}")
        assert max(a)[0] > 0.01 and max(b)[0] > 0.01
        error = max(abs(m - x - y) for frames in zip(mix, a, b) for m, x, y in zip(*frames))
        print(f"mix vs stems: max error {error:.3g}")
        assert error < 1e-6

        # One off-center impulse per eighth, increasing in amplitude with position.
        markers = [0] * FRAMES
        for position, amplitude in MARKERS:
            markers[position] = amplitude
        encode(folder, markers)
        slices = (
            's("breath*8").begin("0 0.125 0.25 0.375").end(0.75)'
            '.speed("1 -1 0.5 2").pan(sine.range(-0.8, 0.8))'
        )
        check_slices(render(cli, folder, slices))
        check_root_and_reopen(cli, folder)


if __name__ == "__main__":
    main()
