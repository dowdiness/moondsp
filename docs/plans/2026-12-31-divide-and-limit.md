# Dividing by what moves, and limits

- **Status:** Proposed
- **Date:** 2026-12-31
- **Scope:** the notation of sounds. `dsp`, `graph` and `instrument` get the parts for it.

## Problem

A sound can add, multiply, filter, delay and bend. It cannot say "divided by how loud it is", "not below" or "the larger
of the two". So a compressor, a gate, a rectifier, a pulse whose width moves and a string at the pitch of the note
(`self.ago(1 / pitch)`) cannot be written, and each would have to be built in as a part of its own.

`docs/plans/2026-12-28-sounds-after-a-phrase.md` kept division refused. The reason was that nobody can say how loud `x / y`
gets when `y` comes to 0. This design answers that and replaces the decision.

## What is written

| Written | Gives |
|---|---|
| `a / b` | the quotient, also where `b` moves, if the text says that `b` stays away from 0 |
| `x.atLeast(b)` | the larger of the two at each moment |
| `x.atMost(b)` | the smaller of the two at each moment |

```text
sound even(signal) {
  let loudness = signal.atLeast(-signal).lpf(5);
  output 0.3 * signal / loudness.atLeast(0.05);
}

sound pulse(pitch, width = 0.2) {
  output 0.2 * (1000 * (saw(pitch) - width)).atLeast(-1).atMost(1) * decay(0.5);
}
```

The names are not `max` and `min`: `x.max(1)` reads as "at most 1" and would do the opposite.

## A divisor stays away from 0

**`a / b` is refused unless `b` surely stays 0.001 or more away from 0, on one side.** The message says what to write:

> this can come to 0, and nothing can be divided by that; keep it away from 0, as in x.atLeast(0.01)

- `x / (2 + sine(1))` is fine, as that goes from 1 to 3. `x / decay(1)` is refused, as that ends at 0.
- An input of a note can be anything, so it needs a limit: `x / amount.atLeast(0.1)`. After a phrase the brackets say
  what it can be.
- The rule is the one that times already have: `.ago(time)` is refused after a phrase where nothing says how long the time gets.
- 0.001 is far above what `Float` rounds away, so a divisor that is proved to stay there does so in the engine too. It also
  says how loud a division can make something: 1000 times.
- A written number can still be any but 0.

The trial let everything through. It took 0.000001 for what was nearer to 0, and cut results at 1000000000. Its author
found that a division "can shout" when a note starts: the text looked right, and one piece peaked 5.6 dB higher. A mistake that is
refused where it is written is better than a number that nobody chose.

### The pitch of a note

`1 / pitch` needs a lowest pitch. Today `.transpose` refuses what leaves the MIDI range 0 to 127, but `note("-1")` and
`note("128")` play. **A written pitch outside 0 to 127 is refused too.** Then `pitch` goes from 8.18 to 12544 Hz, and `1 / pitch` is
at most 0.123 seconds. Without this, each string would keep 2 seconds of past.

## Exact, and not averaged

`.warm` and `.fold` are averaged between two samples ([ADR-0061](../decisions/0061-a-bent-wave-is-averaged-between-samples.md)).
A limit has such an average as well. Measured on a sine at 48 kHz, wrong tones against right ones:

| | clip, driven 1.5 times | clip, driven 8 times | rectify |
|---|---|---|---|
| 223 Hz | -70, averaged -77 dB | -54, -61 | -59, -66 |
| 1770 Hz | -43, -50 | -27, -33 | -32, -38 |
| 3527 Hz | -31, -37 | -15, -22 | -24, -31 |

**The three words are exact at each sample, as `+` and `*` are.** The average gains 6 to 7 dB everywhere. But everything that goes
through a limit would come half a sample late and lose 2 dB at 10 kHz, also while the limit is not reached. Most uses
are controls and guards, where that is only harm. `x.atLeast(b)` could also be below a `b` that moves, and the rule for
divisors would no longer hold. A word that bends a wave for its sound is averaged, and a calculation is exact: that is the line
between them. The guide says that a hard clip of high notes is better done with `.warm`.

## Parts

**`dsp.Range`**, new: the numbers between which something stays, `least` and `most`, each of which can be infinite. It
has the sum, the product, the quotient, both limits, and `away_from_0`. Today `instrument` has `(Double, Double)?` with the rules
for sums and products written out, and `graph` has the largest size of each node with the same rules once more. Both use
`Range`. What is not known is a `Range` without ends and not `None`: only so is `loudness.atLeast(0.05)` known to
be 0.05 or more.

**`dsp.Calculation`**, new: `Divide`, `AtLeast`, `AtMost`. It has the sample loop and what `Range` it gives. A result that is not
finite is 0. No text can cause that, but a patch built in MoonBit can.

**One graph node**, `Calculate(left, right, calculation)`, without state. `Mix` and `Mul` stay as they are.

| Question | Answer for the node |
|---|---|
| What is left when the note is over? | 0 divided by anything is 0. Else the same calculation of what both leave, in `Float` |
| How much louder can it get in a loop? | A limit: the larger of what goes in on both sides, as no two sounds get farther apart. A quotient: 1 over how near the divisor comes to 0, or nobody knows if the divisor hears the loop |
| How long does it ring? | A quotient as long as `left`, times that gain. A limit as long as the longer of both, as a sum |

The loop rule reads the divisor's `Range` from the graph and not from the text, as a patch can also be built without a text. For this
`LoopGrowth::most` becomes a `Range` for each node.

## What it costs

About 350 lines without tests, and as many with them. In the trial a `tanh` written with such
parts took 23 ns and one kernel 4 ns, so what is used often still deserves a part of its own.

## Steps

One PR, with a commit each:

1. `dsp.Range`, and `instrument` and `graph` use it. Nothing sounds different.
2. Pitches outside 0 to 127 are refused.
3. `Calculation`, the node, its three answers above.
4. The three words, the refusal, the guide, an example, an ADR.

## How it is checked

- Hand-worked values for each calculation and each `Range`, with ends that are infinite, on both sides of 0.
- For random inputs, a result is in the `Range` that was said. This test has to fail if an end is moved.
- Every divisor that can come to 0 is refused at its place in the text, among them a past (`y.ago(1)` begins at 0) and the first
  sample of a `.rate`.
- `0.8 * self.ago(0.25).atMost(1).atLeast(-1)` is not turned down. One with 1.2 is, and so is one that divides by what hears itself.
- A struck sound that is divided and limited ends by itself, on `native` and `wasm-gc`.
- No allocation while rendering.
- The sounds above and the string are rendered, for the ear.

## Not part of this

- **`round` and a power.** `round` would put pitches on overtones, and a power gives decibels and semitones. Each needs a use first.
- **A string that surely gets weaker.** `self.ago(1 / pitch).lpf(3000)` plays, but a filter in a loop whose time a score
  sets counts as one that could grow, so it fades by 10 dB a second after the note. That belongs to #842.
- **`push` in a filter**, from another trial.
