# ADR-0063: A divisor stays away from 0

- **Status:** Accepted
- **Date:** 2026-12-31
- **Related:** issue #858, [the design](../plans/2026-12-31-divide-and-limit.md),
  [ADR-0056](0056-sounds-are-written-as-mini-is.md),
  [ADR-0061](0061-a-bent-wave-is-averaged-between-samples.md)

## Context

A sound could not be divided by a value that moves, and could not keep a value above or below another. So an even level, a
gate, a rectifier, a pulse whose width moves and a string at the pitch of the note could not be written. Division was kept refused, as
nobody can say how loud `x / y` gets when `y` comes to 0.

## Decision

1. **`a / b` is refused unless the text says that `b` stays 0.001 or more away from 0, on one side.** The message gives the way
   out, `max(x, 0.01)`. What an author chooses there is also how much louder the division can make something.
2. **The engine holds a divisor at the same 0.001.** A patch built in MoonBit can get there, and a text whose numbers are so large that
   `Float` rounds the rest away, as `100000000 + sine(1) - 99999998`. So nothing gets more than 1000 times as loud in any patch.
3. **`max(a, b)` and `min(a, b)` stand alone**, as `sine(pitch)` does. Their two values are equals, and `x.max(1)` reads as "at most 1".
4. **The three are exact at each sample**, as `+` and `*` are. A word that bends a wave for its sound is averaged between
   samples, and a calculation is not.
5. **`dsp.Range` says where a value can be, once for the notation and the graph.** An end that nobody knows is infinite, so
   `max(x, 0.25)` is known to be 0.25 or more whatever `x` is.
6. **In a loop, `max` and `min` count as `sqrt(a² + b²)`** of what both sides hear of the past. At one sample the larger of both would do, but a
   filter in the loop can add up what they do at different times.

## Alternatives considered

- **Let everything through, and hold the divisor very near to 0**, as a trial did with 0.000001. A text looks right and is a
  million times too loud at the start of a note.
- **`x.atLeast(b)` and `x.atMost(b)`.** They cannot be misread, but nobody knows them, and `x.atLeast(-x)` for a rectifier hides that both are equals.
- **An average between two samples.** It takes 6 to 7 dB off the wrong tones. But whatever goes through comes half a sample late and
  loses 2 dB at 10 kHz, also while the limit is not reached, and a limit that moves would no longer hold at each sample.
- **A compressor, a rectifier and a pulse as parts of their own.** Each is a few words now.

## Consequences

- An input always needs a limit before something is divided by it, even if no score sets it near 0.
- `0.8 * max(self.ago(0.1), -self.ago(0.1))` counts as a loop that could grow, though it does not.
- A hard edge at a high pitch has tones that belong to no pitch.
- `Calculate` is a `NodeKind`, also for a product. A sum is a `Mix`, as it can have two channels.
