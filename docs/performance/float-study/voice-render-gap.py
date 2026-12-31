#!/usr/bin/env python3
"""Time the #458 voice from `dsp`'s parts on wasm-gc under Node, with and
without V8 flags.

Builds scripts/float_study/render_gap, then runs each exported variant for
six rounds in one Node process per flag set, in the order of VARIANTS, the
order of the runs voice-dsp.md records. Prints microseconds per call: one call is
one 256-sample block of four voices (`*_4`) or one voice (`*_1`).
"""

import os
import pathlib
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[3]
PACKAGE = "scripts/float_study/render_gap"
VARIANTS = [
    "run_render_4",
    "run_inline_4",
    "run_render_4_same",
    "run_inline_4_same",
    "run_render_1",
    "run_sum_1",
]
FLAG_SETS = [[], ["--no-wasm-inlining"], ["--wasm-inlining-min-budget=2000"]]
RUNNER = """
const fs = require("node:fs");
const mod = new WebAssembly.Module(fs.readFileSync(process.argv[1]));
const e = new WebAssembly.Instance(mod, {}).exports;
const names = process.argv[2].split(",");
for (const name of names) {
  if (typeof e[name] !== "function") throw new Error(`no export ${name}`);
  e[name](2000);
}
for (let round = 0; round < 6; round++) {
  const row = [];
  for (const name of names) {
    const n = name.endsWith("_1") ? 80000 : 20000;
    const t0 = performance.now();
    e[name](n);
    row.push(`${name.slice(4)}=${((performance.now() - t0) * 1000 / n).toFixed(2)}`);
  }
  console.log(row.join("  "));
}
"""


def main():
    subprocess.run(
        ["moon", "build", "--release", "--target", "wasm-gc", "--quiet", PACKAGE],
        cwd=ROOT, env={**os.environ, "NEW_MOON_MOD": "0"}, check=True,
    )
    wasm = ROOT / "_build/wasm-gc/release/build/dowdiness/moondsp" / PACKAGE / "render_gap.wasm"
    for flags in FLAG_SETS:
        print(f"node {' '.join(flags) or '(default flags)'}")
        out = subprocess.run(
            ["node", *flags, "-e", RUNNER, str(wasm), ",".join(VARIANTS)],
            check=True, capture_output=True, text=True,
        ).stdout
        print(out)


if __name__ == "__main__":
    main()
