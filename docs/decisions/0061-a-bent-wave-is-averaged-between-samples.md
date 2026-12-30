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

1. **Two words, `.warm(amount)` and `.fold(amount)`.** The issue asks for `tanh`. No musician says
   that, and `tanh(0)` is silence, where an amount of 0 has to leave the sound as it is.
2. **Full scale stays full scale**, for `warm` with any amount and for `fold` up to 1. An amount then changes the
   sound more than the level.
3. **The curve is averaged along the straight line between two samples**, and not read at
   a point. The usual form of this divides a small difference by another, which `Float`
   cannot do. These two curves were chosen because their averages have a form without a difference:
   - `warm` is `x·√((1+a²)/(1+a²x²))`, and its average `(u+v)·√(1+a²) / (√(1+a²u²) + √(1+a²v²))`;
   - `fold` is `sin(π/2·a·x)`, over `sin(π/2·a)` below 1, and its average is the sine in the middle
     times `sinc` of half the distance.
4. **One number, `Curve::most_gain`, says what a bend can do to a loop.** It is the steepest slope of the curve,
   so two sounds that go through it get apart by no more than that. Whether a loop grows, and how
   long a note rings, both use it.

## Alternatives considered

- **Twice the sample rate, with filters.** It takes 37 dB more off a hard-bent sine at 1760 Hz. But it costs
  five to seven times as much and comes 11 samples late. Everything beside it then has to wait too, and a string
  cannot be shorter than that. On a saw it gains 2 dB, as the wrong tones of the wave itself remain.
- **The plain curve.** It is 12 dB worse on that sine at 1760 Hz and 16 dB at 3520 Hz.
- **An average of second order.** It divides twice by a small difference, and in `Float` its hiss is louder than what it removes.
- **A curve that never lifts, `tanh(a·x)/a`.** It is right in loops, where 0.8 stays 0.8. But it gets 6 dB quieter by an
  amount of 2, so more drive sounds like less. No curve does both.
- **A triangle that folds.** Its overtones never end, and those of a sine do.

## Consequences

- What is bent comes half a sample late and loses 2 dB at 10 kHz, also when a moving amount
  comes to 0. To go around the bend there would make a step. Only a written 0 makes no node at all.
- A string with a bend in its loop is flat, by 8 cents at 440 Hz and 31 at 1760 Hz. A filter in a loop does
  the same, and more.
- `0.8 * self.ago(0.25).warm(2)` grows until the curve holds it. The reference says so.
- Another curve needs an average of its own in such a form. A bend by any formula is not possible this way.
- Steps in level and in time have no such form, and get words of their own.
