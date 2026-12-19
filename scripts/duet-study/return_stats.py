"""Read checked RETURN 64 traces. All statistics are offline, before the fade."""
import array
import csv
import math
from statistics import fmean, pstdev
import sys

from run import FS, table

CELL = FS * 1000


def rows(path):
    with path.open() as f:
        return list(csv.DictReader(f))


def first_change(folder, a, b, stem):
    def bits(name, side):
        path = folder / f"{name}{stem}-{side}.f32le"
        return memoryview(path.read_bytes()).cast("I")

    def first(side):
        x, y = bits(a, side), bits(b, side)
        return next((i for i, (u, v) in enumerate(zip(x, y)) if u != v), None)

    return min((n for n in map(first, "lr") if n is not None), default=-1)


def magnitudes(out, name, frames):
    peak = power = 0.0
    for side in "lr":
        data = array.array("f", (out / f"{name}-{side}.f32le").read_bytes()[:frames * 4])
        if sys.byteorder == "big":
            data.byteswap()
        peak = max(peak, max(map(abs, data)))
        power += math.fsum(y * y for y in data)
    return peak, math.sqrt(power / (2 * frames))


class Reading:
    def __init__(self, folder, name):
        self.name = name
        self.path = folder
        data = rows(folder / f"{name}-clock.csv")
        self.phase = [int(float(row["phase_units"])) for row in data]
        self.rate = [int(row["used_milli"]) for row in data]
        self.features = [[float(row[key]) for row in data]
                         for key in ("rms", "hz", "pulse", "interval_ms", "drive")]
        self.pulses = [int(row["read_frame"]) for row in data if int(row["pulse"])]
        self.events = {}
        for row in rows(folder / f"{name}-cells.csv"):
            cell, frame = int(row["cell"]), int(row["frame"])
            self.events[cell] = (frame, float(row["bass"]), float(row["bell"]))

    def summary(self, ms):
        frames = ms * 48
        speed = [v / 1000 for v in self.rate[:ms]]
        mean, sd = fmean(speed), pstdev(speed)
        phase = self.phase[ms - 1] / CELL
        if abs(phase - mean * ms / 1000) > 1e-10:
            raise ValueError(f"{self.name} inconsistent rate and phase")
        beat_errors = [abs(self.phase[i] / CELL - 8 * (i + 1) / 1000) for i in range(499, ms, 500)]
        notes = [n for n, x, y in self.events.values() if n < frames for v in (x, y) if v]
        hits = len(set(notes))
        displacements = [n - 6000 * cell for cell, (n, a, b) in self.events.items()
                         if n < frames and (a or b)]
        saturation = sum(v in (2, 24) for v in speed) / ms
        return [self.name, ms, phase, hits, len(notes), sum(t < frames for t in self.pulses),
                mean, min(speed), max(speed), sd, sd / mean, phase - 8 * ms / 1000,
                max(beat_errors), saturation, min(displacements), max(displacements),
                *magnitudes(self.path, self.name, frames)]


def compare(a, b, cut_ms, stems, shifts):
    ms = min(len(a.phase), len(b.phase))
    changes = []
    for cell in sorted(a.events.keys() | b.events.keys()):
        x, l, r = a.events.get(cell, (None, None, None))
        y, u, v = b.events.get(cell, (None, None, None))
        if x is not None and x >= ms * 48:
            x, l, r = None, None, None
        if y is not None and y >= ms * 48:
            y, u, v = None, None, None
        if x is not None and y is not None and (l, r) != (u, v):
            raise ValueError("comparison changed the score")
        if l or r or u or v:
            delta = y - x if None not in (x, y) else None
            shifts.append([a.name, b.name, cell, x, y, delta])
            if delta:
                changes.append((min(x, y), x, y))
    def different(x, y):
        return next((k for k, (r, s) in enumerate(zip(x, y)) if r != s), None)

    features = [None if k is None else k * 48 + 47
                for k in map(different, a.features, b.features)]
    error = [abs(x - y) for x, y in zip(a.phase, b.phase)]
    tick = different(a.rate, b.rate)
    # Different slopes from an equal phase first separate on the first
    # advance of that interval. The trace stores its last advance.
    if different(a.phase, b.phase) != tick:
        raise ValueError("phase and applied rates disagree")
    first = tick * 48 if tick is not None else None
    if cut_ms is not None and first != 48 * cut_ms:
        raise ValueError(f"invalid perturbation at {first}")
    # Linear within each millisecond, so the maximum lies on a boundary.
    last = max((k for k, e in enumerate(error) if e), default=-1)
    home = next((k + 1 for k, e in enumerate(error) if tick is not None and k > tick and not e), None)
    # Require 500 ms of evidence. A final equal beat alone cannot show recovery.
    settled = last + 2 if 0 <= last and last + 2 <= ms - 500 else None
    recovery = None
    if cut_ms is not None:
        first_beat = 500 * ((cut_ms + 20) // 500 + 1)
        recovery = next((t - cut_ms - 20 for t in range(first_beat, ms - 499, 500)
                         if not any(error[t - 1::500])), None)
    audio = [first_change(a.path, a.name, b.name, "")]
    audio += [first_change(a.path, a.name, b.name, s) if stems else None
              for s in ("-dry", "-echo", "-room")]
    return [a.name, b.name, ms, *features, first - 1 if first else None, first, first,
            *min(changes, default=(None, None, None)), len(changes),
            max(error) / CELL, (b.phase[ms - 1] - a.phase[ms - 1]) / CELL,
            home, settled, recovery, *audio]


def constant_controls(take):
    # Exact 8-second mean available only after the run. The old phase
    # must reach the integer cell before its hit, so round the frame up.
    frames = 8 * FS
    distance = take.phase[7999]
    for cell, (n, a, b) in take.events.items():
        if n < frames and (a or b):
            fixed = (cell * CELL * frames + distance - 1) // distance
            yield [take.name, cell, n, fixed, n - fixed]


def analyse(out, cases, pairs):
    takes = {name: Reading(out, name) for name, *_ in cases}
    stems = {name for name, *_, record in cases if record}
    summary, shifts, differences = [], [], []
    for take in takes.values():
        for ms in sorted({8000, len(take.phase)}):
            summary.append(take.summary(ms))
    for a, b, cut_ms in pairs:
        if a in takes and b in takes:
            differences.append(compare(takes[a], takes[b], cut_ms, a in stems and b in stems, shifts))
    table(out / "summary.csv",
          "take ms cells hit_frames notes pulses mean min max sd cv drift max_beat_error "
          "limit_fraction earliest_vs_8 latest_vs_8 peak rms", summary)
    table(out / "shifts.csv", "before after cell n0 n1 delta", shifts)
    table(out / "fixed-mean.csv", "take cell played constant delta",
          (row for take in takes.values() for row in constant_controls(take)))
    table(out / "differences.csv",
          "before after ms rms_read hz_read pulse_read gap_read drive_read decision_read rate_frame "
          "phase_frame first_hit n0 n1 moved max_abs_cells end_delta_cells first_equal_ms settled_ms "
          "beat_recovery_after_cut_ms mix dry echo room", differences)
