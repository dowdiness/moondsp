#!/usr/bin/env python3
"""Rebuild #670's checked paired performances in a fresh, ignored directory."""
import argparse
import array
import base64
import csv
import hashlib
import json
import math
import operator
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import wave

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
FS, FRAMES = 48000, 576000


def cases():
    yield "open", "duet_links(Open, false)"
    for name, flag in (("gentle", "false"), ("strong", "true")):
        for route, value in (("loop", "BothWays"), ("bright", "Bright"), ("level", "ByRms")):
            yield f"{name}-{route}", f"duet_links({value}, {flag})"
        yield f"{name}-fixed", f"fixed_mean({flag}, true)"
        yield f"{name}-baseline", f"fixed_mean({flag}, false)"
    yield "tail", "{ ..duet_links(BothWays, false), knee_hz: 220 }"
    yield "pilot", "{ ..fixed_duet(8, 7.5), knee_hz: 220, per_khz: 3, back: 24 }"
    # Two rejected ends of the sensitivity sweep, on the same score.
    for name, forward, back in (("light", 0.35, 12), ("limit", 50, 150)):
        yield name, f"{{ ..fixed_duet(8, 6.5), per_khz: {forward}, back: {back} }}"


def prepare(module):
    shutil.copy(ROOT / "moon.mod", module)
    for package in ["dsp", "pitch", "trig"]:
        shutil.copytree(ROOT / package, module / package)
    (module / ".mooncakes").symlink_to(ROOT / ".mooncakes", target_is_directory=True)
    # Only the disposable black-box test needs binary transport.
    pkg = module / "dsp/moon.pkg"
    marker = '"moonbitlang/core/debug",'
    pkg.write_text(pkg.read_text().replace(
        marker, marker + '\n  "moonbitlang/core/encoding/base64",\n  "moonbitlang/core/buffer",'))
    code = (HERE / "export.mbt.in").read_text()
    for name, links in cases():
        cmd = f'send_pair("{name}", {links})'
        code += f'\n///|\ntest "{name}" {{\n  {cmd}\n}}\n'
    (module / "dsp/duet_export_test.mbt").write_text(code)


def run(module, target, index, stream, source="duet_export_test.mbt"):
    result = subprocess.run(["env", "NEW_MOON_MOD=0", "moon", "test", "dsp/" + source,
                             "--target", target, "--index", str(index)], cwd=module, stdout=stream)
    stream.seek(0)
    if result.returncode:
        # Moon reports failed checks on stdout, next to the encoded audio.
        for line in stream:
            if "failed" in line or "FAILED" in line:
                print(line.rstrip()[:600], file=sys.stderr)
        result.check_returncode()


def table(path, columns, rows):
    with path.open("w", newline="") as f:
        writer = csv.writer(f, lineterminator="\n")
        writer.writerow(columns.split())
        writer.writerows(rows)


def read_audio(stream, path, monitor, frames=FRAMES):
    raw = b"".join(base64.b64decode(stream.readline().strip(), validate=True)
                   for _ in range(0, frames, 3072))
    if len(raw) != 4 * frames:
        raise ValueError(f"incomplete signal {path}")
    path.with_suffix(".f32le").write_bytes(raw)
    samples = array.array("f", raw)
    if sys.byteorder == "big":
        samples.byteswap()
    if not all(map(math.isfinite, samples)):
        raise ValueError(f"nonfinite {path}")
    if monitor:
        if max(map(abs, samples)) > 1:
            raise ValueError(f"clipping {path}")
        pcm = array.array("h", (round(y * 32767) for y in samples))
        if sys.byteorder == "big":
            pcm.byteswap()
        with wave.open(str(path.with_suffix(".wav")), "wb") as f:
            f.setparams((1, 2, FS, 0, "NONE", "uncompressed"))
            f.writeframes(pcm.tobytes())
    return samples


def take(stream, out, name, takes, cells):
    tag, actual, edit, *values = stream.readline().split()
    if tag != "TAKE" or name != actual:
        raise ValueError(f"expected {name}, got {tag} {actual}")
    a, b, knee, hz, rms, back, mean_a, mean_b = map(float, values)
    events = {}
    for row in stream:
        if row.strip() == "TICKS":
            break
        voice, cell, frame, velocity = row.split(",")
        frame, cell, velocity = int(frame), int(cell), float(velocity)
        events[voice, cell] = frame, velocity
        cells.append([name, voice, cell, frame, frame * 1000 / FS, velocity,
                      int(velocity > 0), int(voice == "A" and frame == int(edit))])
    if int(edit) != (events["A", 16][0] if name.endswith("-edit") else -1):
        raise ValueError(f"{name} missing or misplaced edit")
    speeds = [[], []]
    capped = [0, 0]
    drive = quiet = 0.0
    with (out / f"{name}-controls.csv").open("w") as f:
        f.write("first_frame,read_frame,a_rate,b_rate,a_phase,b_phase,a_rms,a_hz,b_rms,b_hz\n")
        for n in range(0, FRAMES, 48):
            row = stream.readline()
            end, ra, rb, pa, pb, ar, ah, br, bh = map(float, row.split(","))
            if end != n + 47:
                raise ValueError(f"{name} expected readout at {n+47}, got {end}")
            speeds[0].append(ra)
            speeds[1].append(rb)
            capped[0] += a + back * br >= 24
            forward = hz * (max(0, ah - knee) / 1000)
            capped[1] += b + forward + rms * ar >= 24
            drive += forward
            if ar < 0.001:
                quiet += forward
            f.write(f"{n},{row}")
    for speed, expected in zip(speeds, [mean_a, mean_b]):
        if abs(math.fsum(speed) / len(speed) - expected) > 1e-9:
            raise ValueError(f"{name} applied rate disagrees with held intervals")
    signals = {v: read_audio(stream, out / f"{name}-{v}", v in ("mix", "solo"))
               for v in ["a", "b", "mix", "solo"]}
    hits = [sum(key[0] == v and event[1] > 0 for key, event in events.items()) for v in "AB"]
    takes.append([name, edit, *values, *hits, *[f(s) for s in speeds for f in (min, max)],
                  *capped, quiet / drive if drive else None,
                  max(map(abs, signals["mix"])), max(map(abs, signals["solo"]))])
    return events, signals


def compare_cells(x, y, events, rows, cue=None):
    left, right = events[x], events[y]
    for voice, cell in sorted(left.keys() | right.keys()):
        before, v = left.get((voice, cell), (None, None))
        after, w = right.get((voice, cell), (None, None))
        kind = "hit" if (v or w) else "rest"
        if v is not None and w is not None and v != w and (voice, cell) != cue:
            raise ValueError(f"score changed at {voice} {cell}")
        delta = None
        if before is None:
            kind = "extra_" + kind
        elif after is None:
            kind = "missing_" + kind
        else:
            delta = after - before
        rows.append([x, y, voice, cell, kind, before, after, delta,
                     None if delta is None else delta * 1000 / FS])


def differences(stream, name, cue, plain, edit, first, waves):
    times = [("A", "edit", cue)]
    dry = {}
    for voice in "ab":
        tag, *fields = stream.readline().split()
        if tag != "FIRST" or len(fields) != 7:
            raise ValueError("missing propagation data")
        dry[voice] = int(fields[-1])
        for key, frame in zip("hz rms rate phase_after cell hit dry".split(), map(int, fields)):
            if frame != -1 and not cue <= frame < FRAMES:
                raise ValueError(f"{name} {voice} {key} changed at {frame}, cue {cue}")
            times.append((voice.upper(), key, frame))
    for voice, key, frame in sorted(times, key=lambda t: t[2] if t[2] >= 0 else FRAMES):
        first.append([name, voice, key, frame, frame * 1000 / FS if frame >= 0 else None,
                      (frame - cue) * 1000 / FS if frame >= 0 else None])
    for signal, left in plain.items():
        right = edit[signal]
        x, y = (memoryview(s).cast("B").cast("I") for s in (left, right))
        frame = next((i for i in range(FRAMES) if x[i] != y[i]), -1)
        if signal in dry and frame != dry[signal]:
            raise ValueError(f"{name} {signal} first raw difference {frame}, trace {dry[signal]}")
        peak = max(map(abs, map(operator.sub, left, right)))
        waves.append([name, signal, frame, peak])


def read_room(stream, out, name):
    for version in (name + "-solo", name):
        left, right = (read_audio(stream, out / f"{version}-{side}", False, 768000)
                       for side in ("left", "right"))
        if max(max(map(abs, left)), max(map(abs, right))) > 1:
            raise ValueError(f"{version} would clip")
        pcm = array.array("h", (round(s * 32767) for pair in zip(left, right) for s in pair))
        if sys.byteorder == "big":
            pcm.byteswap()
        with wave.open(str(out / f"{version}.wav"), "wb") as f:
            f.setparams((2, 2, FS, 0, "NONE", "uncompressed"))
            f.writeframes(pcm.tobytes())


def export_grooves(module, out, target):
    """Print both scores and B-only monitors from the same dry takes."""
    source = "groove_export_test.mbt"
    shutil.copy(HERE / "room.mbt.in", module / "dsp/room_export_test.mbt")
    shutil.copy(HERE / "groove.mbt.in", module / "dsp" / source)
    rows = []
    # Keep the buffered test output bounded to one performance per process.
    scores = ("ripple-plain", "ripple-edit", "night-plain", "night-edit")
    for index, name in enumerate(scores):
        with tempfile.TemporaryFile(mode="w+") as stream:
            run(module, target, index, stream, source)
            if stream.readline().split() != ["GROOVE", name, "768000"]:
                raise ValueError(f"missing performance {name}")
            for beat in range(32):
                row = stream.readline().strip().split(",")
                if len(row) != 8 or int(row[0]) != beat:
                    raise ValueError(f"{name} missing beat {beat}")
                rows.append([name, *row])
            for suffix in ("a", "b"):
                read_audio(stream, out / f"{name}-{suffix}", False, 768000)
            read_room(stream, out, name)
    table(out / "beats.csv", "take beat a_hz_at_20ms b_rms_at_200ms a0 a1 b0 b1 b2", rows)
    print(f"Verified four performances and their B-only monitors in {out}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", choices=["native", "js", "wasm-gc"], default="native")
    parser.add_argument("--groove", action="store_true", help="render two 120 BPM listening scores")
    args = parser.parse_args()
    target = args.target
    scratch = ROOT / ".codex-runtime"
    scratch.mkdir(exist_ok=True)
    prefix = "groove" if args.groove else "duet"
    out = Path(tempfile.mkdtemp(prefix=f"{prefix}-{target}.", dir=scratch))
    print(out, flush=True)
    events, cells, takes, shifts, first, waves = {}, [], [], [], [], []
    with tempfile.TemporaryDirectory(dir=out) as temp:
        module = Path(temp)
        prepare(module)
        if args.groove:
            return export_grooves(module, out, target)
        with tempfile.TemporaryFile(mode="w+") as stream:
            run(module, target, 0, stream)
            rows = [row[6:] for row in stream if row.startswith("PROBE ")]
            if len(rows) != 28:
                raise ValueError("incomplete calibration")
            (out / "detector.csv").write_text(
                "rate,signal,unit,mean,min,max,max_reference_error\n" + "".join(rows))
        for index, (name, _) in enumerate(cases(), 1):
            print(name, flush=True)
            x, y = name + "-plain", name + "-edit"
            with tempfile.TemporaryFile(mode="w+") as stream:
                run(module, target, index, stream)
                events[x], plain = take(stream, out, x, takes, cells)
                events[y], edit = take(stream, out, y, takes, cells)
                differences(stream, name, events[y]["A", 16][0], plain, edit, first, waves)
                compare_cells(x, y, events, shifts)
    for strength in ("gentle", "strong"):
        for cue, reference in (("plain", "baseline"), ("edit", "fixed")):
            compare_cells(f"{strength}-{reference}-{cue}", f"{strength}-loop-{cue}", events, shifts)
    table(out / "takes.csv", "take edit_frame base_a base_b knee_hz per_khz per_rms back mean_a mean_b "
          "hits_a hits_b min_a max_a min_b max_b capped_a capped_b quiet_fraction peak_mix peak_solo", takes)
    table(out / "cells.csv", "take voice cell frame ms velocity hit edit", cells)
    table(out / "shifts.csv", "before after voice cell kind frame0 frame1 frames ms", shifts)
    table(out / "first.csv", "pair voice signal frame ms since_edit_ms", first)
    table(out / "waves.csv", "pair signal first_bit_difference max_abs_error", waves)
    sources = [ROOT / "dsp" / f"{name}_test.mbt" for name in
               ("duet", "duet_reference", "duet_replay", "dry_meter", "control_meter", "pm_drum")]
    sources += [HERE / "run.py", HERE / "export.mbt.in"]
    metadata = dict(target=target, frames=FRAMES, sample_rate=FS, monitor_gain=0.70,
                    file_sha256={str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest()
                                 for p in sources},
                    readout_lag_ticks=0, smoothing_ms=12, rate_bounds=[2, 24],
                    brightness_power_floor=1e-12, control_window_ms=8,
                    initial_index_turns=0.44, cue_index_turns=1.35,
                    normalization=False, fade=False, seed=None, cue_cell=16,
                    phase_initial=48000, phase_units_per_cell=48000, read_hz=1000,
                    source=subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
                    compiler=subprocess.check_output(["env", "NEW_MOON_MOD=0", "moon", "version", "--all"],
                                                     cwd=ROOT, text=True).splitlines())
    (out / "run.json").write_text(json.dumps(metadata, indent=2) + "\n")
    files = sorted(out.iterdir())
    (out / "SHA256SUMS").write_text("".join(
        f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}\n" for p in files))
    print(f"Verified {len(takes)} takes in {out}")


if __name__ == "__main__":
    main()
