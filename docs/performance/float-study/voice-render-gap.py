#!/usr/bin/env python3
"""Time the #458 study voice on wasm-gc under Node, with and without V8 flags.

Builds voice-render-gap.mbt.txt against a copy of proto/float_voice and its
study package (as voice-codegen.py does), then runs each exported variant for
six rounds in one Node process per flag set. Prints microseconds per call:
one call is one 256-sample block of four voices (`*_4`) or one voice (`*_1`).
With --build-only it builds the module and stops (CI checks that it builds).
"""

import importlib.util
import pathlib
import shutil
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
# Loading voice-codegen.py would leave a __pycache__ in the checkout.
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("voice_codegen", HERE / "voice-codegen.py")
codegen = importlib.util.module_from_spec(spec)
spec.loader.exec_module(codegen)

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
for (const name of names) e[name](2000);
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
    with tempfile.TemporaryDirectory(prefix="float-voice-render-gap-") as tmp:
        module = pathlib.Path(tmp) / "module"
        codegen.copy_packages(module)
        main_dir = module / "main"
        main_dir.mkdir()
        exports = ", ".join(f'"{name}"' for name in VARIANTS)
        (main_dir / "moon.pkg").write_text(
            'import {\n  "local/fvprobe/float_voice",\n  "local/fvprobe/float_voice/study",\n}\n\n'
            f'options(\n  "is-main": true,\n  link: {{ "wasm-gc": {{ "exports": [{exports}] }} }},\n)\n'
        )
        shutil.copy(HERE / "voice-render-gap.mbt.txt", main_dir / "main.mbt")
        codegen.run("moon", "-C", str(module), "build", "--release", "--target", "wasm-gc")
        wasm = module / "_build/wasm-gc/release/build/main/main.wasm"
        if "--build-only" in sys.argv[1:]:
            print(f"built {wasm.name}")
            return
        for flags in FLAG_SETS:
            print(f"node {' '.join(flags) or '(default flags)'}")
            out = subprocess.run(
                ["node", *flags, "-e", RUNNER, str(wasm), ",".join(VARIANTS)],
                check=True, capture_output=True, text=True,
            ).stdout
            print(out)


if __name__ == "__main__":
    main()
