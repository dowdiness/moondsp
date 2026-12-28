# ADR-0056: Sounds are written as Mini is, and the score uses their inputs

- **Status:** Accepted
- **Date:** 2026-12-27
- **Replaces:** points 1, 3 and 4 of
  [ADR-0053](0053-instruments-are-written-above-the-score.md), and what
  [ADR-0055](0055-built-in-instruments-are-written-in-the-notation.md) says about
  `.attack` and `.release`, and in point 4 of [ADR-0026](0026-sample-playback.md) that
  the envelope controls are followed
- **Related:** issue [#651](https://github.com/dowdiness/moondsp/issues/651)

## Context

A score could define instruments, but it was joined to them by the name alone. It
could not say how open a filter is or how long the fall of one note takes. The two
notations also said the same things in two ways: `400ms` and `0.4`,
`lowpass(saw(note.pitch), 2000hz)` and `.lpf(2000)`, `adsr(...)` and `.attack(...)`.
A calculation was a `process` or an `instrument`, though a bell can be both.

## Decision

1. **There is one kind of definition, `sound`.** Whether it is played by notes or used in
   another sound is up to who uses it. A score can play it when a note can fill
   all of its inputs.
2. **A sound is written as Mini is.** Times are seconds and pitches hertz, as plain
   numbers. What is worked on stands before a dot, and values are given in the order
   of the inputs. `lpf`, `attack`, `gain` and the others are the same words in both.
3. **What a sound names, a score can use.** An input `open` is written `.open(...)`,
   and takes what `.gain(...)` takes. On the sound that has it, it comes before the
   method of Mini with its name, so a new method breaks no text. A pattern on which a
   name would say both is refused.
4. **A shape is a value**, `attack(0.01).decay(0.2)`. It replaces `adsr`, whose four
   numbers did not say what they are. A sound uses it in calculations.
5. **`envelope` is the shape that a score can change, one part at a time.** The parts
   are methods, `.decay("0.1 0.6")`, and take what `.gain(...)` takes. What the score
   does not write stays as in the sound. A fall ends at the sustain, and at 0 where
   neither has one. A note of any sound keeps the parts that it starts with. Where none
   of the sounds that play it has such an envelope, they are refused. They did nothing
   and did not say so.
6. **A sound that nothing ends stops with its note**, in 5 ms. It was refused.

## Alternatives considered

- **`instrument` and `process`, or `instrument` alone.** Two words need two
  definitions of one bell, and an echo is not an instrument.
- **Units, and names in the brackets**: `decay(400ms)`, `q: 7`. They say more by themselves,
  but Mini has neither, and an author writes both in one text.
- **Shapes as steps in quotes**, `"0>1@10ms 1>0.5"`. Short, and hard to read.
- **Give a sound a whole shape**, `.level("short long")` with `let short = decay(0.1);`.
  One word changes everything, but a reader has to look for what it means, a name in
  quotes looks like a word of the language, and `.level(0.5)` looks like `.gain(0.5)`.
- **Leave `.param("open", 400)` as the only way.** It is still there for a name that a method of Mini has.

## Consequences

- Texts with `instrument` have to be rewritten. The notation was not in a release.
- The catalog says what a score can do to the envelope of a sound (`Shaping`). A patch
  of a host takes all of it if it binds the five parts, `Hold` to that of a `Shape`.
- `Adsr` has no hold, so on samples and the ten older instruments `.hold` still takes
  the place of the decay and the sustain.
- `adsr` falls in a straight line and `decay` as a struck thing does, so `brass`,
  `flute`, `lead` and `shaker` sound a little different.
- To give each note another envelope, a score writes a pattern for each part that
  differs.
- A calculation with its own memory still cannot be written.
