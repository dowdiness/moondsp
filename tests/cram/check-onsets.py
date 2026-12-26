"""Check an onset log against the WAV of the same `--cycles` render."""
import json
import sys
from pathlib import Path

data = Path(sys.argv[1]).read_bytes()
audio = Path(sys.argv[2]).read_bytes()
assert data.endswith(b"\n") and b"\r" not in data
rows = [json.loads(line) for line in data[:-1].decode("utf-8").split("\n")]
# 32-bit float stereo, with no ring after the score.
frames = (len(audio) - audio.index(b"data") - 8) // 8
for seq, row in enumerate(rows):
    assert row["seq"] == seq
    assert "type" not in row and "sample_rate" not in row and "schema" not in row
    assert isinstance(row["playback"], dict) and isinstance(row["layers"], list)
    assert row["part"] is None or isinstance(row["part"], dict)
    assert type(row["sample"]) is int and 0 <= row["sample"] < frames
    assert abs(row["seconds"] - row["sample"] / 48000) < 1e-12
    assert seq == 0 or rows[seq - 1]["sample"] <= row["sample"]

if sys.argv[3:] == ["dense"]:
    assert len(rows) == 512 and rows[0]["sample"] == 0 and rows[256]["sample"] == 24000
else:
    chord = [("note", "bd", 60)] + [("note", "pluck", p) for p in [60, 60, 64, 67]]
    expected = [(t, *tone) for t in [0, 48000] for tone in chord]
    expected.append((36000, "play", "piano_c4", 60.5))
    assert sorted((r["sample"], r["kind"], r["sound"], r["pitch"]) for r in rows) == sorted(expected)
