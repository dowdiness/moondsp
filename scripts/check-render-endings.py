#!/usr/bin/env python3
"""Check how files end and loop, and that every example picks its own length, with a native moondsp CLI."""
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

FRAME = 4  # bytes of 16-bit stereo


def render(directory, score, *options, body):
    audio = directory / "sample.wav"
    notes = directory / "notes.jsonl"
    text = subprocess.check_output(
        [sys.argv[1], "-", "-o", audio, "-o", notes, *options], input=score, text=True,
    )
    assert "still not over" not in text
    rows = [json.loads(line) for line in notes.read_text().splitlines()]
    assert all(0 <= row["sample"] < body for row in rows)
    wav = audio.read_bytes()
    assert struct.unpack_from("<HHI", wav, 20) == (1, 2, 48000)
    pcm = wav[wav.index(b"data") + 8:]
    assert len(pcm) == body * FRAME or len(pcm) > body * FRAME and "--loop" not in options
    return pcm, rows


chords = (
    'chord("Bbmaj9 Am7 Dm9 Fmaj9 Bbmaj9 Am7 Gm9 C13").range("C3 E5")'
    '.spacing("drop2").voiceLead("common").slow(8).s("piano_c4").gain(0.19).room(0.24)'
)
pattern = f"bpm(96); {chords}"
boundary = (
    'song(bpm(120), section("a", 1, silence()), section("b", 1, s("bd")), '
    'part("first", "a"), part("next", "b"))'
)


def song(cycles):
    return f'song(bpm(96), section("piece", {cycles}, {chords}), part("all", "piece"))'


with tempfile.TemporaryDirectory() as tmp:
    dest = Path(tmp)
    kick, hit = render(dest, boundary, body=192000)
    assert [(r["sample"], r["sound"]) for r in hit] == [(96000, "bd")]
    assert not any(kick[:96000 * FRAME]) and any(kick[96000 * FRAME:])

    once, hits = render(dest, pattern, body=960000)
    # A song that ends has no next chord.
    ended, _ = render(dest, song(8), body=960000)
    thrice, played = render(dest, song(24), body=2880000)
    loop, looped = render(dest, pattern, "--loop", body=960000)

    # Passes of 94426.23 frames. The fade takes three and settling one, so the
    # loop is the frames from 377705 to 472132.
    odd = 's("bd hh").room(0.6).fadeIn(2.5)'
    odd_loop, odd_looped = render(dest, f"bpm(122); {odd}", "--loop", body=94427)
    on, _ = render(
        dest, f'song(bpm(122), section("a", 12, {odd}), part("p", "a"))', body=1133115,
    )

# The first frame of each pass: it starts at or after 48000 * 240 / 122 * n.
starts = [-(-48000 * 240 * n // 122) for n in range(12)]
assert [n for n in range(11) if on[starts[n] * FRAME:starts[n + 1] * FRAME] == odd_loop][0] == 4
assert len(odd_looped) == 2 and odd_looped[0]["sample"] == 0

one = 960000 * FRAME
assert once == ended
# A pattern played once rings on, without the chord that would come next.
assert once[:one] == thrice[:one] and once[one:] != thrice[one:len(once)]
assert max(abs(x) for x, in struct.iter_unpack("<h", once[one:])) > 3
assert len(hits) == 39 and [(r["sample"], r["pitch"]) for r in played[39:44]] == [
    (960000, pitch) for pitch in [57, 60, 62, 65, 70]
]
# A loop is what is heard when the pattern plays on, and starts no other notes.
assert loop == thrice[one:2 * one] and loop != once[:one]
assert looped == hits

# The cycles in one pass of each example that repeats. The others are songs.
passes = {"iter-and-ply": "4 cycles", "loop-cycle": "4 cycles", "overlay-groove": "2 cycles", "rests-and-gates": "cycle",
          "sidechain-pulse": "4 cycles", "sliced-mbira": "4 cycles"}


def length(score):
    return subprocess.check_output([sys.argv[1], score], text=True)


examples = sorted((Path(__file__).parents[1] / "examples").glob("*.mini"))
assert examples
with ThreadPoolExecutor(4) as pool:
    for score, report in zip(examples, pool.map(length, examples)):
        first = report.splitlines()[0]
        print(score.stem, first)
        if score.stem in passes:
            assert first.endswith(f" that repeats every {passes[score.stem]}.")
        else:
            assert ("no repeat found" if score.stem == "scramble" else "A song of ") in first
        played = "Only its first 8 cycles were played" if score.stem == "scramble" else "Played once, it lasts "
        assert f"\n{played}" in report
