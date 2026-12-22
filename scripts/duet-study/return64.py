#!/usr/bin/env python3
"""Render and check the stereo return in an isolated MoonBit test module."""
import argparse
import array
import hashlib
import json
import math
import shutil
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

from return_stats import analyse
from run import FS, HERE, ROOT, prepare, read_audio, run, table


def calibration(module, out, target):
    source = "calibrate_return_test.mbt"
    shutil.copy(HERE / "calibrate-return.mbt.in", module / "dsp" / source)
    with tempfile.TemporaryFile(mode="w+") as stream:
        run(module, target, 0, stream, source)
        rows = [line.strip().split(",")[1:] for line in stream if line.startswith("CAL,")]
    if len(rows) != 68:
        raise ValueError("incomplete stereo calibration")
    table(out / "calibration.csv", "fs signal unit mean min max max_error", rows)


def controls(module, out, target, sweep, send, hinge):
    source = "return_sweep_test.mbt"
    shutil.copy(HERE / "return-sweep.mbt.in", module / "dsp" / source)

    def read(index, prefix):
        with tempfile.TemporaryFile(mode="w+") as stream:
            run(module, target, index, stream, source)
            return [line.strip().split(",")[1:] for line in stream if line.startswith(prefix)]

    if sweep:
        rows = read(0, "GAIN,")
        if len(rows) != 164:
            raise ValueError("incomplete gain scan")
        table(out / "gain.csv", "clock gain cells mean sd cv min max limited_ms", rows)
        answers = read(3, "ANSWER,")
        if len(answers) != 13 * 23:
            raise ValueError("missing delay answers")
        table(out / "cistern-offsets.csv", "gain cell call answer delta_vs_delay", answers)
    if send:
        path = [int(row[0]) for row in read(1, "PATH,")]
        columns = "edit echo room rms rate cell dry_vs_frozen room_vs_frozen"
        if len(path) != len(columns.split()):
            raise ValueError("missing send comparison")
        table(out / "feedback-path.csv", columns, [path])
    if hinge:
        rows = read(2, "HINGE,")
        if not rows or len(rows) % 3:
            raise ValueError("incomplete gesture comparison")
        table(out / "hinge-path.csv", "gesture read_frame rise pulse", rows)


# A performance uses one plan, instrument, score and initial state.
# Expressions live here only to generate the disposable MoonBit entry points.
def study():
    cases = []

    def add(name, expr, seconds=8, stems=False):
        cases.append((name, "reply_pattern", expr, seconds, stems))

    add("off", "ReturnPlan(gain=0)", 16)
    add("unplugged", "ReturnPlan(tap=Disconnected)")
    for tap in ("Dry", "Echo", "Room", "Wet"):
        add(tap.lower(), f"ReturnPlan(tap={tap})")
    for label, feature in (("level", "Loudness"), ("bright", "Brightness"), ("pulses", "Attack"),
                           ("interval", "Spacing"), ("hybrid", "Blend")):
        add(label, f"ReturnPlan(feature={feature})")
    add("issue-pulses", "{ ..ReturnPlan(feature=Attack), "
        "rule: AttackRule(past=0, low=0.018, high=0.043, gap_ms=120) }")
    add("legacy", "ReturnPlan(motion=Legacy)")
    add("anchor-depth", "ReturnPlan(motion=Anchored, gain=1.8)")
    add("anchor-cv", "ReturnPlan(motion=Anchored, gain=1.5)")
    add("mean", "{ ..ReturnPlan(gain=0), base: 9379 }")
    add("send", "{ ..ReturnPlan(), change_at: 96019 }", 16, True)
    for mode in ("Free", "Corrected", "Anchored"):
        for lag in (63, 0):
            name = mode.lower() + ("" if lag else "-now")
            expr = f"ReturnPlan(motion={mode}, lag={lag})"
            add(name, expr, 16, name == "free")
            add(name + "-cut", "{ .." + expr + ", cut_ms: 4000 }", 16)
    return cases


def music():
    for title, expr in [("joinery", "joinery_return()"), ("cistern", "cistern_return()"),
                        ("hinge", "hinge_return(20)"), ("hinge-19", "hinge_return(19)")]:
        score = title.split("-")[0] + "_score"
        yield title + "-off", score, "{ .." + expr + ", gain: 0 }", 16, True
        yield title, score, expr, 16, True


def knob():
    # Sensitivity is a test-local detector threshold scale. Stable and busy
    # plateaus are wide enough to choose by hand; 1.0 is the Hinge default.
    for name, expr in [
        ("hinge-knob-stable", "{ ..hinge_return(20), sensitivity: 0.70 }"),
        ("hinge-knob-light", "{ ..hinge_return(20), sensitivity: 0.90 }"),
        ("hinge-knob-normal", "{ ..hinge_return(20), sensitivity: 1.0 }"),
        ("hinge-knob-busy", "{ ..hinge_return(20), sensitivity: 1.03 }"),
        ("hinge-knob-live", "{ ..hinge_return(20), sensitivity: 0.8, "
         "knob_ms: 8000, knob: 1.03, restore_ms: 10000 }"),
    ]:
        yield name, "hinge_score", expr, 16, True
    for name, expr in [
        ("cistern-knob-stable", "{ ..cistern_return(), sensitivity: 0.05 }"),
        ("cistern-knob-mid", "{ ..cistern_return(), sensitivity: 0.2 }"),
        ("cistern-knob-busy", "{ ..cistern_return(), sensitivity: 1.0 }"),
    ]:
        yield name, "cistern_score", expr, 16, True


def alternatives():
    yield "joinery-loose", "joinery_score", "ReturnPlan(tap=Room, gain=3, lag=0, motion=Anchored)", 16, True
    yield "cistern-wide", "cistern_score", "{ ..cistern_return(), gain: 0.7 }", 16, True
    yield "cistern-fast", "cistern_score", "{ ..cistern_return(), gain: 1.5 }", 16, True
    yield "cistern-long", "cistern_score", (
        "{ ..cistern_return(), rule: { ..relative_rise(), gap_ms: 320, } }"), 16, True
    yield "hinge-hard", "hinge_score", "{ ..hinge_return(20), gain: 2 }", 16, True
    yield "hinge-easy", "hinge_score", (
        "{ ..hinge_return(20), rule: { ..relative_rise(), high: 0.045, } }"), 16, True


def install(module, cases):
    source = "return_export_test.mbt"
    code = (HERE / "return.mbt.in").read_text()
    for name, score, expr, seconds, stems in cases:
        command = f'export_return("{name}", {score}(), {expr}, {seconds * FS}, {str(stems).lower()})'
        code += f'\n///|\ntest "{name}" {{\n  {command}\n}}\n'
    (module / "dsp" / source).write_text(code)
    return source


def wav(out, name, stereo):
    # Common gain, last 100 ms only. Raw files and feedback never see this.
    end = len(stereo[0]) - 1
    samples = array.array("h")
    for n, pair in enumerate(zip(*stereo)):
        gain = 0.90 * min(1.0, (end - n) / 4800)
        for y in pair:
            if abs(gain * y) > 1:
                raise ValueError(f"{name} clips at {n}")
            samples.append(round(32767 * gain * y))
    if sys.byteorder == "big":
        samples.byteswap()
    with wave.open(str(out / f"{name}.wav"), "wb") as f:
        f.setparams((2, 2, FS, 0, "NONE", "uncompressed"))
        f.writeframes(samples.tobytes())


def read_take(out, stream, name, seconds, stems):
    frames = seconds * FS
    header = stream.readline().split()
    if len(header) != 4 or header[:3] != ["TAKE", name, str(frames)]:
        raise ValueError(f"missing {name}")
    tap = header[3]
    cells = []
    for line in stream:
        if line.strip() == "CONTROL":
            break
        cell, n, a, b = line.strip().split(",")
        if int(cell) != len(cells):
            raise ValueError(f"missing cell {name} {cell}")
        cells.append((cell, n, a, b))
    table(out / f"{name}-cells.csv", "cell frame bass bell", cells)
    phase = 0
    pending = None
    attacks = []
    with (out / f"{name}-clock.csv").open("w") as f:
        f.write("read_frame,used_milli,phase_units,rms,hz,pulse,interval_ms,drive,next_milli,tap\n")
        for n in range(47, frames, 48):
            line = stream.readline()
            row = tuple(map(float, line.split(",")))
            if len(row) != 9 or not all(map(math.isfinite, row)) or row[0] != n:
                raise ValueError(f"{name} invalid read at {n}")
            if pending is not None and row[1] != pending:
                raise ValueError(f"{name} did not apply the previous decision at {n - 47}")
            pending = row[8]
            phase += row[1] * 48
            if row[2] != phase or not 2000 <= row[1] <= 24000:
                raise ValueError(f"{name} invalid advance at {n}")
            if row[5]:
                attacks.append([n, row[3], row[4], int(row[6])])
            f.write(f"{line.rstrip()},{tap}\n")
    table(out / f"{name}-attacks.csv", "read_frame rms hz interval_ms", attacks)

    def pair(suffix):
        return [read_audio(stream, out / f"{name}{suffix}-{side}", False, frames) for side in "lr"]

    wav(out, name, pair(""))
    if stems:
        wav(out, name + "-dry", pair("-dry"))
        echo, room = pair("-echo"), pair("-room")
        wet = [array.array("f", (a + b for a, b in zip(x, y))) for x, y in zip(echo, room)]
        wav(out, name + "-wet", wet)
    if stream.readline().strip() != "END":
        raise ValueError(f"{name} incomplete export")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", choices=["native", "js", "wasm-gc"], default="native")
    suites = ["calibration", "study", "sweep", "music", "alternatives", "knob", "all"]
    parser.add_argument("--suite", choices=suites, default="all")
    parser.add_argument("--take", action="append", help="render a named take (repeat for a comparison)")
    parser.add_argument("--stems", action="store_true",
                        help="include dry, delay and room traces and dry/wet WAVs for every selected take")
    args = parser.parse_args()
    cases = study() if args.suite in ("study", "all") else []
    if args.suite in ("music", "all"):
        cases.extend(music())
    if args.suite in ("alternatives", "all"):
        cases.extend(alternatives())
    if args.suite == "knob":
        cases.extend(knob())
    if args.take:
        missing = set(args.take) - {c[0] for c in cases}
        if missing:
            parser.error("unknown take for this suite: " + ", ".join(sorted(missing)))
        cases = [c for c in cases if c[0] in args.take]
    if args.stems:
        cases = [(*case[:-1], True) for case in cases]
    scratch = ROOT / ".codex-runtime"
    scratch.mkdir(exist_ok=True)
    out = Path(tempfile.mkdtemp(prefix=f"return64-{args.target}.", dir=scratch))
    print(out, flush=True)
    names = [c[0] for c in cases]
    with tempfile.TemporaryDirectory(dir=out) as temp:
        module = Path(temp)
        prepare(module)
        if not args.take and args.suite in ("calibration", "all"):
            calibration(module, out, args.target)
        sweep = not args.take and args.suite in ("sweep", "all")
        controls(module, out, args.target, sweep, "send" in names, "hinge" in names)
        if cases:
            source = install(module, cases)
        for i, (name, _, _, seconds, stems) in enumerate(cases):
            print(name, flush=True)
            with tempfile.TemporaryFile(mode="w+") as stream:
                run(module, args.target, i, stream, source)
                read_take(out, stream, name, seconds, stems)
    if cases:
        table(out / "takes.csv", "take score plan seconds stems", cases)
        pairs = [(n[:-4], n, 4000) for n in names if n.endswith("-cut")]
        pairs += [("free", "send", None), ("mean", "free", None),
                  ("dry", "unplugged", None)]
        pairs += [("off", n, None) for n, *_ in study() if n != "off" and not n.endswith("-cut")]
        pairs += [(n, n[:-4], None) for n in names if n.endswith("-off")]
        pairs += [("hinge-19", "hinge", None), ("hinge-19-off", "hinge-off", None)]
        pairs += [(n.split("-")[0], n, None) for n, *_ in alternatives()]
        pairs += [("hinge-knob-stable", n, None) for n in
                  ("hinge-knob-light", "hinge-knob-normal", "hinge-knob-busy")]
        pairs += [("hinge-knob-live", "hinge-knob-stable", None),
                  ("cistern-knob-stable", "cistern-knob-mid", None),
                  ("cistern-knob-stable", "cistern-knob-busy", None)]
        analyse(out, cases, pairs)
    meta = dict(target=args.target, fs=FS, suite=args.suite, gain=0.90, fade_frames=4800,
                source=subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
                compiler=subprocess.check_output(["env", "NEW_MOON_MOD=0", "moon", "version", "--all"],
                                                 cwd=ROOT, text=True).splitlines())
    (out / "run.json").write_text(json.dumps(meta, indent=2) + "\n")
    (out / "SHA256SUMS").write_text("".join(
        f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}\n" for p in sorted(out.iterdir())))
    print(f"Verified {args.suite} in {out}")


if __name__ == "__main__":
    main()
