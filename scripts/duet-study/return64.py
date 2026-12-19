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


def controls(module, out, target, sweep):
    source = "return_sweep_test.mbt"
    shutil.copy(HERE / "return-sweep.mbt.in", module / "dsp" / source)
    if sweep:
        with tempfile.TemporaryFile(mode="w+") as stream:
            run(module, target, 0, stream, source)
            rows = [line.strip().split(",")[1:] for line in stream if line.startswith("GAIN,")]
        if len(rows) != 164:
            raise ValueError("incomplete gain scan")
        table(out / "gain.csv", "clock gain cells mean sd cv min max limited_ms", rows)
    with tempfile.TemporaryFile(mode="w+") as stream:
        run(module, target, 1, stream, source)
        path = [int(line.split(",")[1]) for line in stream if line.startswith("PATH,")]
    columns = "edit echo room rms rate cell dry_vs_frozen room_vs_frozen"
    if len(path) != len(columns.split()):
        raise ValueError("missing send comparison")
    table(out / "feedback-path.csv", columns, [path])


# A performance uses one plan, instrument, score and initial state.
# Expressions live here only to generate the disposable MoonBit entry points.
def study():
    cases = []

    def add(name, expr, seconds=8, stems=False):
        cases.append((name, "reply_pattern", expr, seconds, stems))

    add("off", "ReturnPlan(gain=0)", 16)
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
    if stream.readline().split() != ["TAKE", name, str(frames)]:
        raise ValueError(f"missing {name}")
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
        f.write("read_frame,used_milli,phase_units,rms,hz,pulse,interval_ms,drive,next_milli\n")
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
            f.write(line)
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
    parser.add_argument("--suite", choices=["calibration", "study", "sweep", "all"], default="all")
    parser.add_argument("--take", action="append", help="render a named take (repeat for a comparison)")
    args = parser.parse_args()
    cases = study() if args.suite in ("study", "all") else []
    if args.take:
        missing = set(args.take) - {c[0] for c in cases}
        if missing:
            parser.error("unknown take for this suite: " + ", ".join(sorted(missing)))
        cases = [c for c in cases if c[0] in args.take]
    scratch = ROOT / ".codex-runtime"
    scratch.mkdir(exist_ok=True)
    out = Path(tempfile.mkdtemp(prefix=f"return64-{args.target}.", dir=scratch))
    print(out, flush=True)
    with tempfile.TemporaryDirectory(dir=out) as temp:
        module = Path(temp)
        prepare(module)
        if not args.take and args.suite in ("calibration", "all"):
            calibration(module, out, args.target)
        sweep = not args.take and args.suite in ("sweep", "all")
        if sweep or any(case[0] == "send" for case in cases):
            controls(module, out, args.target, sweep)
        if cases:
            source = install(module, cases)
        for i, (name, _, _, seconds, stems) in enumerate(cases):
            print(name, flush=True)
            with tempfile.TemporaryFile(mode="w+") as stream:
                run(module, args.target, i, stream, source)
                read_take(out, stream, name, seconds, stems)
    if cases:
        table(out / "takes.csv", "take score plan seconds stems", cases)
        names = [c[0] for c in cases]
        pairs = [(n[:-4], n, 4000, False) for n in names if n.endswith("-cut")]
        pairs += [("free", "send", None, True), ("mean", "free", None, False)]
        pairs += [("off", n, None, False) for n in names if n != "off" and not n.endswith("-cut")]
        analyse(out, names, pairs)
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
