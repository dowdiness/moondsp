# ADR-0061: A bent wave is averaged between samples

- **Status:** Accepted
- **Date:** 2026-12-30
- **Related:** issue #841,
  [ADR-0044](0044-voice-hot-path-numerics.md),
  [ADR-0056](0056-sounds-are-written-as-mini-is.md)

## Context

A sound could add, filter and multiply waves, but not bend one, as a tube or a wavefolder does. A curve
gives a wave new overtones. Read at whole samples, it also makes those above half
the sample rate, and they come back below it at pitches that belong to nothing.

Five trials that were not alike were built and measured before this. They ran from a plain curve
to one at twice the sample rate with filters.

## Decision

1. **Four words, `.warm(amount)`, `.fold(amount)`, `.crush(bits)` and `.rate(hertz)`.** The issue asks for `tanh`. No musician says
   that, and `tanh(0)` is silence, where an amount of 0 has to leave the sound as it is.
   The issue also has steps in level and in time as one `crush(bits, rate)`. They are two sounds, and one is often wanted without the other.
2. **Full scale stays full scale**, for `warm` with any amount and for `fold` up to 1. An amount then changes the
   sound more than the level.
3. **The curve is averaged along the straight line between two samples**, and not read at
   a point. The usual form of this divides a small difference by another, which `Float`
   cannot do. Each curve here has an average in a form where nothing cancels:
   - `warm` is `x·√((1+a²)/(1+a²x²))`, and its average `(u+v)·√(1+a²) / (√(1+a²u²) + √(1+a²v²))`;
   - `fold` is `sin(π/2·a·x)`, over `sin(π/2·a)` below 1, and its average is the sine in the middle
     times `sinc` of half the distance;
   - `crush` rounds `z`, a value in steps. With `r` for how far each end is from its whole number, the average is
     `(z₀+z₁)/2 − (r₁²−r₀²) / 2(z₁−z₀)`, and `r` is never above 1/2.
4. **`rate` changes its value between samples**, at the exact moment. The value is read there on the line
   between two samples, and the sample in which it changes has a share of both. So a rate need not divide the sample rate.
5. **One number, `Curve::most_gain`, says what a bend can do to a loop.** For `warm` and `fold` it is the steepest slope of the curve,
   so two sounds that go through it get apart by no more than that. For `crush` it is 2, as half a step becomes
   a whole one: below 1/2 a loop surely ends, and above it the engine fades it after the note. Whether a loop grows, and how
   long a note rings, both use it.

## Alternatives considered

- **Twice the sample rate, with filters.** It takes 37 dB more off a hard-bent sine at 1760 Hz. But it costs
  five to seven times as much and comes 11 samples late. Everything beside it then has to wait too, and a string
  cannot be shorter than that. On a saw it gains 2 dB, as the wrong tones of the wave itself remain.
- **The plain curve.** It is 12 dB worse on that sine at 1760 Hz and 16 dB at 3520 Hz.
- **An average of second order.** It divides twice by a small difference, and in `Float` its hiss is louder than what it removes.
- **A curve that never lifts, `tanh(a·x)/a`.** It is right in loops, where 0.8 stays 0.8. But it gets 6 dB quieter by an
  amount of 2, so more drive sounds like less. No curve does both.
- **Steps at whole samples**, for `crush` and `rate`. Their wrong tones are 13 to 20 dB louder.
- **`crush` that stops at full scale**, as a converter does. A sum above 1 would then be cut off, which is another effect.
- **A triangle that folds.** Its overtones never end, and those of a sine do.

## Consequences

- What is bent comes half a sample late and loses 2 dB at 10 kHz, also when a moving amount
  comes to 0. To go around the bend there would make a step. Only a written 0, or 24 bits, makes no node at all.
- A string with a bend in its loop is flat, by 8 cents at 440 Hz and 31 at 1760 Hz. A filter in a loop does
  the same, and more.
- `0.8 * self.ago(0.25).warm(2)` grows until the curve holds it. The reference says so.
- Another curve needs an average of its own in such a form. A bend by any formula is not possible this way.
- A `rate` has a lowest value, 0.1 Hz, as a value held for ever would never let a note end.
- A filter in a loop with a `rate` counts as one that can grow, as it rings louder from a click that is held.
