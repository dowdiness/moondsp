# A sensitivity knob for the RETURN 64 clock

The [RETURN 64 study](2026-12-19-dsp-return-64.md) found a one-sample
send edit in Hinge that flipped the clock through a narrow detector
threshold. This follow-up asks whether a performer can move deliberately
between a steady groove and a self-deforming response with one control.
It stays test-local: no public type, score syntax or production instrument
is changed.

## Control under test

The knob scales the two thresholds of the `AttackDetector` attached to a
`ReturnClock`:

```text
effective low  = rule.low  / sensitivity
effective high = rule.high / sensitivity
```

`sensitivity = 1` is the piece's existing tuning. Larger values admit
weaker rises; smaller values require stronger ones. The detector still
stores RMS values in physical units, so a live knob move does not
rescale its five-tick history. A static take at `s` equals a take whose
`AttackRule` divides both thresholds by `s` once.

The live schedule is also local to the experiment. `knob_ms` and
`restore_ms` are control-tick times in milliseconds: the knob is `knob`
on `knob_ms <= tick < restore_ms` and `sensitivity` otherwise. A reset
returns to `sensitivity` because it resets the tick count. `ReturnPlan`
gains four private fields (`sensitivity`, `knob_ms`, `knob`, `restore_ms`),
and `ReturnClock` resolves the scale at each observation. `verify_return_clock`
uses the same schedule with independently divided thresholds.

## Hinge: a staircase, not a continuous morph

Start with `hinge_score()`, `hinge_return(20)`, 48 kHz, 16 s. Count all
detector pulses in ticks `1..<16000` and compare occupied-cell frames
(cells where at least one voice is not resting) with a `gain = 0`
fixed-clock take. Rests are not musical hits even though the clock visits
them.

| `sensitivity` | Pulses | Moved hits | Max displacement (frames) |
|---:|---:|---:|---:|
| 0.70 | 0 | 0 | 0 |
| 0.90 | 2 | 4 | 3,022 |
| 1.00 (default) | 7 | 14 | 3,022 |
| 1.03 | 8 | 16 | 3,022 |
| 1.19 | 16 | 31 | 3,215 |
| 1.50 | 24 | 47 | 6,224 |

The plateaus are wide enough for coarse settings: several neighbouring
values give identical clock, pulses, hits and dry audio. `s = 0.85` and
`0.94` agree, as do `s = 1.01` and `1.05`, and `s = 1.19` and `1.26`.
For example `s = 0.90` fires at ticks `[9191, 11191]`, `s = 1.00` at
`[191, 4191, 8191, 9191, 10191, 11191, 12191]`, and `s = 1.03` adds
tick `14191`. The knob therefore changes which attacks are admitted in
steps, rather than continuously changing a single bend. Pulse count is
not monotone in sensitivity because feedback and rearming interact:
Hinge has 21 pulses at `s = 1.32` and 20 at `s = 1.33` (41 moved hits in
both).

The original one-frame send edit remains a knife-edge near the default.
At `s = 1.00`, 19- and 20-frame sends have different pulses, the rate
first differs at frame `393216`, and dry audio first differs at `394541`.
At `s = 0.90` and `s = 1.03` the same 19- and 20-frame gestures produce
identical pulses, rate/cell/phase traces and dry audio. In raw threshold
units the window is still the earlier `3.66e-6` wide; the knob lets a
performer choose a stable side of it, not widen the crossing itself.

## Sensitivity and depth are different controls

- **Cistern** uses the same Attack feature at a lower calibrated threshold
  (`high = 0.006`). Its sensitivity staircase runs from `s = 0.05`
  (`0` pulses, `0` moved hits) through `s = 0.2` (`33` pulses, `21` moved,
  max `3,000` frames) to `s = 1.0` (`92` pulses, `23` moved, max `3,000`).
- **Joinery** uses the continuous `Tail` feature, so sensitivity changes
  detector admission in the log but not the clock's sound: `s = 0.5`
  gives no pulse and `s = 10.0` gives one pulse at tick `28`, while rate,
  cell, phase, dry and stereo mix remain identical. Its bend depth
  follows `gain` instead: from `gain = 0` to `gain = 0.8`, 60 occupied
  odd-cell hits move, with maximum displacement reaching 2,000 frames.
- For **Hinge**, with detection fixed at `s = 1.0`, raising `gain` from
  `0.2` to `0.8` increases maximum displacement from 548 to 2,759 frames
  while moved-hit count changes only from 11 to 14.

Sensitivity selects events (a stepped selector for attack-driven clocks).
Gain or response depth changes the amount of bend (a smoother depth
control). They should not be presented as one universal control without a
piece-specific mapping.

## Live entry and exit

Start Hinge 20 at `sensitivity = 0.8` (steady), switch to `s = 1.03` at
`knob_ms = 8000`, and restore at `restore_ms = 10000` (48 kHz, no reset).

| Check | Result |
|---|---|
| Pulses | ticks `8191, 9191` |
| First rate difference from steady | frame `393216` |
| First dry difference from steady | frame `394541` |
| Moved cells | `66, 67, 74, 75` (max `3,022` frames) |
| Last dry difference from steady | frame `461199` |
| After restore (frame ≥ `480000`) | rate, phase and dry equal steady |
| Final phase at frame `499999` | equal steady |

Rate and dry audio already match steady before restoration (`461199 <
480000`). Restoration suppresses later responses; the delayed echo and
room tails still differ at the end of the 16-second render. Muting the
monitor silences the monitor output while internal stems and clock stay
invariant. The schedule is also checked against the independent
reference, across `[1]` versus uneven host blocks on a shorter Hinge run
with boundary entry/restore ticks on actual pulses (`[191, 4191)`), with
the monitor muted, and with recording explicitly bypassed. Muting the
monitor preserves internal stems and clock while changing the monitor
output; bypassing the recorder preserves stereo output and clock. These
are offline host results; no real-time or device claim follows.

## Reproduction

```sh
NEW_MOON_MOD=0 moon test dsp/return_knob_test.mbt --target native
NEW_MOON_MOD=0 moon test dsp/return_knob_test.mbt --target js
NEW_MOON_MOD=0 moon test dsp/return_knob_test.mbt --target wasm-gc
python3 -B scripts/duet-study/return64.py --suite knob --target native
```

The export writes mix, dry, delay and room stems plus clock/cell/attack
CSVs for five Hinge and three Cistern knob positions. `--suite knob` is
separate from the default `all` suite so the earlier 43-take comparison
stays unchanged. Each target directory contains 119 files. On this host
and toolchain the 117 files other than `run.json` and `SHA256SUMS` were
byte-identical on Native, JS and Wasm-GC.

Within one target, comparisons use exact Float bits, pulse ticks, hit
frames and final state; the independent analytic reference retains the
existing tolerances for RMS, brightness and drive because it regroups
arithmetic. The tests assert pulse, rate and hit expectations across all
three targets, including a synthetic test that the low rearm threshold is
scaled as well as the fire threshold. Knob scales that make either
divided threshold non-finite or non-positive are rejected at clock
construction. No broader cross-target bit guarantee is made for reordered
operations.

## Decision and limits

Keep the sensitivity knob as a reproducible experiment fixture, not a
public feature yet. It gives a usable stepped range on Hinge and Cistern,
but the useful calibration is still piece-specific, the default knife
edge is not widened, and Tail/level-driven pieces do not respond to it.
A future performance control needs a deliberate mapping from one
performer-facing knob to sensitivity and/or depth and a check that its
steps stay audible and repeatable across more than one phrase. For #395
and #397, another implementation form should replay these knob takes,
including the live schedule and monitor bypass, before sharing any type.
