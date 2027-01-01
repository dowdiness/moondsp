"""Plays the notes of a moondsp render on an instrument of its own.

    python3 layer.py tide.jsonl tide.wav layer.wav mix.wav [--stagger-ms 23]

Reads the notes (.jsonl) and the sound (.wav) of one `moondsp` run, and writes its own layer and
the sum of both, sample for sample as long as the sound. Needs only Python 3.9 or later.
"""

import argparse
import array
import json
import math
import sys
import wave

RATE = 48000
# This instrument's own envelope. The notes say when a source note starts, and for how long its
# gate is open. That is not how long this layer should sound, so it does not use it.
RISE_SECONDS = 0.5
FALL_SECONDS = 4.0  # by 60 dB
DETUNE_CENTS = 7.0
GAIN = 0.008

TABLE_SIZE = 4096
TABLE = [
    sum(math.sin(2 * math.pi * k * i / TABLE_SIZE) / k**2 for k in range(1, 6))
    for i in range(TABLE_SIZE)
]


def read_notes(path):
    """The notes that have a pitch, as (sample, pitch), in the order they were played."""
    with open(path, encoding="utf-8") as lines:
        rows = [json.loads(line) for line in lines]
    return [(row["sample"], row["pitch"]) for row in rows if row["pitch"] is not None]


def staggered(notes, stagger):
    """Starts the notes of each chord `stagger` samples after each other, the lowest first.

    Those of a unison keep the order in which they were played.
    """
    started = []
    for sample, pitch in sorted(notes):
        voice = voice + 1 if started and sample == chord else 0
        chord = sample
        started.append((sample + voice * stagger, pitch))
    return started


def frequency(pitch):
    return 440.0 * 2.0 ** ((pitch - 69.0) / 12.0)


def add_note(mix, start, pitch):
    """Adds one note to the mono `mix`: two waves, a little above and below the pitch."""
    rise = int(RISE_SECONDS * RATE)
    length = rise + int(FALL_SECONDS * RATE)
    fall = 0.001 ** (1.0 / (FALL_SECONDS * RATE))
    steps = [
        frequency(pitch + side * DETUNE_CENTS / 100.0) * TABLE_SIZE / RATE
        for side in (-0.5, 0.5)
    ]
    table, size = TABLE, TABLE_SIZE
    low, high = 0.0, 0.0
    level = GAIN
    for i in range(min(length, len(mix) - start)):
        if i < rise:
            gain = GAIN * i / rise
        else:
            gain = level
            level *= fall
        mix[start + i] += gain * (table[int(low)] + table[int(high)])
        low = (low + steps[0]) % size
        high = (high + steps[1]) % size


def read_sound(path):
    """The samples of a 16-bit stereo file, left and right in turn."""
    with wave.open(path, "rb") as sound:
        shape = (sound.getnchannels(), sound.getsampwidth(), sound.getframerate())
        if shape != (2, 2, RATE):
            raise SystemExit(f"{path}: expected 16-bit stereo at {RATE} Hz, got {shape}")
        samples = array.array("h", sound.readframes(sound.getnframes()))
    if sys.byteorder == "big":
        samples.byteswap()
    return samples


def write_sound(path, samples):
    """Writes samples from -1 to 1 as 16-bit stereo. Louder ones are a mistake, not clipped."""
    peak = max(map(abs, samples), default=0.0)
    if peak > 1.0:
        raise SystemExit(f"{path}: the peak is {peak:.2f}, above full scale; lower GAIN")
    whole = array.array("h", (round(x * 32767) for x in samples))
    if sys.byteorder == "big":
        whole.byteswap()
    with wave.open(path, "wb") as sound:
        sound.setnchannels(2)
        sound.setsampwidth(2)
        sound.setframerate(RATE)
        sound.writeframes(whole.tobytes())


def main(args=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("notes")
    parser.add_argument("sound")
    parser.add_argument("layer")
    parser.add_argument("mix")
    parser.add_argument("--stagger-ms", type=float, default=0.0)
    given = parser.parse_args(args)
    piano = read_sound(given.sound)
    layer = [0.0] * (len(piano) // 2)
    for start, pitch in staggered(
        read_notes(given.notes), round(given.stagger_ms * RATE / 1000)
    ):
        add_note(layer, start, pitch)
    both = [x for x in layer for _ in range(2)]
    write_sound(given.layer, both)
    write_sound(given.mix, [a / 32768 + b for a, b in zip(piano, both)])


if __name__ == "__main__":
    main()
