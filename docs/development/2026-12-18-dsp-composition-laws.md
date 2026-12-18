# What plays when a branch resumes?

This [#394 experiment](https://github.com/dowdiness/moondsp/issues/394)
builds on [clock reads and writes (#672)](2026-12-18-dsp-clock-replay.md),
[detector placement (#673)](2026-12-18-dsp-plate-replay.md) and
[passive observation (#674)](2026-12-18-dsp-orbit-replay.md).
The branch policies below are test inputs. Product mute behavior is unchanged.

## Who owns the state?

Model `P[A,B]` by a private initial state and `step : (S,A) -> (S,B)`.
The [constructor](https://github.com/dowdiness/moondsp/issues/393) returns
a ready instance. Calling it twice gives two histories. The
[laws](../../dsp/composition_laws_test.mbt) need only functions and pairs.

- Lift `f : A -> B` with unit state. Lifting `x => x` gives the identity.
- Series composes `P[A,B]` and `P[B,C]` into `P[A,C]`. An identity on
  either side can be dropped. Regrouping
  `echo_stage(0.5) >>> square >>> echo_stage(-0.25)` preserves both
  histories when stage order and arithmetic stay fixed.
- Parallel `P[(A,C),(B,D)]` pairs independent `P[A,B]` and `P[C,D]`.
  Either can run first with fixed output ports. Resetting one leaves the
  other ringing.
- Fanout is a local binding followed by the pure map `y => (y,y)`.
  On input 1, two readers see `[0,0]`. Ticking the same line twice with
  1 gives `[0,1]` and leaves 1.5 for the next read. Reversing the two
  calls swaps the ports, making the order control observable.

```moonbit
let left = delay_line(1, 1, feedback=0.5)
let right = delay_line(1, 1, feedback=0.5)
// In each playing frame
let sample = left.tick(x[n])
out[n] = sample
recording[n] = sample
other[n] = right.tick(y[n])
```

## One cell, three ways to hide two frames

Apply operations in input order before reading zero-based frame n. The
last mode wins. Reset clears only the left history, even during Freeze,
and leaves the mode and absolute time intact. A playing one-sample delay
emits its old Float `h` (initially zero), then stores `x + h * gain`.
Compute the sum in Double, flush magnitudes below `1e-30` to positive zero,
then round once to Float. Gain zero gives an initialized unit delay.

With capacity 1, gain 0.5 and input `[1,0,0,0,0,0]`, resume at frame 3.

| Frames 1 and 2 | Visible output |
|---|---|
| Mute only the output, tick with the real input | `[0,0,0,0.25,0.125,0.0625]` |
| Freeze, skip both ticks and discard their inputs | `[0,0,0,1,0.5,0.25]` |
| Reset before frame 1, then mute and tick | `[0,0,0,0,0,0]` |

Change input 2 to −1. Muting now gives `[0,0,0,-0.75,-0.375,-0.1875]`.
Feeding zeros would bring back 0.25. Reset at 2 while frozen keeps the
output silent. Reset matches fresh construction on the same continuation.
Retrigger has a different contract. The test ADSR reattacks from 0.5 to
0.75, while the first attack sample after reset is 0.25.

For input `[1,0]`, [delay 0 switched to 1](../../dsp/delay_test.mbt)
gives `[1,1]` and [delay 1](../../dsp/clock_replay_test.mbt) gives
`[0,1]`. Changing the impulse to −1 changes both second samples but only
the first path's immediate output. History alone cannot guard a cycle.
General cycle rejection remains open. The existing
[compiled graph feedback contract](../technical-reference.md#34-cycle-detection-and-feedback)
is unchanged.

## Comparing [#395](https://github.com/dowdiness/moondsp/issues/395) candidates

Pass a direct, generic or higher-order renderer to
[`BranchProbe(...).check(render=candidate)`](../../dsp/branch_replay_test.mbt).
Fill both ports, the optional recording and the operation count after
each `[start,end)` block. Empty blocks consume nothing. The independent
`echo_trace` recurrence matches absolute frames. Compare finite Float bits
on each target with fixed arithmetic, including the shared continuation
that reveals pending history. Changing the arithmetic needs a separate
error analysis. Floating-point addition has no general associative law.

Enumerate all 64 triples over `[0,1,-1,0.1]`, then append `[0,0,-0.5,0]`.
Try all 4,096 pairs in both orders. Replay 1,152 mode and reset cases
in single frames, one block and two uneven schedules with empty blocks
and a clipped tail. Three isolated faults failed on Native, JS and Wasm-GC.

| Temporary change | First discrepancy in the indicated check |
|---|---|
| Tick again to record | Fanout, frame 0 recording expected 0, got 1 |
| Skip the muted tick | Impulse, frame 3 expected 0.25, got 1 |
| Give both branches the same line | Impulse, frame 0 silent right expected 0, got 1 |

Run `NEW_MOON_MOD=0 moon test dsp --target native` and repeat for `js`
and `wasm-gc`. Measure allocation and rendering cost separately in #395.
