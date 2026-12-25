#!/usr/bin/env python3
"""Check how renders end, and that every example picks its own length, with a native moondsp CLI."""
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile


def render(directory, score, *options, body):
    audio = directory / "sample.wav"
    events = directory / "events.jsonl"
    output = subprocess.check_output(
        [sys.argv[1], "render", "-", "--format", "json", "--out", audio,
         "--events", events, *options],
        input=score, text=True,
    )
    report = json.loads(output)
    frames, tail = report["frames"], report["tail_frames"]
    assert frames - tail == body and not report["cut_ringing"]
    assert tail == 0 or "--cycles" not in options
    assert report["seconds"] == frames / 48000
    rows = [json.loads(line) for line in events.read_text().splitlines()]
    assert len(rows) == report["stats"]["onsets"]
    assert all(0 <= row["sample"] < frames - tail for row in rows)
    wav = audio.read_bytes()
    assert struct.unpack_from("<HHI", wav, 20) == (3, 2, 48000)
    pcm = wav[wav.index(b"data") + 8:]
    assert len(pcm) == frames * 8
    return pcm, rows


chords = (
    'chord("Bbmaj9 Am7 Dm9 Fmaj9 Bbmaj9 Am7 Gm9 C13").range("C3 E5")'
    '.spacing("drop2").voiceLead("common").slow(8).s("piano_c4").gain(0.19).room(0.24)'
)
loop = f"bpm(96); {chords}"
# A song that ends has no next chord.
once = f'song(bpm(96), section("piece", 8, {chords}), part("once", "piece"))'
boundary = (
    'song(bpm(120), section("a", 1, silence()), section("b", 1, s("bd")), '
    'part("first", "a"), part("next", "b"))'
)
with tempfile.TemporaryDirectory() as tmp:
    dest = Path(tmp)
    silent, none = render(dest, boundary, "--cycles", "1", body=96000)
    assert none == [] and not any(silent)
    kick, hit = render(dest, boundary, body=192000)
    assert [(r["sample"], r["sound"]) for r in hit] == [(96000, "bd")]
    assert not any(kick[:96000 * 8]) and any(kick[96000 * 8:])

    cut, hits = render(dest, loop, "--cycles", "8", body=960000)
    sample, held = render(dest, loop, body=960000)
    longer, played = render(dest, loop, "--cycles", "9", body=1080000)
    reference, _ = render(dest, once, body=960000)

assert cut == sample[:len(cut)] == longer[:len(cut)]
assert sample == reference and sample[len(cut):] != longer[len(cut):len(sample)]
decay = struct.iter_unpack("<f", sample[len(cut):])
assert max(abs(x) for x, in decay) > 0.0001
assert len(hits) == 39 and hits == held == played[:39]
assert [(r["sample"], r["pitch"]) for r in played[39:44]] == [
    (960000, pitch) for pitch in [57, 60, 62, 65, 70]
]

# The cycles in one pass of each example that repeats. The others are songs.
passes = {"iter-and-ply": 4, "loop-cycle": 4, "overlay-groove": 2, "rests-and-gates": 1,
          "sidechain-pulse": 4, "sliced-mbira": 4}


def length(score):
    report = subprocess.check_output([sys.argv[1], "render", score, "--format", "json"])
    return json.loads(report)["length"]


examples = sorted((Path(__file__).parents[1] / "examples").glob("*.mini"))
assert examples
with ThreadPoolExecutor(4) as pool:
    for score, chosen in zip(examples, pool.map(length, examples)):
        print(score.stem, chosen)
        if score.stem in passes:
            assert (chosen["choice"], chosen["pass"]) == ("one-pass", passes[score.stem])
        else:
            assert chosen["choice"] == ("no-repeat" if score.stem == "scramble" else "whole-song")
