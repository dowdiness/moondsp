# Independent loops on one clock

On 2026-12-18 we checked the [transport](../../transport/README.mbt.md)
implementation for [#666](https://github.com/dowdiness/moondsp/issues/666).
Playback through `borrow_next_step()` made zero measured allocations on
native and WasmGC. The [step-hits instrument](../../examples/step_hits/step_hits.mbt)
uses the same path. A retained event can allocate on WasmGC.

We ran release builds on an AMD Ryzen 7 6800H under Linux x86-64
(WSL2) with MoonBit `1.0.0-rc2+ca74ebe6d`, GCC 13.3 and Node 24.14.1.
The RP2350 needs its own memory and timing measurements.

## Publishing edits

Each [editable loop](../../transport/steps.mbt) owns one table and a ring
of edited indices. A track owns one copy of the table for each pattern
bound to it. This lets several tracks open blocks independently and
keeps changes out of an unfinished block. Bookkeeping for a single
write, length change or rate change takes constant work. A track
catches up at the next block in at most `min(writes, capacity)` slot
copies. An idle cue can therefore cost one full copy when it returns.

For a controlled native comparison we changed only [Clip::sync](../../transport/steps.mbt)
in a temporary copy. It copied every slot whenever any write was pending.
The [benchmark](../../transport/sequencer_benchmark_test.mbt) changed one
slot before each of 375 blocks. Full copies took 11.64 µs, 22.96 µs and
17.70 ms for 16, 64 and 65,536 slots respectively. The last three rows
below show the same workload with the edit ring enabled.

### Initial timings

Each playback case rewinds a clock and runs one second of audio time,
375 blocks of 128 frames at 48 kHz and 120 BPM. Each entry is the
median of three run means, pinned to one CPU core. The table excludes
setup. The timing edit alternates a seven-step loop in sixteenths and
a sixteen-step loop in dotted eighths. All cases read every boundary,
including rests.

| One second of audio time | Native | WasmGC |
|---|---:|---:|
| One bar of sixteenths | 5.91 µs | 7.15 µs |
| Seven sixteenths | 6.50 µs | 7.82 µs |
| Seven dotted eighths | 6.48 µs | 7.80 µs |
| Change length and rate each block | 7.43 µs | 8.70 µs |
| Edit one of 16 slots each block | 7.93 µs | 9.76 µs |
| Edit one of 64 slots each block | 8.10 µs | 10.77 µs |
| Edit one of 65,536 slots each block | 8.17 µs | 10.76 µs |

The original single-track benchmark includes setup and reads retained
onsets. It ran against `c44c76b4` and the new API in three pairs per
target, reversing the order in the middle pair. Values are microseconds
per second of audio time.

| Workload | Native before | Native after | WasmGC before | WasmGC after |
|---|---:|---:|---:|---:|
| Four hits per bar | 5.56 | 6.88 | 7.76 | 7.48 |
| Sixteen hits per bar | 5.29 | 6.84 | 7.80 | 7.48 |
| One edit per block | 6.19 | 9.38 | 9.22 | 10.36 |
| Alternate two patterns | 6.08 | 7.60 | 9.54 | 9.22 |

The native medians increased by 1.32–3.19 µs per second of audio.
Editing a slot every block had the largest cost on both targets,
adding 3.19 µs on native and 1.14 µs on WasmGC. The other three
WasmGC medians fell by at most 0.32 µs. These short timings varied
across runs and exclude DSP, host scheduling and browser callbacks.

### Clock advances and step reads

After fixing the first sample following a skip, we compared ordinary
playback with the transport code in `819ccb41`. All three methods share
one [step reader](../../transport/track.mbt). It compares the distance
to the next step with the distance to the last sample before dividing.
At 48 kHz and 120 BPM, one second of sixteenths has eight boundaries
in 375 blocks. The first plays at offset zero. Only the other seven
need division to find their offsets. See the
[arithmetic checks](../../plans/003-transport-polymeter.md#arithmetic-checks).

We compared three pairs per target on one CPU core and reversed the
order in the middle pair. The values are median microseconds per second
of audio. The first row includes setup and reads retained hits. The other
rows use borrowed reads and exclude setup.

| One second of audio time | Native before | Native after | WasmGC before | WasmGC after |
|---|---:|---:|---:|---:|
| Four hits per bar | 7.16 | 6.67 | 9.00 | 8.04 |
| Seven sixteenths | 6.68 | 6.62 | 8.86 | 8.46 |
| Seven dotted eighths | 6.78 | 6.45 | 8.68 | 8.35 |
| Change length and rate each block | 7.60 | 6.83 | 10.10 | 9.90 |
| Edit one of 16 slots each block | 8.59 | 8.04 | 11.29 | 11.47 |
| Edit one of 64 slots each block | 9.00 | 7.99 | 12.73 | 12.59 |
| Edit one of 65,536 slots each block | 8.55 | 8.05 | 12.29 | 12.58 |

In the three editing cases, the native medians fell by 0.50–1.01 µs.
The WasmGC medians changed by −0.14 to +0.29 µs. These measurements
vary between runs, so compare the pairs within this table.

## Storage and allocation measurements

The [probe](../../scripts/render_allocations/polymeter.mbt) sets up a
seven-step pattern, an independent fill, a track and clock, rates and
preboxed optional doubles. It attaches a [display](../../transport/loop_view.mbt)
in a separate step. On WasmGC the display caches one read-only slice
per possible length. The slices share the editable storage. Ordinary
playback skips that cost entirely. Native constructs the slice directly.

| Reserved steps | Native bytes requested including display | WasmGC playback setup constructions | Extra WasmGC display constructions | Boundaries in 2,000 blocks |
|---:|---:|---:|---:|---:|
| 16 | 1,212 | 44 | 19 | 173 |
| 64 | 2,172 | 44 | 67 | 175 |
| 65,536 | 1,311,612 | 44 | 65,539 | 178 |

WasmGC construction counts measure executed instructions. Array storage
still scales with capacity. Native requested bytes include the entire
probe after runtime initialization. Neither column measures retained
heap size. Choose the smallest capacity that covers the instrument.

At 48 kHz and 1,000 BPM each block attempts a length change, changes
the rate when accepted, edits one slot, selects a cue when scheduled,
advances the clock and reads the playhead and display. The 16-step
case cycles through lengths −1 to 17, including both rejection cases.
Both readers produced the same boundary counts and checksums.

- The [WasmGC check](../../scripts/check-render-allocations.sh) measures
  setup, display attachment and the running loop separately. Edits,
  block publication, display and borrowed reads together made zero
  constructions at all three capacities. A retained `next_step()`
  made one construction per boundary. Substituting it in the strict
  1,000-block probe triggered the check with 88 constructions.
  The instrument, including edits and fills, added zero constructions
  from 1,000 to 2,000 blocks.
- The [native check](../../scripts/check-native-render-allocations.py)
  walked 148 roots and 185 reachable functions in generated release C,
  including the `EuclidMask` and `RandomStream` probes.
  It covers the complete [edit loop](../../scripts/native_render_allocations/main.mbt)
  for integers, enums, structs and preboxed doubles, including inlined
  operations. Inserting an allocator in a temporary copy of each of
  the four callers failed all four checks.
- A native foreign library built from the same probe used 128-frame
  blocks. A C driver wrapped `mi_malloc`, `mi_free`, `malloc` and `free`
  with GNU ld's `--wrap`. Setup took 23 requests in each fresh process.
  After resetting the counters, both readers made zero requests and
  zero frees over 2,000 blocks at all three capacities.

### Cortex-M33 cross-check

We compiled the native audit C with `arm-none-eabi-gcc` 13.2.1 and
`-Os -mcpu=cortex-m33 -mthumb -ffunction-sections -fdata-sections -fkeep-static-functions`.
We promoted the four `play_edits` symbols with `objcopy` and used them
as roots of a relocatable link with `--gc-sections`. The retained code
contained 6,369 bytes of text in total. Its call relocations included
integer division, conversion, reference counting, object drop and
panic. There was no allocator call. The size excludes setup, unresolved
runtime functions and the rest of the application.

Keep the cues and reusable payloads alive throughout playback. Dropping
a final native reference can free memory. Building tables, binding cues,
constructing boxed payloads, creating iterators and reading exact rational
phases fall outside the strict cross-target allocation check.

## Reproduce the repository checks

```sh
NEW_MOON_MOD=0 moon bench transport/sequencer_benchmark_test.mbt --release --target native
NEW_MOON_MOD=0 moon bench transport/sequencer_benchmark_test.mbt --release --target wasm-gc
scripts/check-native-render-allocations.py
scripts/check-render-allocations.sh
```
