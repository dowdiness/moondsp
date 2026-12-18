# When does a push change a sample?

This [#394](https://github.com/dowdiness/moondsp/issues/394) experiment uses
the [#671 cell](https://github.com/dowdiness/moondsp/issues/671) and
[#650 event times](https://github.com/dowdiness/moondsp/issues/650).
[Construction initializes each instance](https://github.com/dowdiness/moondsp/issues/393).
The existing [traits](../../dsp/tagless.mbt) and [arithmetic](../../dsp/composed.mbt)
leave evaluation order open. The [oscillator](../../dsp/osc.mbt) reads its
old Q0.32 phase. This [test clock](../../dsp/clock_reference_test.mbt) keeps
an unwrapped `Double` position so we can also observe cell crossings.

## One frame

`step : (State, [Push | Reset], Double) -> (State, Float, Bool)`.
The three `Double` values `(q, bump, last_read_cell)` start at `(0, 0, 0)`.
At zero-based frame n, apply every operation in input order. Push sets
bump to 1. Reset restores the initial state without rewinding the score.
At 48 kHz the clock then performs one transition.

1. Read `c = floor(q)`, `p = q - c`. A hit means `c != last_read_cell`.
   Frame 0 and the first read after reset give silence and no hit.
2. Emit `Float(0.5 × sin(2π × 8p) × exp(−8p))` before any WAV conversion.
3. Commit `(q + rate × (1 + bump) / 48000, bump × 0.9999, c)` once.

For the sine alone, reduce `8p` to one turn before calling the scalar
[ADR-0027 kernel](../decisions/0027-scalar-trig-leaf.md). The decay still
uses the full cell phase p. See the [Wasm-GC measurement](../performance/2026-12-18-clock-replay.md).

At 8 cells/s, reset followed by push advances by 16/48000. Reversing
them advances by 8/48000. Both first emit zero. The one-sample delay
likewise reads its initial zero before storing input. Two readers of one
counter see the same value before one advance. A separately constructed
counter stays still until ticked. A passive probe only consumes a value.

In the small feedback test, the next rate is 8 plus the mean absolute dry
sample over the last **completed** 48-frame window. This local choice
makes the delay observable. Frames 0–47 first set the rate for advance
48, alongside a push in both takes. The first changed sample is 49.
Check every subsequent advance against the held rate and decaying bump.

## Replay checks for [#395](https://github.com/dowdiness/moondsp/issues/395)

The reference scans the input at every absolute frame. The block path
splits a time-ordered score before each operation in `[start, end)`. Empty
blocks do nothing. The final block can be short. Both paths update the
clock and fill preallocated trace slots in place to avoid allocating per
sample or block.

In the [tests](../../dsp/clock_replay_test.mbt), pass a candidate as
`render=` to `check_clock_partitions`. It receives the frame count, events
and a repeating schedule (1, 64, 128, 480 or `[31, 512, 79, 1, 131]`).
Return a `ClockTake` with actual application frames and operations, hit
frames, output and final state. Use `check_clock_audio` for probe on/off.

| 768000 frames | Push | First sample differing from no push | Hits | 50th hit |
|---|---:|---:|---:|---:|
| No push | — | — | 127 | 300001 |
| A | 290993 | 290994 | 129 | 296038 |
| B | 290994 | 290995 | 129 | 296039 |
| Both rounded up (negative control) | 291072 | 291073 | 129 | 296068 |

A and B first differ at 290994. In this run 125,915 samples differed,
the last at 767750. Checking only the final sample would miss the change.
Rounding offsets 49 and 50 to the next 128-frame boundary instead makes
the two takes identical.

Within a backend, keep evaluation order fixed and require identical finite
`Float` bits, event and hit sequences, and final state across partitions.
Only the analytic check and cross-backend samples allow absolute error up
to 2⁻²⁴ (one `Float` step above 0.5). Timing stays exact. A separate offline
comparison of all four Native and JS traces found zero sample error with
moonc 1.0.0-rc2 and Node 24.14.1. The commands below check each backend
independently. Production scheduling and real-time costs remain open.

```sh
NEW_MOON_MOD=0 moon test dsp/clock_replay_test.mbt --target native
NEW_MOON_MOD=0 moon test dsp/clock_replay_test.mbt --target js
```
