"""Check the eight full performances from return64.py --suite music or all."""
import argparse
import csv
from pathlib import Path

# Both renders share a score. Keep the intended eight bars independently
# visible here. D is drum, B is bell, + is both, and . is a rest.
BARS = {
    "joinery": (
        "DBDBDBBDDBDBDBDB DBDBDBBDDBDBDBBD DBDBDBBDDBDBDBDB DBDBDBDBDBBBDBDD "
        "DBDBDBBDDBDBDBDB DBDBDBBDDBDBDBBD DBDBDBDBDBDBDBD+ DBDBDBDB+......."
    ),
    "cistern": (
        "B.B.D...B.B.D... B.B.D...B.B.D.D. B.B.D.B.B.B.D... B.B.D.D.B....... "
        "D.B.B.B.D.B.B.B. D.B.B.D.D.B.B.B. B.B.D.B.B.B.D.D. B.B.D...B......."
    ),
    "hinge": (
        "DBBD.BDBDBBD.BDB DBBD.BD......... DBBD.BDBDBBD.BDB DBBD.BDBDBBDBDDB "
        "DBBDDB.+DBBDDBDB DBBDDB.+DBBDDBDB DBBD.BDBDBBDBDDB DBBD.BDB+......."
    ),
}


def check(label, actual, expected):
    if actual != expected:
        raise ValueError(f"{label} expected {expected}, got {actual}")


def read_score(folder, name, stride):
    # Look at all cells, including rests. Compare onset displacements below
    # only at occupied cells, counting a simultaneous pair as one hit frame.
    frames, velocities = [], []
    with (folder / f"{name}-cells.csv").open() as f:
        for i, row in enumerate(csv.DictReader(f)):
            check(f"{name} row {i}", int(row["cell"]), i)
            frame = int(row["frame"])
            if i % stride == 0:
                check(f"{name} anchor {i}", frame, 6000 * i)
            frames.append(frame)
            velocities.append((float(row["bass"]), float(row["bell"])))
    check(f"{name} length", len(frames), 128)
    # A cell is read from the old phase. With a constant rate over each
    # millisecond we can locate every crossing by integer ceiling division.
    phase = cell = reads = 0
    expected_rate = 8000
    with (folder / f"{name}-clock.csv").open() as f:
        for reads, row in enumerate(csv.DictReader(f), 1):
            start = 48 * (reads - 1)
            check(f"{name} read {reads}", int(row["read_frame"]), start + 47)
            rate = int(row["used_milli"])
            check(f"{name} applied rate at {start}", rate, expected_rate)
            expected_rate = int(row["next_milli"])
            if not 2000 <= rate <= 24000:
                raise ValueError(f"{name} frame {start} invalid rate {rate}")
            due = cell * 48000000 - phase
            if due <= 47 * rate:
                if cell >= len(frames):
                    raise ValueError(f"{name} unexpected cell {cell} after frame {start}")
                n = start + max(0, (due + rate - 1) // rate)
                check(f"{name} crossing {cell}", frames[cell], n)
                cell += 1
            phase += 48 * rate
            check(f"{name} phase at {reads} ms", float(row["phase_units"]), phase)
            if reads % (125 * stride) == 0:
                check(f"{name} grid at {reads} ms", phase, reads * 384000)
    check(f"{name} control reads", reads, 16000)
    check(f"{name} crossings", cell, 128)
    return frames, velocities


def check_music(folder):
    hits = {}
    for name in ("joinery", "cistern", "hinge-19", "hinge"):
        stride = 2 if name == "joinery" else 4
        bars = BARS[name.split("-")[0]].replace(" ", "")
        frames, score = read_score(folder, name, stride)
        _, control = read_score(folder, name + "-off", 1)
        for i, (a, b) in enumerate(zip(score, control)):
            check(f"{name} velocities at {i}", a, b)
            drum, bell = a
            symbol = "D" if drum else "."
            if bell:
                symbol = "+" if drum else "B"
            check(f"{name} score at {i}", symbol, bars[i])
        hits[name] = {i: n for i, n in enumerate(frames) if any(score[i])}

    shifts = [n - 6000 * i for i, n in hits["joinery"].items() if i % 2]
    check("Joinery offbeats and range", (len(shifts), min(shifts), max(shifts)), (60, 29, 1868))

    calls = hits["cistern"]
    offsets = {i: n - calls[i - 2] - 9000 for i, n in calls.items() if i % 4 == 2}
    check("Cistern answers", len(offsets), 23)
    check("Cistern exceptions", {i: d for i, d in offsets.items() if d}, {2: 1496, 66: 1468})

    a, b = hits["hinge-19"], hits["hinge"]
    moved = {i: b[i] - a[i] for i in a if b[i] != a[i]}
    check("Hinge moved hits", list(moved),
          [66, 67, 71, 74, 75, 78, 79, 82, 83, 87, 90, 91, 94, 95, 98, 99])
    for i, delta in moved.items():
        magnitude = 1460 if i % 4 == 2 else 3022
        check(f"Hinge shift at {i}", delta, magnitude if i // 4 % 2 else -magnitude)
    for side in "lr":
        short = (folder / f"hinge-19-off-dry-{side}.f32le").read_bytes()
        long = (folder / f"hinge-off-dry-{side}.f32le").read_bytes()
        check(f"Hinge dry {side} bytes", len(short), 768000 * 4)
        check(f"Hinge dry {side} with longer send", len(long), len(short))
        if short != long:
            pos = next(i for i, (a, b) in enumerate(zip(short, long)) if a != b)
            raise ValueError(f"Hinge same dry {side} expected with feedback off, changed at {pos // 4}")
    print("Verified 8 performances, 60 delayed offbeats, 21 aligned answers and 16 moved hits.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    check_music(parser.parse_args().folder)
