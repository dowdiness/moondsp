#!/usr/bin/env python3
"""Generated-code check of the #458 stage B prototypes (proto/float_voice).

1. Cortex-M33 (RP2350): builds scripts/native_render_allocations, which runs
   both the prototypes and the unchanged Double voice parts of `dsp`, compiles
   its generated C with arm-none-eabi-gcc as Sapling's Pico 2 H firmware does
   (`-mfloat-abi=softfp`, `-O3`, MoonBit's `-fwrapv -fno-strict-aliasing
   -ffp-contract=off`) plus `-fno-inline`, so every function keeps its own
   body, and lists each function's library calls. Fails if a per-sample
   candidate calls a software double routine (`__aeabi_d*`, `__aeabi_f2d`,
   `__aeabi_?2d`), allocates, or uses a double-precision instruction.
2. wasm-gc and JS: copies the package's sources into a temporary module that
   imports no moondsp package, builds docs/performance/float-study/
   voice-probe.mbt.txt, and reads each candidate's function body: f32 versus
   f64 operations and allocations on wasm-gc, `Math.fround` and allocations
   in JS.

Run from the repository root with the MoonBit toolchain, arm-none-eabi-gcc
and objdump on PATH. Writes nothing in the checkout except moon's _build.
"""

import collections
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[3]
ENV = {**os.environ, "NEW_MOON_MOD": "0"}
PROBE = "scripts/native_render_allocations"
M33_FLAGS = [
    "-mcpu=cortex-m33",
    "-mthumb",
    "-mfloat-abi=softfp",
    "-mfpu=fpv5-sp-d16",
    "-O3",
    "-fno-inline",
    "-fwrapv",
    "-fno-strict-aliasing",
    "-ffp-contract=off",
    "-ffunction-sections",
]
PROTO = "5proto12float__voice"
# Functions on the per-sample path, by mangled suffix: the candidates, the
# STRIKE-shaped workload, and the binary32 comparison variants. moonc may
# inline any of them but the workload's tick into its callers.
PER_SAMPLE = (
    "8HitVoice4tick",
    "8HitVoice6render",
    "6OscQ3218tick__sine",
    "13sine__of__q32",
    "13sine__quarter",
    "16units__of__turns",
    "7StepQ3218from__turns__float",
    "4Ramp4tick",
    "7Segment4tick",
    "8Envelope4tick",
    "8Envelope5enter",
    "8Envelope8move__to",
    "12StepSmoother4tick",
    "12whole__units",
    "8OscFloat18tick__sine",
    "18read__phase__float",
    "15sine__of__turns",
    "9AdsrFloat4tick",
)
REQUIRED = ("8HitVoice4tick",)
# Core functions the candidates call per sample.
CORE = (
    "_M0MPC15float5Float5floor",
    "_M0MPC15float5Float5trunc",
    "_M0MPC15float5Float4ceil",
    "_M0MPC15float5Float7to__int",
)
# Production per-sample parts, printed for comparison.
BASELINE = (
    "3dsp10Oscillator22tick__waveform",
    "3dsp11read__phase",
    "3dsp14advance__phase",
    "4trig15sine__of__turns",
    "3dsp4Adsr4tick",
    "3dsp9ParamRamp4tickGRP39dowdiness7moondsp3dsp9PhaseStepE",
    "3dsp13ParamSmoother4tickGRP39dowdiness7moondsp3dsp9PhaseStepE",
    "3dsp9PhaseStepP39dowdiness7moondsp3dsp10Smoothable6toward",
    "3dsp10fold__step",
)
FORBIDDEN = re.compile(r"^(__aeabi_d|__aeabi_f2d|__aeabi_[il]2d|__aeabi_ul2d|malloc|moonbit_malloc|moonbit_make_)")


def run(*args, cwd=ROOT):
    return subprocess.run(args, cwd=cwd, env=ENV, check=True, capture_output=True, text=True).stdout


def m33(tmp):
    run("moon", "build", "--target", "native", "--release", "--quiet", PROBE)
    c = ROOT / "_build/native/release/build" / PROBE / "native_render_allocations.c"
    include = pathlib.Path.home() / ".moon/include"
    obj = tmp / "probe.o"
    run("arm-none-eabi-gcc", *M33_FLAGS, f"-I{include}", "-c", str(c), "-o", str(obj))
    dump = run("arm-none-eabi-objdump", "-dr", "--no-show-raw-insn", str(obj))
    functions = collections.OrderedDict()
    current = None
    for line in dump.splitlines():
        header = re.match(r"^[0-9a-f]+ <(.+)>:$", line)
        if header:
            current = header.group(1)
            functions[current] = []
        elif current and line.strip():
            functions[current].append(line)

    def summary(name):
        body = functions[name]
        insns = [l for l in body if re.match(r"\s+[0-9a-f]+:\s", l)]
        calls = collections.Counter(
            m.group(1)
            for l in body
            for m in [re.search(r"R_ARM_THM_(?:CALL|JUMP24)\s+(\S+)", l)]
            if m
        )
        f32 = sum(1 for l in insns if re.search(r"\tv\w+\.(?:f32|s32|u32)", l))
        f64 = sum(1 for l in insns if ".f64" in l)
        return len(insns), f32, f64, calls

    def short(name):
        return re.sub(r"^_M0[A-Z]+P\d+dowdiness7moondsp\d+", "", name).replace(PROTO, "")

    def table(title, names):
        print(f"\n{title}")
        print("| Function | Instructions | f32 VFP | f64 | Calls |")
        print("|---|---:|---:|---:|---|")
        for name in names:
            n, f32, f64, calls = summary(name)
            listed = ", ".join(f"{short(k)}×{v}" for k, v in sorted(calls.items())) or "none"
            print(f"| `{short(name)}` | {n} | {f32} | {f64} | {listed} |")

    candidates = [
        name
        for name in functions
        if (PROTO in name and any(s in name for s in PER_SAMPLE)) or name.startswith(CORE)
    ]
    baseline = [name for name in functions if "P39dowdiness7moondsp" in name and any(s in name for s in BASELINE)]
    table("Cortex-M33, per-sample candidates (-O3 -fno-inline)", candidates)
    table("Cortex-M33, unchanged Double parts of dsp (-O3 -fno-inline)", baseline)
    found = {s for s in PER_SAMPLE if any(s in name for name in candidates)}
    inlined = [s for s in PER_SAMPLE if s not in found]
    if inlined:
        print(f"\nInlined by moonc, checked inside their callers: {', '.join(inlined)}")
    failures = [f"not in the program: {s}" for s in REQUIRED if s not in found]
    for name in candidates:
        n, f32, f64, calls = summary(name)
        bad = [k for k in calls if FORBIDDEN.match(k)]
        if bad or f64:
            failures.append(f"{short(name)}: {', '.join(bad)}{' f64 instructions' if f64 else ''}")
    return failures


def bodies(text, start, end_line):
    """Function bodies by name: from a line matching `start` to `end_line`."""
    found = {}
    lines = text.splitlines()
    i = 0
    while i < len(lines):
        m = re.match(start, lines[i])
        if m:
            j = i + 1
            while j < len(lines) and not re.match(end_line, lines[j]):
                j += 1
            found[m.group(1)] = "\n".join(lines[i:j])
            # The line that ended this body may start the next one.
            i = j if j < len(lines) and re.match(start, lines[j]) else j + 1
            continue
        i += 1
    return found


WEB_PROTO = "7fvprobe12float__voice"


def web_short(name):
    return re.sub(r"^_M0\w*?7fvprobe12float__voice(?:5study)?", "", name)


def copy_packages(module):
    """proto/float_voice and its study package, without tests, into a module
    of their own: they need no other moondsp package."""
    package, study = module / "float_voice", module / "float_voice/study"
    study.mkdir(parents=True)
    for source_dir, target in ((ROOT / "proto/float_voice", package), (ROOT / "proto/float_voice/study", study)):
        for source in source_dir.glob("*.mbt"):
            if not source.name.endswith("_test.mbt"):
                shutil.copy(source, target)
    (module / "moon.mod").write_text('name = "local/fvprobe"\nversion = "0.1.0"\n')
    (package / "moon.pkg").write_text(
        'import {\n  "moonbitlang/core/double",\n  "moonbitlang/core/float",\n  "moonbitlang/core/math",\n}\n'
    )
    (study / "moon.pkg").write_text('import {\n  "local/fvprobe/float_voice",\n  "moonbitlang/core/math",\n}\n')


def web(tmp):
    module = tmp / "module"
    copy_packages(module)
    main = module / "main"
    main.mkdir()
    (main / "moon.pkg").write_text(
        'import {\n  "local/fvprobe/float_voice",\n  "local/fvprobe/float_voice/study",\n'
        '  "moonbitlang/core/math",\n}\n\noptions("is-main": true)\n'
    )
    shutil.copy(ROOT / "docs/performance/float-study/voice-probe.mbt.txt", main / "main.mbt")
    failures = []
    outputs = {}
    for target in ("native", "wasm-gc", "js"):
        outputs[target] = run("moon", "-C", str(module), "run", "main", "--release", "--target", target).strip()
    if len(set(outputs.values())) != 1:
        failures.append(f"backends disagree: {outputs}")
    print(f"\nProbe output on native, wasm-gc and JS: {outputs['native']}")
    run("moon", "-C", str(module), "build", "--release", "--target", "wasm-gc", "--output-wat")
    wat = next((module / "_build/wasm-gc/release/build/main").glob("*.wat")).read_text()
    funcs = bodies(wat, r"^\s*\(func \$(\S+)", r"^\s*\(func ")
    # moonc may inline any part except the voice's own tick, which the probe
    # calls through `render`; finding none means the name match broke.
    if not any(WEB_PROTO in n and "8HitVoice4tick" in n for n in funcs):
        failures.append("wasm-gc: HitVoice::tick not found; nothing was checked")
    print("\nwasm-gc, per-sample candidates that moonc kept as functions")
    print("| Function | f32 ops | f64 ops | f32↔f64 | allocations | calls |")
    print("|---|---:|---:|---:|---:|---|")
    for name, body in funcs.items():
        if WEB_PROTO not in name or not any(s in name for s in PER_SAMPLE):
            continue
        f32 = len(re.findall(r"\bf32\.(?!const)\w+", body))
        f64 = len(re.findall(r"\bf64\.(?!const)\w+", body))
        mixed = len(re.findall(r"f64\.promote_f32|f32\.demote_f64", body))
        allocs = len(re.findall(r"struct\.new|array\.new|gc\.malloc", body))
        calls = sorted(set(re.findall(r"call \$(\S+?)\)?\s", body)))
        calls = ", ".join(web_short(c) for c in calls) or "none"
        print(f"| `{web_short(name)}` | {f32} | {f64} | {mixed} | {allocs} | {calls} |")
        if f64 or mixed or allocs:
            failures.append(f"wasm-gc {name}: f64={f64} f32<->f64={mixed} allocations={allocs}")
    run("moon", "-C", str(module), "build", "--release", "--target", "js")
    js = next((module / "_build/js/release/build/main").glob("*.js")).read_text()
    funcs = bodies(js, r"^function (\S+)\(", r"^}$")
    if not any(WEB_PROTO in n and "8HitVoice4tick" in n for n in funcs):
        failures.append("js: HitVoice::tick not found; nothing was checked")
    print("\nJS, per-sample candidates that moonc kept as functions")
    print("| Function | Math.fround | allocations |")
    print("|---|---:|---:|")
    for name, body in funcs.items():
        if WEB_PROTO not in name or not any(s in name for s in PER_SAMPLE):
            continue
        fround = body.count("Math.fround")
        allocs = len(re.findall(r"\bnew \w|=\s*\[|\{\s*\w+:", body))
        print(f"| `{web_short(name)}` | {fround} | {allocs} |")
        if allocs:
            failures.append(f"js {name}: {allocs} allocations")
    return failures


def main():
    with tempfile.TemporaryDirectory(prefix="float-voice-codegen-") as tmp:
        tmp = pathlib.Path(tmp)
        failures = m33(tmp) + web(tmp)
    if failures:
        print("\nFAILED:")
        for failure in failures:
            print(f"  {failure}")
        sys.exit(1)
    print("\nOK: no software double, double instruction, conversion to double or allocation on the candidates' per-sample path.")


if __name__ == "__main__":
    main()
