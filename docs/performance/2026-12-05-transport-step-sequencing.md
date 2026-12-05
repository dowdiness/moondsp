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

`Clock::sample_at` now converts only a `Reachable` (a position from 0 through
the clock's last tick). Its exact 128-bit arithmetic cannot overflow, so the
scheduler's tempo retiming cannot fail and the `Ref` out-parameter is gone.
The render probes are unchanged, all equal at N and 2N, and the four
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

## Not measured

- RP2350: no device was available. On-device render time, load and memory
  are unmeasured; the Cortex-M33 size above is a cross-compiled object, not
  firmware.
- Native heap allocation of the sequencer is not counted at run time. In the
  generated C, `Sequencer::begin_block`, `Sequencer::next_onset` and
  `Clock::advance` call no allocator.
