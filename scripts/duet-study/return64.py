#!/usr/bin/env python3
"""Calibrate the stereo energy return in an isolated MoonBit test module."""
import argparse
import shutil
import tempfile
from pathlib import Path

from run import HERE, ROOT, prepare, run, table


def calibration(module, out, target):
    source = "calibrate_return_test.mbt"
    shutil.copy(HERE / "calibrate-return.mbt.in", module / "dsp" / source)
    with tempfile.TemporaryFile(mode="w+") as stream:
        run(module, target, 0, stream, source)
        rows = [line.strip().split(",")[1:] for line in stream if line.startswith("CAL,")]
    if len(rows) != 68:
        raise ValueError("incomplete stereo calibration")
    table(out / "calibration.csv", "fs signal unit mean min max max_error", rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", choices=["native", "js", "wasm-gc"], default="native")
    args = parser.parse_args()
    scratch = ROOT / ".codex-runtime"
    scratch.mkdir(exist_ok=True)
    out = Path(tempfile.mkdtemp(prefix=f"return64-{args.target}.", dir=scratch))
    print(out, flush=True)
    with tempfile.TemporaryDirectory(dir=out) as temp:
        module = Path(temp)
        prepare(module)
        calibration(module, out, args.target)


if __name__ == "__main__":
    main()
