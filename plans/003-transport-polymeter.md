# Plan 003 — Play independent step loops on one clock

**DONE** · [Issue #666](https://github.com/dowdiness/moondsp/issues/666) ·
2026-12-18

The [transport guide](../transport/README.mbt.md) has runnable examples
and a migration table. The [performance record](../docs/performance/2026-12-18-transport-polymeter.md)
covers timing, storage and the scope of the allocation checks.

## Musical contract

The clock establishes musical time. A rate of 16 steps per cycle gives
both a 16-step kick and a seven-step hi-hat the same spacing. The lengths
determine when they wrap. Their downbeats coincide every 112 steps. A
different musical choice, seven evenly spaced steps across two cycles,
has a rate of 7/2 and a length of seven.

A rate change, a length change or a fill follows the clock's current
position. Returning to an earlier setting restores the position that
setting would have reached on its own. Only the clock can restart time.

## Implementation

1. **Validate timing once.** [StepRate](../transport/step_rate.mbt)
   reduces a positive fraction and bounds the product of its fields.
   [StepLayout](../transport/step_layout.mbt) pairs it with a loop length.
   Both values have read-only fields. [GridShape](../step_score/step_score.mbt)
   owns the whole-cycle subdivision and 64-slot limit for drum scores.
   The compiler for [one-cycle patterns](../scheduler/compile_steps.mbt)
   keeps its own precise errors. A successful grid or pattern already
   satisfies the bounds required to construct transport steps.
2. **Give each track its own block.** [Steps](../transport/steps.mbt)
   owns the editable entries. A [Track](../transport/track.mbt) owns
   the reading position and an independent copy for each bound pattern.
   A cue pairs that copy with its destination. Only the final cue selection
   before a fresh block takes effect. Another track can read the same
   source without publishing edits into a block already in progress.
3. **Bound the work of publishing edits.** Each write records one slot
   index in a ring the size of the table. A track remembers its revision.
   At a block boundary it copies the current values at the recorded
   indices, including any hidden by a resize. Once the number of writes
   reaches capacity, every slot could have changed, so it copies each
   slot once. This costs at most `min(writes, capacity)` slot copies.
   The independent ring index keeps non-power-of-two lengths correct
   when the unsigned revision wraps. No source owns a list of readers.
4. **Read events in time order.** Find the first boundary strictly after
   the previous sample, using that sample's tempo. At startup the previous
   tick is −1. Number periods by floor division, reduce the period number
   modulo the loop length, then multiply by the rate numerator. Each
   subsequent boundary adds a period to a scaled distance. Stop when the
   distance exceeds that of the last sample in the block. Round each
   playable boundary up to a sample offset and emit all boundaries in
   order, even when several land on the same sample.
5. **Keep observations coherent.** The [playhead](../transport/playhead.mbt)
   exposes the playing loop at the clock position. A display can read the
   editable prefix via an optional [LoopView](../transport/loop_view.mbt).
   A borrowed [step](../transport/step.mbt) reuses one read-only view.
   A retained result distinguishes a hit, a rest, and the end of the block.
   [Sequencer](../transport/sequencer.mbt) coordinates a private clock
   with one track and checks for unread steps before advancing it.

## Acceptance checks

- [Polymeter](../transport/polymeter_test.mbt) checks all sample offsets
  through the first shared downbeat. [Cycle timing](../transport/sequencer_loop_test.mbt)
  covers tuplets, bar-spanning fractions and tempo changes.
- The [independent model](../transport/polymeter_model_test.mbt) uses
  arbitrary-precision absolute time across edits, fills, transport changes,
  independent rate and length choices, and different block partitions.
  [Fast-forward tests](../transport/fast_forward_test.mbt) check that
  skipped samples consume the same steps as rendered samples, including
  when the tempo changes. [Clock limits](../transport/sequencer_wbtest.mbt)
  exercise the final representable block at 384 kHz.
- [Live edits](../transport/live_loop_test.mbt) and [independent readers](../transport/track_test.mbt)
  cover hidden tails, rejected edits, bursts of writes and shared patterns.
  [Revision wrap](../transport/track_wbtest.mbt) uses a three-step loop.
  The [instrument](../examples/step_hits/step_hits_test.mbt) checks the PCM
  output of changing patterns and returning to the main beat.
- The [native audit](../scripts/check-native-render-allocations.py) follows
  the complete edit loop for four payload types. The [WasmGC audit](../scripts/check-render-allocations.sh)
  compares borrowed reads with retained events and counts constructions
  separately for setup, display attachment and playback.

```sh
NEW_MOON_MOD=0 moon check --target all --deny-warn
NEW_MOON_MOD=0 moon test transport step_score step_score/mini scheduler examples/step_hits
NEW_MOON_MOD=0 moon test --target wasm-gc
NEW_MOON_MOD=0 moon test --target js
NEW_MOON_MOD=0 moon test --target native
scripts/check-native-render-allocations.py
scripts/check-render-allocations.sh
```

## Arithmetic checks

Nine goals passed with `moon prove`, MoonBit `1.0.0-rc2+ca74ebe6d`,
Why3 1.7.2, Z3 4.13.4 and Alt-Ergo 2.4.3. They cover advancing within
a loop, the scaled period, the sum before wrapping, the wrapped index,
the phase, the first boundary, the distance to the last sample, the
block cutoff and the final distance increment.

For a positive distance `d` and a per-sample stride `s`, the first
playable sample is `(d - 1) / s + 1` using integer division. Checking
`d <= (frames - 1) * s` gives the same answer as checking whether that
sample falls inside the block. A nonpositive distance plays at offset
zero. The maximum distance to the last sample is 4,294,901,760,000,000
in scaled ticks.

The [verification model](https://docs.moonbitlang.com/en/latest/language/verification.html)
uses mathematical integers. The lemmas below state explicit bounds for
the machine arithmetic. They assume the validated input ranges.
They do not prove the constructor, every track operation or the generated
machine code. Keep the clock horizon and independent trace tests.

<details>
<summary>Reproduce the isolated proof</summary>

The pinned compiler produced an unbound `clock` type when translating
the complete transport package. This check uses a standalone module
and leaves the library free of a prover dependency.

Create a temporary module with `name = "local/stepmath"` and
`version = "0.1.0"` in `moon.mod`. Put
`proof_enabled = true` in `transport/moon.pkg`.
Give a copy of [following_step](../transport/step_rate.mbt) the
following contract in `transport/step_rate.mbt`.

```mbt
///|
pub fn following_step(
  step : Int32,
  length : Int32,
) -> Int32 where {
  proof_require: 0 <= step && step < length && length <= 65536,
  proof_ensure: result => 0 <= result && result < length,
} {
  if step + 1 == length {
    0
  } else {
    step + 1
  }
}
```

Save these bounds in `transport/step_rate.mbtp`. Here `period` in the
index lemmas is the period number already reduced modulo the loop length.
In the phase and distance lemmas it is the number of ticks per period.

```mbtp
///|
predicate valid_period(steps : Int64, cycles : Int64, scale : Int64) {
  (1L <= steps) && (1L <= cycles) && (steps * cycles <= 65536L) &&
    (1L <= scale) && (scale <= 92160000000L)
}

///|
lemma scaled_period_fits(steps : Int64, cycles : Int64, scale : Int64) where {
  proof_require: valid_period(steps, cycles, scale),
  proof_ensure: scale * cycles * steps <= 6039797760000000L,
} {}

///|
predicate in_loop(period : Int64, length : Int64, steps : Int64, index : Int64) {
  (0L <= period) && (period < length) && (length <= 65536L) &&
  (0L <= index) && (index < steps) && (steps <= 65536L)
}

///|
lemma index_sum_fits(period : Int64, length : Int64, steps : Int64, index : Int64) where {
  proof_require: in_loop(period, length, steps, index),
  proof_ensure: period * steps + index < 4294967296L,
} {}

///|
predicate bounded(value : Int64, limit : Int64) {
  (0L <= value) && (value < limit)
}

///|
lemma wrapped_index_in_loop(period : Int64, length : Int64, steps : Int64, index : Int64) where {
  proof_require: in_loop(period, length, steps, index),
  proof_ensure: bounded((period * steps + index) % length, length),
} {}

///|
predicate within_period(position : Int64, period : Int64, steps : Int64) {
  bounded(position, period) && (0L < steps)
}

///|
lemma phase_in_step(position : Int64, period : Int64, steps : Int64) where {
  proof_require: within_period(position, period, steps),
  proof_ensure: bounded(position * steps % period, period),
} {}

///|
predicate valid_block(frames : Int64, stride : Int64) {
  (1L <= frames) && (frames <= 65536L) &&
  (1L <= stride) && (stride <= 65536000000L)
}

///|
lemma last_sample_fits(frames : Int64, stride : Int64) where {
  proof_require: valid_block(frames, stride),
  proof_ensure: (frames - 1L) * stride <= 4294901760000000L,
} {}

///|
predicate forward_step(distance : Int64, frames : Int64, stride : Int64) {
  (0L < distance) && valid_block(frames, stride)
}

///|
lemma last_sample_matches_ceil(distance : Int64, frames : Int64, stride : Int64) where {
  proof_require: forward_step(distance, frames, stride),
  proof_ensure: (((distance - 1L) / stride + 1L < frames) ==
    (distance <= (frames - 1L) * stride)),
} {}

///|
predicate block_limits(frames : Int64, stride : Int64, period : Int64) {
  valid_block(frames, stride) &&
  (1L <= period) && (period <= 6039797760000000L)
}

///|
lemma last_increment_fits(frames : Int64, stride : Int64, period : Int64) where {
  proof_require: block_limits(frames, stride, period),
  proof_ensure: (frames - 1L) * stride + period <= 10334699520000000L,
} {}

///|
lemma first_distance(phase : Int64, period : Int64, previous_stride : Int64) where {
  proof_require: bounded(phase, period),
  proof_ensure: period - phase - previous_stride > 0L - previous_stride,
} {}
```

Run in that temporary module.

```sh
NEW_MOON_MOD=0 moon prove transport --deny-warn
```

</details>
