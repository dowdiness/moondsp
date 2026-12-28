# Where to put a callback in a DSP chain

For [#395](https://github.com/dowdiness/moondsp/issues/395), **keep concrete
ticks as the default**. A local typed chain is a reasonable experiment for
repeated serial wiring. No universal trait or production change follows
from these results. With the same arithmetic, nested callbacks took
longer than direct ticks in every 128-frame comparison. Moving dispatch
to the outer boundary helped PM but hurt some other paths. Code size,
live storage and simplicity also matter for a single instrument.

## Protocol

The [authoring trials](../development/2026-12-19-dsp-composition-trials.md)
and the [probe](../../scripts/bench-composition/run.sh) use the
[same source](../../dsp/candidate_stages_test.mbt). The driver specializes
on each complete stage. Each release library links one
[concrete path](../../scripts/bench-composition/paths.txt). The columns use this order.

* D uses a concrete struct with direct calls.
* G composes the same ready children as `Chain[A,B]`.
* F captures a tick and reset function at each leaf and again at each join.
* W wraps one entire G in a single pair of callbacks. This follow-up
  isolates dispatch placement. It still uses a typed chain internally.

Reject a semantic mismatch, broken independent state or observed render
allocation first. Compare surviving forms within target and workload.
Keep direct where variation or authoring tradeoffs leave no clear win.
The unapproved 1.10× suggestion for Pico plays no part in this decision.

Base `62bc3362` with these local sources. Ryzen 7 6800H in WSL2 x86-64,
8 logical CPUs, moon 454d7df, moonc ca74ebe6d, legacy C backend with
GCC 13.3 `-O3 -ffp-contract=off -fwrapv -fno-strict-aliasing`, Binaryen
125, Node 24.14.1. One voice at 48 kHz. Each sweep processes 262,144
signed inputs of period 257 into a separate output. Each buffer holds
1,048,576 bytes of Float payload. This offline working set allows all
samples to be checked and differs from a device's short audio buffers.
Reset before a sweep, no changes within it. No construction, comparison,
counter instrumentation or file I/O inside the timed region.

For each block size (128, 64, 256), four fresh Node processes run four
rounds, rotating which form runs first. Native uses a fresh process and
Wasm a fresh instance per round and form. Five warmups then five timed
sweeps give 80 observations per cell. Time one call for a complete sweep,
divide by block count. A second pass times each individual block after
two full scans of single calls. Keep all measurements, including outliers.
Single calls include timer noise and host crossings.

## What the host measured

Mean ± sample SD in µs per 128-frame block. Parentheses give the ratio
of means to direct on that target. Smaller is faster.

| Target | Path | direct | generic | function | wrapped |
|---|---|---|---|---|---|
| native | echo | 0.640 ± 0.015 | 0.641 ± 0.012 (1.00×) | 0.700 ± 0.041 (1.09×) | 0.650 ± 0.017 (1.01×) |
| native | pole | 0.451 ± 0.011 | 0.451 ± 0.009 (1.00×) | 0.469 ± 0.012 (1.04×) | 0.485 ± 0.057 (1.07×) |
| native | phasor | 0.205 ± 0.010 | 0.205 ± 0.011 (1.00×) | 0.507 ± 0.019 (2.48×) | 0.444 ± 0.024 (2.17×) |
| native | pm | 1.068 ± 0.022 | 1.092 ± 0.057 (1.02×) | 1.736 ± 0.077 (1.63×) | 1.326 ± 0.028 (1.24×) |
| wasm-gc | echo | 0.753 ± 0.050 | 0.743 ± 0.044 (0.99×) | 0.909 ± 0.061 (1.21×) | 1.113 ± 0.066 (1.48×) |
| wasm-gc | pole | 0.254 ± 0.008 | 0.253 ± 0.007 (1.00×) | 0.484 ± 0.014 (1.91×) | 0.475 ± 0.012 (1.87×) |
| wasm-gc | phasor | 0.795 ± 0.024 | 0.794 ± 0.019 (1.00×) | 0.829 ± 0.026 (1.04×) | 0.883 ± 0.020 (1.11×) |
| wasm-gc | pm | 2.156 ± 0.040 | 2.046 ± 0.034 (0.95×) | 2.839 ± 0.068 (1.32×) | 2.333 ± 0.078 (1.08×) |

Ratios in **64 / 128 / 256** frame order. The raw CSV produced below
also reports all size-specific means, SDs, medians and maxima.

| Target | Path | generic | function | wrapped |
|---|---|---|---|---|
| native | echo | 1.000 / 1.001 / 1.002 | 1.101 / 1.093 / 1.080 | 1.017 / 1.014 / 1.017 |
| native | pole | 1.002 / 1.000 / 0.991 | 1.058 / 1.039 / 1.053 | 1.061 / 1.074 / 1.060 |
| native | phasor | 1.013 / 1.003 / 1.008 | 2.492 / 2.477 / 2.434 | 2.198 / 2.168 / 2.228 |
| native | pm | 1.020 / 1.023 / 1.019 | 1.587 / 1.626 / 1.614 | 1.224 / 1.242 / 1.246 |
| wasm-gc | echo | 0.972 / 0.987 / 0.988 | 1.274 / 1.208 / 1.198 | 1.494 / 1.479 / 1.459 |
| wasm-gc | pole | 0.998 / 0.996 / 1.003 | 1.893 / 1.905 / 1.935 | 1.863 / 1.870 / 1.899 |
| wasm-gc | phasor | 1.001 / 0.999 / 1.005 | 1.060 / 1.044 / 1.049 | 1.141 / 1.112 / 1.119 |
| wasm-gc | pm | 0.964 / 0.949 / 0.955 | 1.324 / 1.316 / 1.307 | 1.108 / 1.082 / 1.072 |

The two-sine PM path is the most interesting choice for instrument
authors. At 128, G/D ranged from 1.008–1.041 across four Native batches
and 0.940–0.959 on Wasm-GC. The typed form did not win on both. W
improved on F for PM, yet made the Wasm echo slower. Even if the outer
call is needed, place it deliberately and measure the actual signal path.
A separate full rebuild and rerun gave PM ratios G/F/W of
1.021/1.607/1.239 on Native and 0.960/1.330/1.078 on Wasm-GC.
All output words, allocation counts and measured sizes repeated.

### Timing tails

All entries here and in the storage table are **D / G / F / W** at
128 frames. The worst sweep is the largest average block time in one
sweep. The other columns cover 32,768 individual calls per cell, in µs.

| Target | Path | Worst sweep | p99 block | Observed max block |
|---|---|---|---|---|
| native | echo | 0.71 / 0.67 / 0.93 / 0.69 | 0.70 / 0.69 / 0.79 / 0.72 | 46.33 / 62.26 / 76.46 / 28.75 |
| native | pole | 0.49 / 0.49 / 0.50 / 0.89 | 0.79 / 0.48 / 0.54 / 0.53 | 81.27 / 17.58 / 31.45 / 50.37 |
| native | phasor | 0.25 / 0.25 / 0.58 / 0.57 | 0.28 / 0.30 / 0.81 / 0.54 | 14.98 / 17.92 / 60.46 / 30.60 |
| native | pm | 1.12 / 1.56 / 2.00 / 1.42 | 1.19 / 1.22 / 2.55 / 1.45 | 38.83 / 75.84 / 47.72 / 25.00 |
| wasm-gc | echo | 1.06 / 0.88 / 1.16 / 1.30 | 1.02 / 1.13 / 1.68 / 1.77 | 62.05 / 41.82 / 44.78 / 57.95 |
| wasm-gc | pole | 0.28 / 0.29 / 0.53 / 0.52 | 0.32 / 0.32 / 0.60 / 0.55 | 36.31 / 87.75 / 47.45 / 25.65 |
| wasm-gc | phasor | 0.87 / 0.84 / 0.96 / 0.92 | 0.98 / 0.98 / 1.13 / 1.04 | 58.30 / 48.34 / 57.80 / 33.22 |
| wasm-gc | pm | 2.29 / 2.13 / 3.05 / 2.58 | 2.41 / 2.25 / 3.07 / 2.54 | 31.25 / 47.86 / 40.67 / 1357.74 |

In the first pilot the Wasm host hit 220–261 µs at block 989 after
10 sweep calls. Changing Node's wrapper tiering budget to 500, 1000
and 1500 moved the PM spike to calls 500, 1000 and 1500 (249, 281
and 278 µs). Hence the separate call warmup. Other spikes remained,
including a 1,358 µs wrapped PM block. These are host observations,
unsuitable as deadline guarantees. Pinning to a single logical CPU gave
sweep SD above 10% of the mean in 17 of 96 cells. We retained that
sensitivity run separately and used normal scheduling for this table.

## Storage and generated code

For all 96 cells the cold sweep, reset and second sweep each counted
**zero** Native allocation calls or Wasm-GC constructors executed.
This includes the stage dispatch in each new probe. The production
audit scripts alone do not run the test stages. A separate positive
control stored one escaping `(Int32, Float)` per block. Both counters
reported exactly 2,048, 4,096 and 1,024 per sweep at 128, 64 and 256.

Native setup counts calls to the malloc family using the
[stereo probe wrappers](https://github.com/dowdiness/moondsp/blob/d315bc2e/scripts/bench-stereo/native.c). Live bytes
are the glibc usable-size increase after constructing the stage, excluding
already allocated input, output and runtime globals. Wasm setup counts
executed instructions from [normalized WAT](../../scripts/instrument-wasm-allocations.py).
GC bytes are unmeasured. Timings always use the original binary.
Code sizes include the common harness, GNU `size` text for the generated
object on Native and complete release module bytes for Wasm-GC.

| Target | Path | Setup | Live bytes | Code bytes |
|---|---|---|---|---|
| native | echo | 4 / 4 / 11 / 7 | 112 / 112 / 312 / 184 | 2134 / 2134 / 2830 / 2366 |
| native | pole | 2 / 2 / 9 / 5 | 48 / 48 / 248 / 120 | 1738 / 1754 / 2586 / 2130 |
| native | phasor | 3 / 3 / 10 / 6 | 72 / 72 / 272 / 144 | 2538 / 2538 / 3106 / 2698 |
| native | pm | 5 / 6 / 18 / 9 | 136 / 144 / 496 / 216 | 3418 / 3658 / 4138 / 3834 |
| wasm-gc | echo | 5 / 5 / 13 / 8 | Unmeasured | 1930 / 1951 / 2354 / 2162 |
| wasm-gc | pole | 2 / 2 / 10 / 5 | Unmeasured | 2281 / 2299 / 2693 / 2510 |
| wasm-gc | phasor | 5 / 5 / 13 / 8 | Unmeasured | 2207 / 2225 / 2637 / 2436 |
| wasm-gc | pm | 9 / 10 / 23 / 13 | Unmeasured | 2244 / 2333 / 2654 / 2544 |

* Generated C names `trial__block` specializations for the concrete
  stage, nested Chain or Callbacks. The direct and typed versions
  have no indirect dispatch in the compiled sample loop. GCC emitted
  identical relocatable `play` instruction bytes for D and G in echo,
  pole and phasor. PM used 1,274 and 1,273 bytes respectively, with
  an extra child object for G. These sizes exclude callees.
* The callback path has a native function-pointer call in `play`.
  In the PM WAT, F has three reachable `call_ref` sites in sample
  processing, one at entry and two in the reused join. W has one,
  D and G have none. These are static sites, not dynamic call counts.
  Functions take and return scalar f32 samples. The captured environments
  are constructed during setup. No per-sample box was observed.
  A reachable WAT `array.new_data` creates a message for an invalid
  missing stage. It did not execute on these valid inputs.

## Reproduce

From a prepared Linux/glibc checkout with GNU ld, GCC, Node 24.14.1,
Python 3 and the pinned MoonBit tools on PATH, run
`bash scripts/bench-composition/run.sh`. The printed local directory
contains `summary.csv`, `raw.jsonl`, the binary32 traces, build logs,
generated C, objects and plain and instrumented Wasm and WAT.
Inspect `objdump -dr --disassemble=play pm-generic/probe.o` in that
directory and follow the exported `play` in each `plain.wat`.
Each isolated build ignores only unused stages and constructors.
The regular [test suite](../development/2026-12-19-dsp-composition-trials.md)
checks the complete fixture with warnings denied.

After each sweep check finite output and a fingerprint of every word.
Compare full traces bit for bit after individual replay within target,
including across block sizes. The recorded Native and Wasm-GC traces
also matched each other and a separate scalar replay for all four
262,144-sample inputs. This comparison covers these inputs and builds.
No JS timing, listening, ARM cost, whole-engine load or real-time
guarantee is inferred.

No Pico 2 was available. For [#327](https://github.com/dowdiness/moondsp/issues/327),
first run D and G on RP2350 with the same steps, input and 48 kHz.
Use short fixed buffers and stream the comparison checksum. Start
with 128, repeat 64 and 256, then include control and output conversion.
Record firmware revision, compiler flags, flash, stack and RAM, allocations,
mean and worst callback, and underruns before deciding on device use.

## Derived decays and phase reads, 2026-12-22

[#396](https://github.com/dowdiness/moondsp/issues/396) rebuilds four direct
paths from [two updates and a counted life](../development/2026-12-22-dsp-derived-temporal.md).
`bash scripts/bench-composition/run.sh derived` applies the protocol above
to them: 48 kHz, two forms and so 40 sweeps per cell, a restrike every
6,000 frames so no frame is idle. Base `a2ce2cd2` with these local sources, same host and
tools as above, moonc ca74ebe6d.

Mean ± SD in µs per 128 frames, then the ratio of means.

| Target | Path | direct | derived | derived / direct |
|---|---|---:|---:|---:|
| Native | leaking decay (`Burst`) | 0.362 ± 0.017 | 0.457 ± 0.019 | 1.26 |
| Native | line (`Adsr`, level then tick) | 0.190 ± 0.009 | 0.164 ± 0.020 | 0.86 |
| Native | PM pair (two `Oscillator`s) | 1.061 ± 0.093 | 1.216 ± 0.040 | 1.15 |
| Native | whole hit (`PmDrum`) | 1.386 ± 0.048 | 1.488 ± 0.076 | 1.07 |
| Wasm-GC | leaking decay | 0.385 ± 0.012 | 0.475 ± 0.016 | 1.23 |
| Wasm-GC | line | 0.713 ± 0.055 | 0.280 ± 0.018 | 0.39 |
| Wasm-GC | PM pair | 2.576 ± 0.129 | 2.477 ± 0.183 | 0.96 |
| Wasm-GC | whole hit | 3.741 ± 0.261 | 2.949 ± 0.105 | 0.79 |

The line rows do not compare equal work. `Adsr` also carries four stages,
and the row reads its level before each tick to line the samples up.

Three temporary edits located the difference in the leaking decay and in the
Native PM pair. Each changed arithmetic, none changed the composition. The
other rows, including the whole hit, were not taken apart this way.

| Edit to the derived source | Path | Ratio before | Ratio after |
|---|---|---:|---:|
| Drop `feed * 0` from the decay | leaking decay, Native / Wasm-GC | 1.26 / 1.26 | 1.01 / 1.01 |
| Skip `trunc` below half a turn (kept) | PM pair, Native | 1.55 | 1.16 |
| Convert with the unchecked `%f32.to_i32` | PM pair, Native | 1.15 | 1.00 |

Setup, live bytes and code at 128 frames, direct / derived:

| Path | Native setup | Native live B | Native code B | Wasm-GC setup | Wasm-GC code B |
|---|---:|---:|---:|---:|---:|
| leaking decay | 2 / 3 | 48 / 72 | 1470 / 1766 | 2 / 3 | 2252 / 2480 |
| line | 4 / 3 | 128 / 72 | 2554 / 1622 | 5 / 3 | 2819 / 1524 |
| PM pair | 4 / 4 | 96 / 96 | 2410 / 2282 | 4 / 4 | 1816 / 1564 |
| whole hit | 8 / 11 | 208 / 280 | 4414 / 4934 | 8 / 11 | 3165 / 3154 |

Every cell counted zero allocations in the cold sweep, the reset and the
second sweep. Direct and derived traces matched bit for bit at 64, 128 and
256 frames, and their fingerprints matched across Native and Wasm-GC. The
largest single 128-frame call was 451 µs (Wasm-GC, direct PM pair). The
Wasm-GC hit ratio moved by 0.18 between batches of an earlier run, so treat
those ratios as noise-limited. No RP2350, JS timing or callback deadline was measured.
