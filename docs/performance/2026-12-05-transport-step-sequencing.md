# Transport step sequencing (#417)

The transport became the public package `transport`. For a repeating step
pattern on an embedded instrument, it gained `Sequencer[T]`, which steps
directly instead of querying a pattern. This record keeps the comparison
behind that choice, the prepared path's allocation count, the dependency
footprint, and the Player audits before and after.

Toolchain: moon 0.1.20261117, moonc v0.10.21. Host: x86-64 Linux (WSL2),
release builds. These are shared-workstation timings: compare rows within a
table, not across runs.

## Direct stepping against the pattern query

The workload is 48 kHz, 120 BPM, 128-frame blocks and a 16-step cycle with 4
or 16 hits. Each run plays one second (375 blocks). Both sides find the same
onsets: `transport/sequencer_benchmark_test.mbt` checks this before timing.

```sh
NEW_MOON_MOD=0 moon bench --release --target native -p dowdiness/moondsp/transport
NEW_MOON_MOD=0 moon bench --release --target wasm-gc -p dowdiness/moondsp/transport
```

| Per second of audio | native | wasm-gc |
|---|---:|---:|
| `Pat::query` + a per-onset conversion, 4 hits | 235.9 µs | 202.3 µs |
| `Pat::query` + a per-onset conversion, 16 hits | 364.5 µs | 308.4 µs |
| `Sequencer::next_onset`, 4 hits | 1.60 µs | 2.86 µs |
| `Sequencer::next_onset`, 16 hits | 1.59 µs | 2.78 µs |

Before the design was chosen, a throwaway probe compared four ways of finding
the same onsets. The table gives wasm-gc constructions per 128-frame block,
counted with `scripts/instrument-wasm-allocations.py` at N and 2N blocks.

| Representation | Constructions per block | Decision |
|---|---:|---|
| Pattern query per block, then `sample_at` per onset (4 / 16 hits) | 34.6 / 51.4 | Rejected for step patterns; the Player keeps it (#371) |
| Direct stepping through `sample_at(Rational(step, 16))` | 2.04 | Rejected: one `Rational` and one `Result` per step |
| Direct stepping, value returned as `Int64?` or by `raise` | 1.02 | Rejected: both box on wasm-gc |
| Direct stepping on an exact integer counter inside the transport | 0 | Accepted: `Sequencer` |

Returning a value together with an error constructs one object per call on
wasm-gc, whether the function returns a `Result`, an `Int64?` or raises.
Returning an error option and writing the value into a caller's `Ref[Int64]`
constructs nothing, and neither does an option of a one-field tuple struct
around a reference. #438 used the second: `Clock::reachable` returns a
`Reachable?` and `Clock::sample_at` converts a `Reachable` without failing
(see "One total conversion" below).

## The prepared path allocates nothing

`scripts/check-render-allocations.sh` runs each probe in
`scripts/render_allocations` at N and 2N blocks.

| Probe | What it renders | Constructions at 1000 / 2000 blocks |
|---|---|---:|
| `transport_steps` | A 64-step sequencer at 1000 BPM with a `Double` payload, no voice | 81 / 81 |
| `transport_struct_steps` | The same sequencer with a struct payload | 81 / 81 |
| `transport_hits` | `examples/step_hits`: a sequencer of hits restarting one `@dsp` voice | 56 / 56 |

The counts are setup only. The probe catches allocation: a sequencer that
re-wraps its stored `Double` payload in a new `Some` reported 560 and 1037
constructions. A struct payload re-wrapped the same way constructs nothing,
since an option of a reference type is a nullable reference.

## Dependency footprint

The transport imports `pattern` for `Rational`. The compiler drops unused
code: the generated C of a native program that runs a `Sequencer` contains no
`pattern` symbol and no `pattern` initializer. The program builds a 16-step
sequencer, plays 375 blocks and aborts unless the onset sum matches; it prints
nothing. Compiled for Cortex-M33 with
`arm-none-eabi-gcc -Os -mcpu=cortex-m33 -mthumb -ffunction-sections`, its
object holds 1150 B of `.text`. Its only allocator call (`moonbit_malloc`)
builds the step array and the sequencer. The MoonBit runtime library is not
counted. With a `println` of the sum instead, the object grew to 4054 B,
mostly the string builder.

Before the design, a throwaway probe that stepped on the clock directly and
printed its sum measured 1908 B of `.text` on the integer path. Converting each step through `Rational` added
244 B and linked `moonbit_malloc`. A step-only consumer pays for `pattern`
only in build time: `pattern`, `control`, `harmony`, `identity` and
`incr/types` compile, but do not link.

## Player audits

`scripts/audit-player-source-allocations.mjs` and
`scripts/audit-player-signal-allocations.mjs` ran on main `f7cb67d3` and on
this change. Every case rendered the same PCM hash and onset trace (rows and
field sums). Converting onsets and endpoints with `sample_at_into` removed the
scheduler's per-conversion `Result`.

| Case | Constructions, main | This change |
|---|---:|---:|
| source `tracked_pattern` / `text_pattern` | 869,520 | 869,120 |
| source `tracked_song` / `text_song` | 249,255 | 249,151 |
| signal `pattern` | 636,558 | 636,366 |
| signal `song` | 215,925 | 215,885 |
| signal `sine` / `cosine` | 280,839 | 280,775 |

The rest is the Player's per-block pattern query and per-onset work (#371,
#428).

## One total conversion (#438, #439, #440)

`Clock::sample_at` now converts a `Reachable` without an out-parameter. The
render probes are unchanged, all equal at N and 2N, and the four
`scripts/player_allocations` cases still construct nothing per block. The
Player audits against main `3c25362b` rendered the same PCM hashes and onset
traces in every case:

| Case | Constructions, `3c25362b` | This change |
|---|---:|---:|
| source `tracked_pattern` / `text_pattern` | 869,120 | 869,120 |
| source `tracked_song` / `text_song` | 249,151 | 249,124 |
| signal `pattern` | 636,366 | 636,366 |
| signal `song` | 215,885 | 215,858 |
| signal `sine` / `cosine` | 280,775 | 280,775 |

## Editing steps while playing (#441)

A `Steps[T]` holds two tables: the one edits write and the one a block reads.
`begin_block` copies the edits across, only after an edit, so the block being
read never changes under it. The sequencer no longer carries its place in the
steps from block to block: each block finds its first step from the clock (the
tick before the block's first sample, a floor division by the cycle and a
division by the step), so `play` can switch to steps of any length.

**Native.** `scripts/check-native-render-allocations.py` roots every
`Sequencer` and `Steps` method except the constructors and requires
`begin_block`, `next_onset` and `Steps::set` by their exact names. Its probe
edits a step every block and while onsets are unread, switches steps every 32
blocks, and plays `Int`, `Double`, struct and enum payloads. All 32 functions
are reached without an allocator call (`onset_offset` and `Steps::at` are
inlined). In the generated C, an `Int?` and an enum option are `int64_t`, a
`Double?` is a boxed `void*`, and a struct option is a nullable pointer. A
`Steps::set` that re-wrapped its `Double` payload made the check fail on
`moonbit_malloc`.

**wasm-gc.** `scripts/check-render-allocations.sh`, at main `0964a70a` and on
this change:

| Probe | What it renders | Constructions at 1000 / 2000 blocks, main | This change |
|---|---|---:|---:|
| `transport_steps` | A 64-step sequencer at 1000 BPM with a `Double` payload | 81 / 81 | 87 / 87 |
| `transport_edits` | The same, with a step edited every block, between blocks and while onsets are unread, and other steps played every 32 blocks | | 131 / 131 |
| `transport_struct_steps` | `transport_steps` with a struct payload | 81 / 81 | 87 / 87 |
| `transport_hits` | `examples/step_hits` | 56 / 56 | 64 / 64 |
| `transport_hits_edited` | `transport_hits` with a step edited every block, other steps every 32 blocks and the tempo changed every 50 | | 81 / 81 |

Every count is setup: each probe constructs the same number at N and 2N
blocks. The setup grew by 6 and 8; the counting instruments sites by type
index, and they were not mapped to source. The edited options are made before
playing. A throwaway probe that built `Some(block)` for every edit constructed
nothing per block for an `Int` or an enum payload (41 / 41), so a caller like
STRIKE may build its option at the edit. A `Double` payload re-wrapped by the
sequencer reported 795 and 1461 constructions.

**Time.** `moon bench --release -p dowdiness/moondsp/transport`, one second
(375 blocks of 128 frames, 120 BPM, 16 steps), on a shared workstation. Main
and this change ran alternately, three times each, native:

| Per second of audio | main | This change |
|---|---:|---:|
| 4 hits | 4.78 / 5.14 / 4.01 µs | 11.43 / 9.03 / 8.72 µs |
| 16 hits | 4.85 / 4.60 / 5.23 µs | 8.76 / 8.76 / 8.84 µs |

These rows include making the steps and the sequencer for each second. A
throwaway benchmark separated the two, alternating main and this change three
times on native:

| | main | This change |
|---|---:|---:|
| Making the sequencer (and its `Steps`) | 72.09 / 72.63 / 70.77 ns | 168.10 / 158.28 / 172.24 ns |
| Playing one second on a made sequencer | 3.27 / 3.05 / 2.99 µs | 5.44 / 5.28 / 5.49 µs |

Finding each block's first step from the clock costs about 2.3 µs a second,
about 6 ns a block, on this host. Its 64-bit divisions are a software routine
on a Cortex-M33, where the cost is unmeasured. Within one run of this change,
three runs each:

| Per second of audio | native | wasm-gc |
|---|---:|---:|
| 4 hits | 10.51 / 10.31 / 10.49 µs | 15.66 / 17.97 / 23.96 µs |
| 4 hits, a step edited per block (16 steps copied per block) | 20.05 / 17.62 / 20.79 µs | 22.83 / 40.59 / 30.41 µs |
| 4 hits, other steps played per block | 11.86 / 12.45 / 14.43 µs | 19.24 / 25.12 / 24.49 µs |

**Audio.** A throwaway program rendered `examples/step_hits` for 4 seconds in
128-frame blocks: the fixed groove, a rest turned into a hit before its step,
a hit edited after it played, other steps from mid-bar, and a tempo change
from 120 to 150 BPM mid-bar. In each, a strike restarts the voice, so its
sample is exactly 0 and the next exactly the hit's first value; the strikes
found that way were exactly the expected onsets, of the expected hit, and no
other sample jumped by more than an 880 Hz sine can in one sample.

## Not measured

- RP2350: no device was available. On-device render time, load and memory
  are unmeasured, with or without step edits; the Cortex-M33 size above is a
  cross-compiled object, not firmware.
- Native heap allocation of the sequencer is not counted at run time. In the
  generated C, `Sequencer::begin_block`, `Sequencer::next_onset` and
  `Clock::advance` call no allocator.
