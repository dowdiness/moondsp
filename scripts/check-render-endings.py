#!/usr/bin/env python3
"""Check attack boundaries and the Water Skipping export with a native moondsp CLI."""
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile


def render(directory, score, *options, frames, tail=0):
    audio = directory / "sample.wav"
    events = directory / "events.jsonl"
    output = subprocess.check_output(
        [sys.argv[1], "render", "-", "--format", "json", "--out", audio,
         "--events", events, *options],
        input=score, text=True,
    )
    report = json.loads(output)
    assert (report["frames"], report["tail_frames"]) == (frames, tail)
    assert report["seconds"] == frames / 48000
    rows = [json.loads(line) for line in events.read_text().splitlines()]
    assert len(rows) == report["stats"]["onsets"]
    assert all(0 <= row["sample"] < frames - tail for row in rows)
    wav = audio.read_bytes()
    assert struct.unpack_from("<HHI", wav, 20) == (3, 2, 48000)
    pcm = wav[wav.index(b"data") + 8:]
    assert len(pcm) == frames * 8
    return pcm, rows


boundary = (
    'song(bpm(120), section("a", 1, silence()), section("b", 1, s("bd")), '
    'part("first", "a"), part("next", "b"))'
)
chords = (
    'chord("Bbmaj9 Am7 Dm9 Fmaj9 Bbmaj9 Am7 Gm9 C13").range("C3 E5")'
    '.spacing("drop2").voiceLead("common").slow(8).s("piano_c4").gain(0.19).room(0.24)'
)
loop = f"bpm(96); {chords}"
# A finite arrangement has no next chord, even when playback continues.
once = f'song(bpm(96), section("piece", 8, {chords}), part("once", "piece"))'
with tempfile.TemporaryDirectory() as tmp:
    dest = Path(tmp)
    silent, tail_events = render(dest, boundary, "--cycles", "1", "--tail", "0.25",
                                 frames=108000, tail=12000)
    kick, preview_events = render(dest, boundary, "--cycles", "1", "--play-on", "0.25",
                                  frames=108000)
    assert tail_events == [] and not any(silent)
    assert [(r["sample"], r["sound"]) for r in preview_events] == [(96000, "bd")]
    assert not any(kick[:96000 * 8]) and any(kick[96000 * 8:])

    cut, hits = render(dest, loop, "--cycles", "8", frames=960000)
    sample, held = render(dest, loop, "--cycles", "8", "--tail", "2",
                          frames=1056000, tail=96000)
    preview, played = render(dest, loop, "--cycles", "8", "--play-on", "2",
                             frames=1056000)
    reference, _ = render(dest, once, "--play-on", "2", frames=1056000)

assert cut == sample[:len(cut)] == preview[:len(cut)]
assert sample == reference and sample != preview
decay = struct.iter_unpack("<f", sample[len(cut):])
assert max(abs(x) for x, in decay) > 0.0001
assert len(hits) == 39 and hits == held == played[:39]
assert [(r["sample"], r["pitch"]) for r in played[39:]] == [
    (960000, pitch) for pitch in [57, 60, 62, 65, 70]
]
