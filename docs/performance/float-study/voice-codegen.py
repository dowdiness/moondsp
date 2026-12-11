#!/usr/bin/env python3
"""Generated-code check of the #458 stage B prototypes (proto/float_voice).

1. Cortex-M33 (RP2350): builds scripts/native_render_allocations, compiles its
   generated C with arm-none-eabi-gcc using MoonBit's firmware flags plus
   `-fno-inline`, then follows relocations from fixed per-sample roots. Every
   reachable function is checked for double instructions and every call target
   must be a reachable MoonBit function or an explicitly allowlisted float32 or
   runtime helper.
2. wasm-gc and JS: copies the package sources into a temporary module and
   follows calls from the same roots. wasm-gc checks f32/f64 operations and
   allocations; JS checks `Math.fround` counts and conservative allocation
   patterns only (not numeric precision).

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
ROOTS = (
    "8HitVoice4tick",
    "8HitVoice6render",
    "8HitVoice6strike",
    "6OscQ3218tick__sine",
    "12StepSmoother4tick",
    "12StepSmoother11set__target",
    "4Ramp4tick",
    "4Ramp11set__target",
    "8Envelope4tick",
    "8Envelope8gate__on",
    "8Envelope9gate__off",
    "7StepQ3218from__turns__float",
    "8OscFloat18tick__sine",
    "9AdsrFloat4tick",
)
# Missing helpers may be treated as inlined only when a listed caller is a
# scanned root. All other absent or renamed helpers are failures.
EXPECTED_INLINED = {
    "13sine__of__q32": ("6OscQ3218tick__sine",),
    "13sine__quarter": ("6OscQ3218tick__sine",),
    "16units__of__turns": ("6OscQ3218tick__sine", "7StepQ3218from__turns__float"),
    "7Segment5start": ("4Ramp4tick", "8Envelope4tick"),
    "7Segment4rest": ("4Ramp4tick", "8Envelope4tick"),
    "7Segment5value": ("4Ramp4tick", "8Envelope4tick"),
    "7Segment4tick": ("4Ramp4tick", "8Envelope4tick"),
    "10next__stage": ("8Envelope4tick",),
    "7Int3max": ("8Envelope4tick",),
    "12whole__units": ("12StepSmoother4tick",),
    "15sine__of__turns": ("8OscFloat18tick__sine",),
    "18read__phase__float": ("8OscFloat18tick__sine",),
}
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
# Runtime references are permitted only for refcount/GC bookkeeping, and
# explicitly enumerated float32 arithmetic/conversion helpers.
ALLOWED_CALLS = {
    "__aeabi_i2f", "__aeabi_ui2f", "__aeabi_f2iz", "__aeabi_f2uiz",
    "fabsf", "sqrtf", "floorf", "ceilf", "truncf",
    "moonbit_decref", "moonbit_incref", "moonbit_retain",
    "moonbit_release", "moonbit_refcount_inc", "moonbit_refcount_dec",
    "moonbit_panic",  # compiler-generated bounds-check failure path
}
ALLOWED_CALL_PREFIXES = ("__aeabi_f",)
CALL_RE = re.compile(r"call\s+\$([^()\s]+)")


def allowed_helper(target):
    return target in ALLOWED_CALLS or (
        target.startswith(ALLOWED_CALL_PREFIXES) and target != "__aeabi_f2d"
    )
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
        insns = [l for l in body if re.match(r"\s+[0-9a-f]+:\s+(?!R_)[a-z]", l)]
        calls = collections.Counter(
            m.group(1).split("+")[0]
            for l in body
            for m in [re.search(r"R_ARM_THM_(?:CALL|JUMP24)\s+(\S+)", l)]
            if m
        )
        f32 = sum(1 for l in insns if re.search(r"\tv\w+\.(?:f32|s32|u32)", l))
        f64 = sum(1 for l in insns if ".f64" in l)
        return len(insns), f32, f64, calls

    def short(name):
        if PROTO in name:
            name = name[name.index(PROTO):]
        return name.replace(PROTO, "")

    def table(title, names):
        print(f"\n{title}")
        print("| Function | Instructions | f32 VFP | f64 | Calls |")
        print("|---|---:|---:|---:|---|")
        for name in names:
            n, f32, f64, calls = summary(name)
            listed = ", ".join(f"{short(k)}×{v}" for k, v in sorted(calls.items())) or "none"
            print(f"| `{short(name)}` | {n} | {f32} | {f64} | {listed} |")

    roots, failures = resolve_roots(functions, PROTO)
    failures.extend(verify_expected_inlining(functions, PROTO, roots))
    reachable = follow_calls(roots, functions, summary)
    candidates = [n for n in functions if n in reachable]
    baseline = [name for name in functions if "P39dowdiness7moondsp" in name and any(s in name for s in BASELINE)]
    table("Cortex-M33, reachable per-sample functions (-O3 -fno-inline)", candidates)
    table("Cortex-M33, unchanged Double parts of dsp (-O3 -fno-inline)", baseline)
    allowed_seen = set()
    for name in candidates:
        _, _, f64, calls = summary(name)
        for target in calls:
            if target in functions and target in reachable:
                continue
            if allowed_helper(target):
                allowed_seen.add(target)
                continue
            failures.append(f"{short(name)}: unallowlisted call {target}")
        if f64:
            failures.append(f"{short(name)}: f64 instructions")
    print(f"\nAllowlisted Cortex-M33 helpers seen: {', '.join(sorted(allowed_seen)) or 'none'}")
    return failures

def resolve_roots(functions, namespace, suffixes=ROOTS):
    roots, failures = set(), []
    for suffix in suffixes:
        matches = [name for name in functions if namespace in name and suffix in name]
        if matches:
            roots.update(matches)
        elif suffix not in EXPECTED_INLINED:
            failures.append(f"root not in program: {suffix}")
    return roots, failures


def verify_expected_inlining(functions, namespace, roots):
    failures = []
    for suffix, callers in EXPECTED_INLINED.items():
        if any(namespace in name and suffix in name for name in functions):
            continue
        if not any(any(caller in root for root in roots) for caller in callers):
            failures.append(
                f"{namespace}: {suffix} absent without a scanned inlining caller"
            )
    return failures


def follow_calls(roots, functions, summary):
    reachable, pending = set(), list(roots)
    while pending:
        name = pending.pop()
        if name in reachable:
            continue
        reachable.add(name)
        for target in summary(name)[3]:
            target = target.split("+")[0]
            if target in functions and target not in reachable:
                pending.append(target)
    return reachable

def bodies(text, start, end_line):
    """Extract function bodies and stop at the next top-level form."""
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
            i = j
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
    failures, outputs = [], {}
    for target in ("native", "wasm-gc", "js"):
        outputs[target] = run("moon", "-C", str(module), "run", "main", "--release", "--target", target).strip()
    if len(set(outputs.values())) != 1:
        failures.append(f"backends disagree: {outputs}")
    print(f"\nProbe output on native, wasm-gc and JS: {outputs['native']}")
    run("moon", "-C", str(module), "build", "--release", "--target", "wasm-gc", "--output-wat")
    wat = next((module / "_build/wasm-gc/release/build/main").glob("*.wat")).read_text()
    # WAT top-level forms are indented two spaces; nested instructions are deeper.
    funcs = bodies(
        wat,
        r"^\s{0,2}\(func \$(\S+)",
        r"^\s{0,2}\((?:type|import|func|memory|table|global|export|start|elem|data|tag|custom)\b",
    )
    web_roots, missing = resolve_roots(funcs, WEB_PROTO)
    failures.extend(f"wasm-gc: {item}" for item in missing)
    failures.extend(verify_expected_inlining(funcs, WEB_PROTO, web_roots))
    reachable = follow_calls(web_roots, funcs, lambda n: (0, 0, 0, set(CALL_RE.findall(funcs[n]))))
    print("\nwasm-gc, reachable per-sample functions")
    print("| Function | f32 ops | f64 ops | f32↔f64 | allocations | calls |")
    print("|---|---:|---:|---:|---:|---|")
    for name in sorted(reachable):
        body = funcs[name]
        f32 = len(re.findall(r"\bf32\.(?!const)\w+", body))
        f64 = len(re.findall(r"\bf64\.(?!const)\w+", body))
        mixed = len(re.findall(r"f64\.promote_f32|f32\.demote_f64", body))
        allocs = len(re.findall(r"struct\.new|array\.new|gc\.malloc", body))
        calls = CALL_RE.findall(body)
        print(f"| `{web_short(name)}` | {f32} | {f64} | {mixed} | {allocs} | {', '.join(web_short(c) for c in calls) or 'none'} |")
        for target in calls:
            if target in funcs and target in reachable:
                continue
            if allowed_helper(target):
                continue
            failures.append(f"wasm-gc {name}: unallowlisted call {target}")
        if f64 or mixed or allocs:
            failures.append(f"wasm-gc {name}: f64={f64} f32<->f64={mixed} allocations={allocs}")
    run("moon", "-C", str(module), "build", "--release", "--target", "js")
    js = next((module / "_build/js/release/build/main").glob("*.js")).read_text()
    funcs = bodies(js, r"^function (\S+)\(", r"^}$")
    js_roots, missing = resolve_roots(funcs, WEB_PROTO)
    failures.extend(f"js: {item}" for item in missing)
    failures.extend(verify_expected_inlining(funcs, WEB_PROTO, js_roots))
    js_call = lambda n: (0, 0, 0, set(re.findall(r"\b([A-Za-z_$][\w$]*)\s*\(", funcs[n])))
    reachable = follow_calls(js_roots, funcs, js_call)
    print("\nJS, reachable per-sample functions (Math.fround and allocation patterns)")
    print("| Function | Math.fround | allocation patterns |")
    print("|---|---:|---:|")
    for name in sorted(reachable):
        body = funcs[name]
        fround = body.count("Math.fround")
        alloc_pattern = (
            r"\bnew\s+\w+"
            r"|\$make_array_len_and_init\s*\("
            r"|=>"
            r"|(?:^|[=(:,]|\breturn)\s*\[[^\]\n]*\]"
            r"|(?:^|[=(:,]|\breturn)\s*\{\s*[A-Za-z_$][\w$]*\s*:"
        )
        allocs = len(re.findall(alloc_pattern, body))
        print(f"| `{web_short(name)}` | {fround} | {allocs} |")
        if allocs:
            failures.append(f"js {name}: {allocs} allocation patterns")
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
    print("\nOK: reachable M33 and wasm-gc paths passed double-operation checks; JS passed its reachable-path allocation-pattern check.")


if __name__ == "__main__":
    main()
