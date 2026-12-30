# Measure a range of cycles

- **Status:** Proposed
- **Date:** 2026-12-30
- **Builds on:** [ADR-0051](../decisions/0051-layers-are-measured-from-one-performance.md),
  [ADR-0052](../decisions/0052-a-render-chooses-its-length.md),
  [ADR-0057](../decisions/0057-one-command-plays-a-score.md)
- **Issue:** [#745](https://github.com/dowdiness/moondsp/issues/745)

## The problem

After an edit to one chorus, `moondsp` plays the whole song again. The author wants the
levels of the chorus as they are in the song, in a time that depends on the chorus.

To begin in the middle is easy. `Clock::advance` moves the clock, and the score answers
for any time. In all 23 scores that were tried, the same number of notes started in the range as in a whole
render. What is hard is the past: a held note, a room or a delay can reach into the
range, and nothing in the result shows that it is missing.

## What was tried

Four throwaway candidates, compared with the same frames of a whole render. The scores
in the first two columns were written before any result was seen, and not shown to the
other authors. The range in the delay score is near the beginning, so the 0.00 dB there
only says that both played from cycle 0; the delay with feedback 0.95 is the real test.

| Candidate | Held note of 30 s | Delay, feedback 0.9 | What went wrong elsewhere | Lines |
|---|---|---|---|---|
| Begin a fixed 8 s early | up to -9.2 dB | up to -0.84 dB | long pads -0.29 dB | about 10 in the engine, no interface |
| Cut a new score out of the song, begin by need, 24 s at most | 0.00 dB | 0.00 dB | delay with feedback 0.95 -1.34 dB; by its author's report, a note of 64 s was missing | about 1450 |
| Walk from cycle 0, start only the notes that reach in | 0.00 dB | 0.00 dB | stolen voices +4.19 dB; delay with feedback 0.95 -1.80 dB; by its author's report, a sound with its own long decay was silent | about 490 |
| No range: play all at 12 kHz | not tried | not tried | by its author's report, hats 21 dB too low | about 160 |

Every large error has the same cause: a limit on how far to look back, or a guess about
how long a sound lasts. A warning beside a wrong number does not help much, because the
author cannot hear which one is wrong.

## Decision

1. **`--cycles 16..32` measures that range.** This is how the report writes the place of a
   part, so it can be copied from there. There is one form, for songs and patterns alike.
   It cannot stand beside `--loop`.
   One number is refused, since `8` could be a length or a place: the message shows the
   form, `0..8`.
2. **The result is that of the whole score.** The score begins early enough, and if it is
   not known what is early enough, it begins at cycle 0. So the time can vary, and the
   numbers do not. There is no limit in seconds, no error to report and no option for it.
3. **Early enough is known from the score,** going back from the start of the range by
   - the time that the shared effects that are used need to fall by 75 dB, one after
     another where they are in a row;
   - the longest time that a sound of the score can last after its note;
   - then to the start of the earliest note that is held there.
4. **A sound says how long it lasts after its note, or that this is not known.** It is
   read from the parts of its patch (`Patch::tail`): a product is over with its first
   factor, a sum with its last term, a filter rings by its resonance and lowest cutoff,
   and a loop is over when all its turns to come are 75 dB down. Not known are a loop that
   does not get weaker, and an effect after a phrase in which something moves by itself,
   as `sine(0.3)`: where that is depends on all that was played before.
5. **The report says from where the score was played, and why, if that is cycle 0** and the
   range is not near it: `Played from the beginning, because .sway moves by itself.`
6. **`-o` writes the range,** with what sounds in it from before, and without a ring.
   Notes count their place from its start, as in a loop.

The engine gets one thing: a cue can start at a frame, a multiple of the block, so that
signals move at the same frames as in a whole render. The path of the audio thread
does not change.

## Not taken

- **Cutting a new score.** It was right wherever it began early enough, but it needs a
  second form of every score, song and part number, for what one move of the clock does.
- **Starting only the notes that reach in.** It is quicker for a very long note. But which
  voice is stolen depends on the notes left out.
- **`--only`.** It says what it does, but `--only drums` looks as natural, and that is
  something else.
- **Names of parts.** A pattern has none, and a chorus is often several parts.

## How often a sound knows its end

Rule 4 was built first, because the range saves little if the answer is often "not known".
At first a sound that hears itself did not know its end. But nearly every `ago` in the
examples and the documents is an echo or a sway, so the turns of a loop are now counted.

- All 28 built-in sounds know it. None is heard after it, and it is at most 0.4 s too long.
- In 43 scores (the examples, the test fixtures and those of the trials) every sound of a
  note and every echo knows it. `sway` does not: 3 scores with it begin at cycle 0.
- 132 loops, with filters and with times that move, were all silent after it. It is
  loose there: the nearest was heard for 77% of it, and half of them for less than 30%.
- An echo that keeps 0.9 takes 33 s to fall by 75 dB, so its song begins that much earlier.

## Not known yet

- How the time compares in an idle machine. One candidate took an eighth of the time for
  8 of 88 cycles, by its author's measurement.

## Size

About 580 lines and 440 of tests: the plan 120, the held note 60, the life of a sound 290,
the report and the meter 60, the command 40, the engine 15.
