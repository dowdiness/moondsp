#!/usr/bin/env python3
"""Count the Cortex-M33 instructions of the #458 prototype voice per sample.

Builds voice-m33-count.mbt.txt against a copy of proto/float_voice (no other
moondsp package), compiles the generated C for the RP2350 as Sapling's Pico 2 H
firmware does (arm-none-eabi-gcc, -mcpu=cortex-m33 -mfloat-abi=softfp -O3, the
MoonBit flags), links it bare-metal with stub runtime calls, and runs it in
Unicorn (a QEMU-based CPU emulator), counting executed instructions between the
probe's markers. This is an instruction count, not a cycle count: the estimate
in voice.md multiplies it by cycles per instruction calibrated against the same
harness's parts that Sapling timed on the board, in the same firmware image
as the prototype parts (a serial log under board/, the SRAM one by default).

  uv run --with unicorn --with pyelftools \\
    docs/performance/float-study/voice-m33-count.py [board-log]
"""

import os
import re
import pathlib
import shutil
import subprocess
import sys
import tempfile

from elftools.elf.elffile import ELFFile
from unicorn import UC_ARCH_ARM, UC_HOOK_CODE, UC_MODE_MCLASS, UC_MODE_THUMB, Uc
from unicorn.arm_const import UC_ARM_REG_R0, UC_ARM_REG_SP, UC_CPU_ARM_CORTEX_M33

ROOT = pathlib.Path(__file__).resolve().parents[3]
ENV = {**os.environ, "NEW_MOON_MOD": "0"}
FLAGS = [
    "-mcpu=cortex-m33", "-mthumb", "-mfloat-abi=softfp", "-mfpu=fpv5-sp-d16", "-O3",
    "-fwrapv", "-fno-strict-aliasing", "-ffp-contract=off", "-ffunction-sections",
]
STUBS = r"""
#include <stdint.h>
#include <stdlib.h>
struct obj { int32_t rc; uint32_t meta; };
const uint32_t *moonbit_layout_table;
__attribute__((noinline)) void fv_marker(int32_t b) { __asm__ volatile("" ::: "memory"); }
void moonbit_runtime_init(int argc, char **argv) { (void)argc; (void)argv; }
void moonbit_drop_object(void *p) { (void)p; }
void moonbit_eprintln(void *s) { (void)s; }
void moonbit_flush_cycles(void) {}
void moonbit_panic(void) { for (;;) {} }
static void *array(int32_t len, size_t width) {
  struct obj *o = malloc(sizeof(struct obj) + (size_t)len * width);
  o->rc = 1 << 5; o->meta = (uint32_t)len;
  return o + 1;
}
float *moonbit_make_float_array(int32_t len, float value) {
  float *a = array(len, 4);
  for (int32_t i = 0; i < len; i++) a[i] = value;
  return a;
}
void **moonbit_make_ref_array_raw(int32_t len) { return array(len, sizeof(void *)); }
static char heap[1 << 16]; static size_t top;
void *_sbrk(ptrdiff_t n) { void *p = heap + top; top += (size_t)n; return p; }
void _start(void) { extern int main(int, char **); main(0, 0); for (;;) {} }
"""
# Sapling's parts behind markers 101-103, timed on the board (µs per call, less
# an empty closure call) in the image whose log is read.
CALIBRATION = {101: "float_mul_add", 102: "float_sin_poly", 103: "osc_q32_f_poly"}
BOARD_LOG = ROOT / "docs/performance/float-study/board/2026-12-12-voice-sram-81a2ee8d.txt"
MHZ = 150.0
# Calls per calibration run; voice-m33-count.mbt.txt's `calls` must match.
CALLS = 1024


def board_times(log):
    """Each calibration part's mean µs per call over the log's rounds."""
    times = {}
    for name in CALIBRATION.values():
        values = [float(v) for v in re.findall(rf"bench part={name} us_per_call=(\S+)", log.read_text())]
        if not values:
            sys.exit(f"{log}: no {name} line")
        times[name] = sum(values) / len(values)
    return times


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


def build(tmp):
    module = tmp / "module"
    copy_packages(module)
    main = module / "main"
    main.mkdir()
    (main / "moon.pkg").write_text(
        'import {\n  "local/fvprobe/float_voice/study",\n  "moonbitlang/core/math",\n}\n\n'
        'options("is-main": true)\n'
    )
    shutil.copy(ROOT / "docs/performance/float-study/voice-m33-count.mbt.txt", main / "main.mbt")
    # The host link fails on the marker, which only the stubs define; the C is
    # written before that.
    subprocess.run(["moon", "-C", str(module), "build", "--release", "--target", "native"], env=ENV, capture_output=True)
    c = module / "_build/native/release/build/main/main.c"
    if not c.exists():
        sys.exit("moon did not generate main.c")
    stubs = tmp / "stubs.c"
    stubs.write_text(STUBS)
    elf = tmp / "probe.elf"
    subprocess.run(
        ["arm-none-eabi-gcc", *FLAGS, f"-I{pathlib.Path.home() / '.moon/include'}", "-nostartfiles",
         "--specs=nosys.specs", "-Wl,--gc-sections", "-Wl,-e,_start", str(c), str(stubs), "-o", str(elf)],
        check=True, capture_output=True,
    )
    return elf


def count(elf_path):
    elf = ELFFile(open(elf_path, "rb"))
    syms = {s.name: s["st_value"] for s in elf.get_section_by_name(".symtab").iter_symbols()}
    uc = Uc(UC_ARCH_ARM, UC_MODE_THUMB | UC_MODE_MCLASS)
    uc.ctl_set_cpu_model(UC_CPU_ARM_CORTEX_M33)
    uc.mem_map(0, 0x200000)
    for segment in elf.iter_segments():
        if segment["p_type"] == "PT_LOAD":
            uc.mem_write(segment["p_paddr"], segment.data())
    uc.reg_write(UC_ARM_REG_SP, 0x1F0000)
    marker = syms["fv_marker"] & ~1
    state = {"n": 0}
    events = []

    def hook(uc, address, size, _):
        state["n"] += 1
        if address == marker:
            value = uc.reg_read(UC_ARM_REG_R0)
            events.append((value, state["n"]))
            if value == 8:
                uc.emu_stop()

    uc.hook_add(UC_HOOK_CODE, hook)
    uc.emu_start(syms["_start"] | 1, 0x100000)
    return {a: b_n - a_n for (a, a_n), (_, b_n) in zip(events, events[1:])}


def main():
    log = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else BOARD_LOG
    times = board_times(log)
    with tempfile.TemporaryDirectory(prefix="float-voice-m33-") as tmp:
        spans = count(build(pathlib.Path(tmp)))
    empty = spans[100] / CALLS
    print(f"Calibration against {log.name} (instructions per call, less the empty closure call):")
    cpis = []
    for marker, name in CALIBRATION.items():
        us = times[name]
        instructions = spans[marker] / CALLS - empty
        cpi = us * MHZ / instructions
        cpis.append(cpi)
        print(f"  {name}: {instructions:.1f} instructions, {us:.4f} µs → {cpi:.2f} cycles per instruction")
    low, high = min(cpis), max(cpis)
    print("\nPrototype voice (instructions per 256-sample block):")
    rows = []
    for block in range(6):
        strike, render = spans[block], spans[50 + block]
        rows.append(strike + render)
        print(f"  block {block}: strike {strike}, render {render}, per sample {(strike + render) / 256:.1f}")
    for block in (6, 7):
        print(f"  block {block} (never struck): per sample {spans[block] / 256:.1f}")
    worst = max(rows) / 256
    print(
        f"\nWorst struck block: {worst:.1f} instructions per sample → "
        f"{worst * low / MHZ:.2f}–{worst * high / MHZ:.2f} µs per sample at {low:.2f}–{high:.2f} cycles per "
        f"instruction and {MHZ:.0f} MHz (estimate; tunings are prepared before the counted blocks)."
    )


if __name__ == "__main__":
    main()
