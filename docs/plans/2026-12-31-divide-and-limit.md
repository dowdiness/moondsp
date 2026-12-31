# Dividing by what moves, and limits

- **Status:** Accepted, built
- **Date:** 2026-12-31
- **Issue:** #858
- **Scope:** the notation of sounds. `dsp`, `graph` and `instrument` get the parts for it.

## Problem

A sound can add, multiply, filter, delay and bend. It cannot say "divided by how loud it is", "not below" or "the larger
of the two". So a compressor, a gate, a rectifier, a pulse whose width moves and a string at the pitch of the note
(`self.ago(1 / max(pitch, 20))`) cannot be written, and each would have to be built in as a part of its own.

`docs/plans/2026-12-28-sounds-after-a-phrase.md` kept division refused, and left strings to a ready part. This
design replaces that. What it has to answer is how loud `x / y` gets when `y` comes to 0.

## What is written

| Written | Gives |
|---|---|
| `a / b` | the quotient, also where `b` moves, if the text says that `b` stays away from 0 |
| `max(a, b)` | the larger of the two at each moment |
| `min(a, b)` | the smaller of the two at each moment |

```text
sound even(signal) {
  let loudness = max(signal, -signal).lpf(5);
  output 0.3 * signal / max(loudness, 0.25);
}

sound pulse(pitch, width = 0.2) {
  output 0.2 * min(max(1000 * (saw(pitch) - width), -1), 1) * decay(0.5);
}
```

The limit of 0.25 says that nothing gets more than 4 times as loud. It also holds the start of a note, where
`loudness` is still near 0. Computed for a sine at full scale: the start peaks at 1.2, and it settles at 0.47. With
0.05 the start would peak at 6.

`max` and `min` stand alone, as `sine(pitch)` does, and not after a dot. Their two values are equals, as those of a `+` are, and
`x.max(1)` would read as "at most 1", which is the opposite. Who writes it is told `max(a, b)`.

## A divisor stays away from 0

**`a / b` is refused unless `b` surely stays 0.001 or more away from 0, on one side.** The message says what to write:

> this can come to 0, and nothing can be divided by that; keep it away from 0, as in max(x, 0.01)

- `x / (2 + sine(1))` is fine, as that goes from 1 to 3. `x / decay(1)` is refused, as that ends at 0.
- An input of a note can be anything, so it needs a limit: `x / max(amount, 0.1)`. After a phrase the brackets say
  what it can be.
- The rule is the one that times already have: `.ago(time)` is refused after a phrase where nothing says how long the time gets.
- So a division makes nothing more than 1000 times as loud. The engine holds a divisor at that same 0.001, on its side of 0. A patch built in
  MoonBit can get there, and a text with numbers so large that `Float` rounds the rest away. The bound holds for them too.
- A written number can still be any but 0.

The trial let everything through. It took 0.000001 for what was nearer to 0, and cut results at 1000000000. A text then
looks right and can be a million times too loud at the start of a note. A mistake that is refused where it is written is better than
a number that nobody chose. The refusal does not make a sound safe by itself: the author still chooses the limit, as above.

### The pitch of a note

Nothing limits `pitch`: `note("-1")` plays, though `.transpose` refuses what leaves 0 to 127. So a string is
`self.ago(1 / max(pitch, 20))`. That also says that it keeps at most 0.05 seconds of past, and not 2. Mini does not
change for this. Whether it should refuse `note("-1")` is a question of its own.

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
are controls and guards, where that is only harm. `max(x, b)` could also be below a `b` that moves, and the rule for
divisors would no longer hold. A word that bends a wave for its sound is averaged, and a calculation is exact: that is the line
between them. The guide says that a hard clip of high notes is better done with `.warm`.

## Parts

**`dsp.Range`**, new: the numbers between which something stays, `least` and `most`, each of which can be infinite. It
has the sum, the product, the quotient and both limits, and says how near it comes to 0. Today `instrument` has `(Double, Double)?` with the rules
for sums and products written out, and `graph` has the largest size of each node with the same rules once more. Both use
`Range`. What is not known is a `Range` without ends and not `None`: only so is `max(loudness, 0.05)` known to
be 0.05 or more. 0 times an end that is infinite is 0. Where `instrument` asks today whether a range is known, as for the
longest time of an `.ago`, it asks whether that end is finite.

**`dsp.Calculation`**, new: `Divide`, `Max`, `Min`. It has the sample loop and what `Range` it gives.

**One graph node**, `Calculate(left, right, calculation)`, without state. `Mix` stays as it is, and `Mul` later became a `Calculate` too.

| Question | Answer for the node |
|---|---|
| What is left when the note is over? | 0 divided by anything is 0. Else the same calculation of what both leave, in `Float` |
| How much louder can it get in a loop? | `max` and `min`: what goes in on both sides, `sqrt(a² + b²)` where both hear the loop, as they can be far apart at different moments. A quotient: 1 over how near the divisor comes to 0, or nobody knows if the divisor hears the loop |
| How long does it ring? | A quotient as long as `left`, times that gain. `max` and `min` until both stand still, if what is left then is 0 |

The loop rule reads the divisor's `Range` from the graph and not from the text, as a patch can also be built without a text. For this
`LoopGrowth::most` becomes a `Range` for each node.

## What it costs

About 350 lines without tests, and as many with them. In the trial a `tanh` written with such
parts took 23 ns and one kernel 4 ns, so what is used often still deserves a part of its own.

## Steps

One PR, with a commit each:

1. `dsp.Range`, and `instrument` and `graph` use it. A `Range` can be narrower than the size that was known before:
   `decay(1) - 1` was 2 at most and is 1. So a loop that counted as one that could grow can now count as one that ends. The
   scores and sounds of the repository are rendered before and after, and each difference is explained in the PR.
2. `Calculation`, the node, its three answers above.
3. The three words and the refusal.

What else a new part touches, from the last two: `graph/patch.mbt` with a method on `Signal`, the vocabulary of the graph, both allocation
audits, the benchmark with a dated record, `docs/sound-notation.md` with the table between `LIVE_PARTS` marks,
`docs/technical-reference.md`, `docs/blueprint.md`, an ADR, the changelog, and `NodeKind`, which gets one more (breaking).

## How it is checked

- Hand-worked values for each calculation and each `Range`, with ends that are infinite, on both sides of 0.
- For random inputs, a result is in the `Range` that was said. This test has to fail if an end is moved.
- Every divisor that can come to 0 is refused at its place in the text, among them a past, as `y.ago(1)` begins at 0.
- What a `.rate` holds is in the range of what it takes, from the first sample on.
- `0.8 * max(min(self.ago(0.25), 1), -1)` is not turned down. One with 1.2 is, and so is one that divides by what hears itself.
- A struck sound that is divided and limited ends by itself, on `native` and `wasm-gc`.
- No allocation while rendering.
- The sounds above and the string are rendered, for the ear.

## Not part of this

- **`round` and a power.** `round` would put pitches on overtones, and a power gives decibels and semitones. Each needs a use first.
- **A string that surely gets weaker.** `self.ago(1 / max(pitch, 20)).lpf(3000)` plays, but a filter in a loop whose time a score
  sets counts as one that could grow, so it fades by 10 dB a second after the note. That belongs to #842.
- **`push` in a filter**, from another trial.
