#!/usr/bin/env python3
"""Render the #670 clock comparison, dynamics study and three listening scores."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import shutil
import subprocess
import tempfile

from detect import match
from run import FS, HERE, ROOT, compare_cells, prepare, read_audio, read_room, run, table

# Pair names, MoonBit score, route, quarter anchor, accent filter, return.
STUDY = [
    ("off", "reply_pattern", "NoReply", False, False, True),
    ("rms", "reply_pattern", "FollowRms", False, False, True),
    ("pulse", "reply_pattern", "Pulse", False, False, True),
    ("interval", "reply_pattern", "Interval", False, False, True),
    ("hybrid", "reply_pattern", "Hybrid", False, False, True),
    ("colour", "reply_pattern", "Colour", False, False, True),
    ("one-way", "reply_pattern", "Pulse", False, False, False),
]
MUSIC = [
    ("lanterns", "lanterns_score", "Hybrid", True, False, True),
    ("stones", "stones_score", "Interval", False, False, True),
    ("signals", "signals_score", "Pulse", True, True, True),
    ("break", "break_score", "Interval", False, False, True),
    ("signals-rms", "signals_score", "FollowRms", True, True, True),
    ("signals-all", "signals_score", "Pulse", True, False, True),
]
RING = [(name + "-ring", *args) for name, *args in MUSIC
        if name in ("lanterns", "stones", "signals", "signals-rms")]
COLUMNS = "read_frame a_rate b_rate a_phase b_phase a_rms b_rms a_hz b_hz a_pulse b_pulse a_interval_ms b_interval_ms"


def install(module, cases):
    shutil.copy(HERE / "room.mbt.in", module / "dsp/room_export_test.mbt")
    source = "reply_export_test.mbt"
    code = (HERE / "reply.mbt.in").read_text()
    for name, score, route, anchor, accents, back, ring, edit in cases:
        flags = ", ".join(str(x).lower() for x in (edit, anchor, accents, back, ring, score != "reply_pattern"))
        code += f'\n///|\ntest "{name}" {{\n  send_reply("{name}", {score}(), {route}, {flags})\n}}\n'
    (module / "dsp" / source).write_text(code)
    return source


def read_touch(stream, out):
    rows = []
    for route in ("rms", "pulse", "hybrid"):
        for level in (0.60, 0.65):
            tag, name, start, gain, pulse, bell, drum = stream.readline().split()
            if (tag, name, int(start), float(gain)) != ("TOUCH", route, len(rows) * 96000, level):
                raise ValueError(f"unexpected stroke for {route} {level}")
            rows.append([name, start, gain, pulse, bell, drum])
    table(out / "touch.csv", "route bar_start velocity pulse_offset bell_offset drum_offset", rows)
    for stem in ("touch", "touch-solo"):
        read_audio(stream, out / stem, True)


def read_alignment(stream, out):
    rows = []
    for level in (0.60, 0.65, 0.70):
        for lead in range(48):
            tag, gain, offset, pulse, bell, drum, start, rms = stream.readline().split()
            if (tag, float(gain), int(offset)) != ("GRID", level, lead):
                raise ValueError(f"unexpected placement for {level} at {lead}")
            rows.append([gain, offset, pulse, bell, drum, start, rms])
    table(out / "alignment.csv",
          "velocity lead_frames pulse_offset bell_offset drum_offset bar_start rms_at_143", rows)
    for stem in ("alignment", "alignment-solo"):
        read_audio(stream, out / stem, True)


def read_take(stream, out, case, cells, onsets):
    name, score, *_, edit = case
    music = score != "reply_pattern"
    frames = 768000 if music else 576000
    if stream.readline().split() != ["TAKE", name, str(frames)]:
        raise ValueError(f"missing {name}")
    events = {}
    for line in stream:
        if line.strip() == "READS":
            break
        voice, i, n, v = line.split(",")
        events[voice, int(i)] = int(n), float(v)
        cells.append([name, voice, int(i), int(n), float(v), int(voice == "A" and int(i) == 16)])
    if events["A", 16][1] != (1 if edit else 0.1):
        raise ValueError(f"{name} wrong cue")
    controls = []
    with (out / f"{name}-clock.csv").open("w") as f:
        f.write("first_frame," + COLUMNS.replace(" ", ",") + "\n")
        for start in range(0, frames, 48):
            line = stream.readline()
            row = tuple(map(float, line.split(",")))
            if len(row) != 13 or not all(map(math.isfinite, row)) or row[0] != start + 47:
                raise ValueError(f"{name} invalid control read at {start}")
            controls.append(row)
            f.write(f"{start},{line}")
    for j, voice in enumerate("AB"):
        hits = [n for (v, _), (n, value) in events.items() if v == voice and value > 0]
        pulses = [(int(r[0]), r[j+5], int(r[j+11])) for r in controls if r[j+9]]
        for row in match(FS, hits, pulses):
            onsets.append([name, voice, *row])
    dry = [read_audio(stream, out / f"{name}-{v}", False, frames) for v in "ab"]
    read_audio(stream, out / f"{name}-mix", not music, frames)
    if music:
        read_room(stream, out, name)
    else:
        read_audio(stream, out / f"{name}-solo", True, frames)
    return events, controls, dry


def differences(pair, plain, edited, first):
    """Absolute read frames for measurements and first applied frames for rates."""
    events, controls, dry = plain
    other, changed, audio = edited
    cue = events["A", 16][0]
    if other["A", 16][0] != cue:
        raise ValueError(f"{pair} moved its own input")
    first.append([pair, "A", "accent", cue, 0])
    for j, voice in enumerate("AB"):
        x, y = (memoryview(s).cast("B").cast("I") for s in (dry[j], audio[j]))
        hit = [min(events[k][0], other[k][0]) for k in events.keys() & other.keys()
               if k[0] == voice and events[k][1] and events[k][0] != other[k][0]]
        times = {"dry": next((n for n in range(len(x)) if x[n] != y[n]), -1), "hit": min(hit, default=-1)}
        for col, field in enumerate(("rate", "phase", "rms", "hz", "pulse", "interval_ms")):
            idx = 1 + 2 * col + j
            # Both phases integrate one held rate for a whole control window.
            start = 0 if col < 2 else 47
            times[field] = next((k * 48 + start for k, (r, s) in enumerate(zip(controls, changed))
                                 if r[idx] != s[idx]), -1)
        for field, n in times.items():
            if n != -1 and n < cue:
                raise ValueError(f"{pair} {voice} {field} changed before the edit")
            first.append([pair, voice, field, n, (n - cue) * 1000 / FS if n >= 0 else None])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", choices=["native", "js", "wasm-gc"], default="native")
    parser.add_argument("--suite", choices=["touch", "music", "study", "all"], default="all")
    args = parser.parse_args()
    pairs = {"touch": [], "study": STUDY, "music": MUSIC, "all": MUSIC + RING + STUDY}[args.suite]
    cases = [(name + ("-edit" if edit else "-plain"), *params, name.endswith("-ring"), edit)
             for name, *params in pairs for edit in (False, True)]
    scratch = ROOT / ".codex-runtime"
    scratch.mkdir(exist_ok=True)
    out = Path(tempfile.mkdtemp(prefix=f"reply-{args.target}.", dir=scratch))
    print(out, flush=True)
    cells, onsets, first, shifts = [], [], [], []
    events = {}
    with tempfile.TemporaryDirectory(dir=out) as temp:
        module = Path(temp)
        prepare(module)
        if args.suite in ("touch", "all"):
            source = "touch_export_test.mbt"
            shutil.copy(HERE / "touch.mbt.in", module / "dsp" / source)
            for index, read in enumerate((read_touch, read_alignment)):
                with tempfile.TemporaryFile(mode="w+") as stream:
                    run(module, args.target, index, stream, source)
                    read(stream, out)
        if cases:
            source = install(module, cases)
        for i, case in enumerate(cases):
            name = case[0]
            print(name, flush=True)
            with tempfile.TemporaryFile(mode="w+") as stream:
                run(module, args.target, i, stream, source)
                take = read_take(stream, out, case, cells, onsets)
            events[name] = take[0]
            if not case[-1]:
                plain = take
            else:
                pair = name.removesuffix("-edit")
                differences(pair, plain, take, first)
                compare_cells(pair + "-plain", name, events, shifts, cue=("A", 16))
    columns = "before after voice cell kind frame0 frame1 frames ms"
    if cases:
        table(out / "takes.csv", "take score route anchor accents back ring edit", cases)
        table(out / "cells.csv", "take voice cell frame velocity cue", cells)
        table(out / "onsets.csv", "take voice status hit_frame read_frame rms interval_ms latency_frames", onsets)
        table(out / "first.csv", "pair voice signal frame since_cue_ms", first)
        table(out / "shifts.csv", columns, shifts)
    if args.suite == "all":
        tails = []
        for name, *_ in RING:
            for version in ("-plain", "-edit"):
                compare_cells(name.removesuffix("-ring") + version, name + version, events, tails)
        table(out / "tails.csv", columns, tails)
    metadata = dict(target=args.target, suite=args.suite, sample_rate=FS, read_hz=1000,
                    frames={"music": 768000, "study": 576000, "touch": 576000, "alignment": 576000},
                    lag_ticks=0, initial_rate=8, initial_phase=48000, phase_units_per_cell=48000,
                    dry_monitor_gain=0.62, room_tail_fade_ms=100, normalization=False, seed=None,
                    source=subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
                    compiler=subprocess.check_output(["env", "NEW_MOON_MOD=0", "moon", "version", "--all"],
                                                     cwd=ROOT, text=True).splitlines())
    if cases:
        metadata.update(edit_cell=16, velocities=[0.1, 1])
    if args.suite in ("touch", "all"):
        metadata.update(touch=dict(cell=0, velocities=[0.60, 0.65], fade_frames=192, bar_frames=96000),
                        alignment=dict(cell=0, velocities=[0.60, 0.65, 0.70], trimmed_leads=[34, 35],
                                       fade_frames=192, bar_frames=96000))
    (out / "run.json").write_text(json.dumps(metadata, indent=2) + "\n")
    files = sorted(out.iterdir())
    (out / "SHA256SUMS").write_text("".join(
        f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}\n" for p in files))
    print(f"Verified {args.suite} in {out}")


if __name__ == "__main__":
    main()
