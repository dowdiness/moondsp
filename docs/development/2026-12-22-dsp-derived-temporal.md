# Which temporal DSP follows from two updates?

First slice of [#396](https://github.com/dowdiness/moondsp/issues/396),
after the [composition trials](2026-12-19-dsp-composition-trials.md) settled
on concrete types and direct ticks. It rebuilds existing operations from
smaller parts and compares the samples. Everything is test-local. No public
API or production path changes.

## The parts

| Part | Update | Read |
|---|---|---|
| `Leak` | `v = retain * v + feed * x` | after the update for a signal or a held target, before it for a decay |
| `Turn` | `p = p + step`, wrapping at one turn | before the update, plus any offset |
| `Decay[C]` | counts `left` down from `length` | the curve `C`, or exact zero when idle |

The [source](../../dsp/derived_temporal_test.mbt) prepares `retain`, `feed`
and lengths at construction. `Decay` owns when a sound starts and ends. The
curve (`Leak` or `Line`) owns only its shape. A trigger applies before its
frame's read, the last trigger on a frame wins, and a zero peak stops the
decay. The [comparisons](../../dsp/derived_temporal_replay_test.mbt) use bit
equality within a target unless a row says otherwise.

| Derived | Compared with | Result |
|---|---|---|
| `Leak` ticked with a signal | `Pole` | identical |
| `Leak` ticked with a held target | `StepSmoother` | **different endings**, below |
| `Decay[Leak]` | `Burst`, lengths 0, 1, 2, 48, 200 | identical until it underflows: a negative decay then holds +0 here and −0 there |
| `Decay[Leak]` of 6,632 frames | `DuckEnvelope`, 10 ms | identical |
| `Decay[Line]` | `Adsr` with only a decay | identical to the level *before* each tick |
| `Turn` with an offset read | `Oscillator`, sine and saw | identical for finite offsets, either step sign |
| all of them together | `PmDrum(StraightPM())` | identical through restrikes and a stop |

## Where the shared recurrence stops being enough

**A follower does not arrive.** The issue names `ParamSmoother`; since
ADR-0044 the one-pole glide is `StepSmoother`, for phase steps only. Glide
from 440 to 880 Hz at 48 kHz:

| Time constant | `Leak` stops changing at | Distance left | `StepSmoother` lands at |
|---:|---:|---:|---:|
| 20 ms | frame 8,754 | −0.14 cent | frame 17,344 |
| 1 s | frame 248,959 | −7.0 cents | frame 867,123 |
| 10 s | frame 1,468,121 | −2.8 cents | frame 8,670,246 |

The 10 s row is a single measurement and is not asserted. `Leak` rests
while the exact update is still about 0.8 of a binary32 step (20 ms and 1 s).
It rounds `retain * v` and `feed * x` separately, and their sum rounds back to
the same value.
`StepSmoother` carries the lost fraction. That carry is the
reason to keep it. The same algebra does not make them interchangeable.

**A decay does not end.** With a 960-sample time constant, `Leak` falling
from 1 holds the subnormal 480 × 2⁻¹⁴⁹ from frame 93,110 on. Silence has
to be decided somewhere else. `Burst` counts frames. `DuckEnvelope` compares
with 10⁻⁶, which at a peak of 1 is a length of 6,632 frames, near
ln(10⁶) × 480 = 6,631.4. For other peaks the two rules differ.

**Three times are easy to confuse.** After one time constant the level is
0.368. After one T60 it is 0.001, 6.91 time constants later. The PM drum's
lengths are 8 time constants, so its tail drops to zero from about −69 dB.

**`Adsr` plays its first decay sample one step below the peak.** A decay of
N samples outputs 1 − 1/N first and an exact 0 last. `Decay[Line]` outputs
1 first and 1/N last, then 0. A 1-sample decay is therefore silent in `Adsr`
and one full sample here. Neither is wrong, but replacing one with the
other moves a sound by one frame.

**Retriggers differ on purpose.** `Decay` jumps to its peak. An `Adsr`
attack still continues from the present level ([#370](https://github.com/dowdiness/moondsp/pull/370));
the test pins both. Joining a rising stage to `Decay` would rebuild `Adsr`'s
`Segment`, so no attack is derived here.

**A non-finite offset** gives one NaN sample in `Oscillator` and reads as a
zero offset in `turn_units`.

## Changing one thing

Swap the modulation curve of the hit from a leak to a line of the same length:

```moonbit
DerivedHit(Decay(Leak::over(384.0), 3072))
DerivedHit(Decay(Line(), 3072))
```

Both phases, the level and the pitch stay bit-identical on every frame. The
audio first differs one frame after the strike, as predicted: at the strike
both curves are at the same peak and the modulator is at zero. In `PmDrum`
the same change needs a second struct with its own start, countdown and
idle rule, plus a changed field type.

A second reader of `Turn` adds an offset to the returned phase. It cannot
move the clock, since only `step` advances the stored phase. Another constructor call gives
an independent instance.

## Checks

Fourteen tests pass on Native, JS and Wasm-GC. Generated scores of strikes
on any frames, including shared frames and lengths from 0 to 129, match a
reference indexed by age in single frames, one block and uneven blocks with
empty ones. `turn_units` matches `PhaseStep` on the finite values among
2,000 random bit patterns and on the half-turn edges. Thirteen temporary faults were each rejected on
Native, among them a phase that keeps the offset, a decay one frame too long, strikes
applied only at block starts, a missing fold and a rewind that forgets the
modulator. A fourteenth made the test loop forever and proves nothing.

```bash
for t in native js wasm-gc; do
  NEW_MOON_MOD=0 moon test dsp/derived_temporal_replay_test.mbt --target "$t"
done
```

## Cost

The [measurements](../performance/2026-12-19-dsp-composition.md#derived-decays-and-phase-reads-2026-12-22)
found zero render allocations. The whole derived hit took 1.07 times the
direct one on Native and 0.79 times on Wasm-GC, with three more objects and
72 more live bytes. In the decay the extra time was `feed * 0`, and in the
Native PM pair the checked `Float::to_int` of the phase conversion. The
causes in the whole hit were not separated. `PhaseStep` does not expose its
units, so code outside `dsp` must repeat that conversion.

## What this decides

| Operation | Keep as |
|---|---|
| `StepSmoother`, `Ramp`, `Adsr`, `Oscillator` | shipped, unchanged; each adds an ending, a carry or a cheaper conversion the parts lack |
| `Leak`, `Turn`, `Line` | examples; too small to need a name in the API |
| `Decay[C]` | a candidate; `dsp` has no finite exponential decay with a chosen peak and length |
| `Burst` and `DuckEnvelope` | the same recurrence under two ending rules; no merge until a caller needs it |

ADR-0044 adds no public type without a caller. The caller to ask is STRIKE
([sapling#24](https://github.com/dowdiness/sapling/issues/24)).

Still open in #396: an attack stage, sample-and-hold and the edge detector,
the two-state resonator, PHASE 64 and FOLD 64, listening to the leak and
line variants, and any RP2350 measurement.
