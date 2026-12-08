# Measuring numeric types in DSP (Linux host, 2026-12-08)

**Halving buffer size did not halve processing time in this model.** At 48 kHz with 128-frame blocks, the all-f32 eight-voice chain took 29% less time than f64. But when phase and recursive state also used f32, sufficiently slow controls stopped updating altogether. Combining f32 buffers with f64 state prevented the stalls and saved memory, but did not speed up the chain itself.

This is a single-threaded, mono arithmetic model in C++. **These are not measurements of moondsp's MoonBit implementation, compiled graphs, AudioWorklet, CLAP, or an embedded board.** The rankings can change with the implementation, math functions, instruction set, cache, and buffer layout.

## Test conditions and reproduction

You need Linux, Python 3, and a GNU-compatible C++17 compiler. Run the following from the repository root:

```sh
python3 docs/performance/float-study/bench/run.py
# Use the path printed under Executable. By default, CSV files go in results/ next to the executable.
# "$host" error mixed fm 48000 1 192000 731  # if host is set to that path
```

The saved [run conditions](baseline/run.json), [individual timing trials](baseline/timing.csv), [waveform errors](baseline/precision.csv), and [edge cases](baseline/edges.csv) form the baseline for comparison. The f64 run is a control with the same inputs and measurement procedure, not a substitute for a reference waveform. Rerunning the benchmark does not overwrite the saved CSV files by default. Use `--out DIRECTORY` to choose the output directory.

| Mode | Signal, ring buffer, and mix | Phase / recursive filter and envelope state |
|---|---|---|
| f64 | double | double / double |
| f32 | float | float / float |
| mixed | float | double / double. Coefficients and sin also use double; signals are rounded to float at signal boundaries. |
| q32 | float | Unsigned Q0.32 addition / float. Increment calculations and sin inputs use float. |

`osc` generates a sine wave; `filter` is a one-pole low-pass filter (LPF) driven by noise; `env` uses a gate to switch between exponential attack and release. `delay` is a linearly interpolated 911.375-sample delay with feedback of 0.63. `pm` uses a 7.31 Hz sine to shift the readout phase by ±0.37 cycles. `fm` uses the same LFO to vary instantaneous frequency by ±70% and integrates it at every sample. `poly8` is a fixed chain: it applies an LPF and an envelope to each of eight voices at different frequencies, averages them, and feeds the result to a shared delay. Its measurements are not estimates obtained by adding up single-voice timings. Across sample rates, the delay length and gate interval were fixed in samples, not seconds.

### Timing and memory

The benchmark covered 44.1 / 48 / 96 kHz × 64 / 128 / 512 frames. Runs were pinned to one logical core. The test order was pseudorandomized each round, and each condition was initialized in a separate process. After an 8,192-frame warm-up, only the render of 524,288 frames was timed. Each result is the median of seven runs per condition. Inputs and frequencies were generated from a seed passed at runtime, and the output address was passed to a compiler memory barrier for each block. Outside the timed region, the sum of the last block was checked to be nonzero and identical across repetitions. Timing excludes initialization, allocation, reference waveform generation, and I/O. Compiler flags were `-O3 -fno-fast-math -ffp-contract=off`, with no LTO. Fast math or FMA on an embedded target should be treated as a separate test condition.

At 48 kHz with 128-frame blocks, in **ns per output frame** (lower is faster):

| Kernel | f64 | f32 | mixed | q32 |
|---|---:|---:|---:|---:|
| osc | 7.51 | 4.23 | 7.50 | 4.42 |
| filter | 2.87 | 2.99 | 2.85 | 2.89 |
| env | 2.98 | 2.95 | 3.02 | 2.95 |
| delay | 1.41 | 1.36 | 1.44 | 1.44 |
| pm | 20.27 | 10.88 | 20.58 | 11.52 |
| fm | 17.59 | 10.63 | 17.32 | 12.84 |
| poly8 | 94.94 | 67.78 | 104.54 | 77.12 |

Under the same conditions, the `poly8` test fixture occupied **50,512 / 25,272 / 25,424 / 25,272 B** for f64, f32, mixed, and q32, respectively. `fixture_bytes` adds `sizeof(Kernel)` to the capacities of the ring and output buffers in bytes. The structure includes the common 4,096-sample input (unused by poly8) and padding. The 2,048-sample ring alone goes from 16,384 B to 8,192 B; the output alone goes from 1,024 B to 512 B. This does not measure RSS, cache actually touched, allocator overhead, or RAM for the whole engine.

Measurements on the shared VM include outliers: under these conditions, the seven mixed poly8 runs ranged from 102.28 to 232.79 ns/frame. Each trial averages over a long render; these results do not measure per-block deadlines or worst-case latency. The filter does not use phase, so q32 and f32 perform the same calculation there. The small timing difference is not evidence of a speed difference.

### Precision (measured separately from timing)

At each sample rate, every sample was compared against a reference for four seconds from the initial state. The oscillator and PM references calculated phase directly from time. For FM, the identity `Σ sin(jw) = sin(nw/2) sin((n−1)w/2) / sin(w/2)` (j=0…n−1) provided an independent check on rounding during integration. The other references used the same recurrence in `long double` (64-bit significand on this host). These references capture rounding differences between types but cannot detect an error in the recurrence itself. `rms_error` and `peak_error` are in absolute amplitude units. The CSV also includes the RMS amplitude of the reference.

At 48 kHz, the FM RMS error was **1.69e−10** for f64, **1.43e−2** for f32, **1.45e−8** for mixed, and **5.26e−4** for q32. Phase differences become waveform differences over time. These numbers do not directly measure perceived sound quality or distortion ratio. The delay RMS error was 2.01e−8 for both f32 and mixed; neither mode uses double for the ring or interpolation.

To reveal stalls that are not obvious under normal conditions, the test compared ten seconds of updates starting at 0.5 with the closed-form solution. The table gives final values at 48 kHz.

| Test | Analytical value | f32 | mixed | q32 |
|---|---:|---:|---:|---:|
| Phase at 0.001 Hz [cycles] | 0.510000 | 0.500000 | 0.510000 | 0.509947 |
| 0.0002 Hz LPF, input 1 | 0.506244 | 0.500000 | 0.506244 | 0.500000 |
| Release with a 1,000-second time constant | 0.495025 | 0.500000 | 0.495025 | 0.500000 |

These are not representative patch settings. They are counterexamples chosen so that the increment is smaller than the spacing between floating-point values at the current state. Q0.32 handles wraparound well and resists phase stalls, but its frequency step is `sr / 2^32` Hz, and it does not address coefficient or envelope precision. Negative instantaneous frequencies, very high Q, subnormals, oscillator stability, prolonged silence, actual music, and listening tests are outside the scope of this study.

### Follow-up procedure on hardware (not yet performed)

1. Record the board, SoC and FPU (including hardware float/double support), clock, memory layout, toolchain, and math library. Build all four modes with the same optimizations and waveform generation method. Inspect the generated instructions and linker map for software double-precision calls, FMA, implicit promotions, and differences in RAM and flash usage.
2. Use the same seed, sample rate, block size, and initial values. Preallocate the ring and I/O buffers. Export the board's output and compare RMS and peak errors and edge-case results against the host reference. Transfer output in a separate run from the timing measurements.
3. At a fixed clock speed, calibrate the on-chip cycle counter (DWT CYCCNT on supported Cortex-M devices) and read it before and after each block. Measure normal I/O and DMA with interrupts enabled separately from arithmetic alone with interrupts disabled. The block deadline is `block / sr` seconds. Across multiple runs, record the median, p95, p99, maximum, number of missed deadlines, and underruns. Document measurement overhead, counter wraparound, cold and warm cache conditions, and any changes in temperature or clock speed.
4. Test the same predictions on representative patches in moondsp itself. Measure the stack high-water mark, static RAM, and preallocated ring and work buffers; verify that there are no additional allocations on the audio thread. Do not switch types based on host rankings alone: first check listening quality and long-run behavior, and confirm that both the required precision and deadline margin are met.
