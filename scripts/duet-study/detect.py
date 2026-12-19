#!/usr/bin/env python3
"""Score the private MoonBit attack detectors on two dry scores and held-out signals."""
import argparse
from collections import defaultdict
import math
from pathlib import Path
import shutil
from statistics import mean
import tempfile

from run import HERE, ROOT, prepare, run, table


def trials(stream):
    """Preserve trials without pulses and false alarms on unlabelled inputs."""
    key = None
    for line in stream:
        kind, *fields = line.split()
        if kind in ("INPUT", "RULE", "END") and key:
            yield key, hits, pulses
            key = None
        if kind == "INPUT":
            name, rate, frames = fields
            fs = int(rate)
            hits = []
        elif kind == "HIT":
            hits.append(int(fields[0]))
        elif kind == "RULE":
            rule, gain, *settings = fields
            key = (name, fs, rule, gain, *settings)
            pulses = []
        elif kind == "PULSE":
            frame, level, interval = fields
            n = int(frame)
            if not (0 <= n < int(frames) and n * 1000 // fs < (n + 1) * 1000 // fs):
                raise ValueError(f"{key} invalid control frame {n}")
            pulses.append((n, level, int(interval)))
        elif kind == "END":
            return
        else:
            raise ValueError(line)
    raise ValueError("incomplete detector export")


def match(fs, hits, pulses):
    """One-to-one, within 25 ms and strictly before the next labelled attack."""
    previous = None
    for n, _, interval in pulses:
        tick = (n + 1) * 1000 // fs
        if previous is not None and tick <= previous:
            raise ValueError(f"frame {n} at {fs} Hz repeats or reverses a pulse")
        gap = 0 if previous is None else tick - previous
        if interval != (gap if gap <= 1000 else 0):
            raise ValueError(f"frame {n} at {fs} Hz: got {interval} ms after gap {gap}")
        previous = tick
    j = 0
    for i, hit in enumerate(hits):
        while j < len(pulses) and pulses[j][0] < hit:
            yield "false", None, *pulses[j], None
            j += 1
        if (j < len(pulses) and (pulses[j][0] - hit) * 1000 <= 25 * fs
                and (i + 1 == len(hits) or pulses[j][0] < hits[i + 1])):
            yield "match", hit, *pulses[j], pulses[j][0] - hit
            j += 1
        else:
            yield "miss", hit, None, None, None, None
    for pulse in pulses[j:]:
        yield "false", None, *pulse, None


def pair_errors(rows, fs):
    """Keep a denominator for all adjacent hits, including broken pairs."""
    previous = None
    matched = False
    for status, hit, _, _, interval, _ in rows:
        if hit is not None:
            if previous is not None:
                if matched and status == "match" and interval:
                    yield abs(interval - (hit - previous) * 1000 / fs)
                else:
                    yield None
            previous = hit
        # A false alarm between two real attacks also breaks the interval.
        matched = status == "match"


def summary(rows, fs, errors):
    times = sorted(row[-1] * 1000 / fs for row in rows if row[0] == "match")
    missed = sum(row[0] == "miss" for row in rows)
    fp = len(rows) - len(times) - missed
    latency = (mean(times), times[math.ceil(0.95 * len(times)) - 1], times[-1]) if times else (None,) * 3
    valid = [e for e in errors if e is not None]
    return [len(times) + missed, len(times), missed, fp, *latency, len(errors), len(valid),
            mean(valid) if valid else None, max(valid, default=None)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", choices=["native", "js", "wasm-gc"], default="native")
    args = parser.parse_args()
    scratch = ROOT / ".codex-runtime"
    scratch.mkdir(exist_ok=True)
    out = Path(tempfile.mkdtemp(prefix=f"attacks-{args.target}.", dir=scratch))
    print(out, flush=True)
    details, scores = [], []
    groups = defaultdict(lambda: ([], []))
    with tempfile.TemporaryDirectory(dir=out) as temp, tempfile.TemporaryFile(mode="w+") as stream:
        module = Path(temp)
        prepare(module)
        source = "detection_export_test.mbt"
        shutil.copy(HERE / "detect.mbt.in", module / "dsp" / source)
        run(module, args.target, 0, stream, source)
        for key, hits, pulses in trials(stream):
            name, fs, rule, gain, *_ = key
            rows = list(match(fs, hits, pulses))
            errors = list(pair_errors(rows, fs))
            details.extend([*key, *row] for row in rows)
            scores.append([*key, *summary(rows, fs, errors)])
            group = "groove-" + name[-1] if name.startswith(("night-", "ripple-")) else "synthetic"
            events, gaps = groups[group, fs, rule, gain]
            events.extend(rows)
            gaps.extend(errors)
    if len(scores) != (11 * 2 + 8) * 4 * 4:
        raise ValueError(f"incomplete matrix: {len(scores)}")
    keys = "input fs detector gain past low high gap_ms"
    columns = "hits matched missed false_positives mean_ms p95_ms worst_ms"
    columns += " pairs tracked_pairs mean_abs_interval_error_ms worst_abs_interval_error_ms"
    table(out / "attacks.csv", keys + " status hit_frame read_frame rms interval_ms latency_frames", details)
    table(out / "trials.csv", keys + " " + columns, scores)
    table(out / "summary.csv", "group fs detector gain " + columns,
          ([*k, *summary(rows, k[1], gaps)] for k, (rows, gaps) in sorted(groups.items())))
    print(f"Scored {len(scores)} trials in {out}")


if __name__ == "__main__":
    main()
