# Counts that make room

- **Status:** Design, not reviewed. Nothing is built
- **Date:** 2026-12-29
- **Builds on:** [ADR-0054](../decisions/0054-one-report-to-read.md),
  [ADR-0058](../decisions/0058-the-command-teaches-the-score.md)
- **Issue:** [#819](https://github.com/dowdiness/moondsp/issues/819)

## The problem

A score over a playback limit is refused with the names of its heaviest layers and
an aim, such as "let fewer notes start together". It gives no line and nothing to
edit.

## What was tried

**Reading the cause from the costs.** The cost of a score is a tree, so the heaviest
branch can be named. That is a guess about the edit. In this score the heaviest
layer is `wet`, on line 2, and the numbers to change are on lines 1 and 3:

```text
let rain = s("shaker*256");
let wet = rain.gain(0.05).room(0.3);
stack(wet, wet.ply(52), s("bd*4"))
```

**Changing a count and checking again.** A throwaway probe lowered each count of a
score and asked the same check whether it passes. The scores were written for this,
so they show what can happen, not how often.

| Score | Limit | Counts | Works alone | Checks | Time |
|---|---|---|---|---|---|
| The issue's song, `.ply(52)` | notes at once, 106% | 4 | `*227`, `.ply(48)` | 19 | 0.26 s |
| The score above | notes at once, 101% | 3 | `*251`, `.ply(51)` | 19 | 0.22 s |
| A lead with `.ply(24).fast(16)` | pattern work, 163% | 4 | `.ply(14)` only | 10 | 0.14 s |
| 7 equal layers | notes at once, 137% | 21 | none | 11 | 0.17 s |
| 984 counts | notes at once, 20343% | 984 | none | 1 | 0.04 s |
| An accepted score, to get under half | notes at once, 91% | 3 | `*56`, `.ply(25)` | 19 | 0.23 s |

One check takes about 11 ms, or 36 ms for the largest scores. In the third row the
present advice, "play fewer layers together", misses the count that works.

## Decision

1. **Every share has its line.** The list of shares becomes a table with `Line`,
   `Layer` and `Share`, like the table of layers in the report. The refusal starts
   with `file:line:column` of the largest share. What has no place in the text,
   such as the reads that held notes reserve, shows `-`.

2. **The command names counts that work, and has checked each.** A count is a whole
   number above 1 in `*n`, `.ply(n)` or `.fast(n)`. The parser says where they are,
   so a pitch, a length or a number in a name is never one.

   ```text
   song.mini:5:5: the score is over the limit for notes at once (272 of 256, 106%) around cycle 4
     Line  Layer           Share
        5  rain in ride      94%
        2  chords in ride     3%
     Any one of these makes room:
       line 5: *227 in place of *256
       line 5: .ply(48) in place of .ply(52)
   ```

   All counts are considered, not those of the heaviest layer, for the reason
   above. Up to four are shown, in the order of the text.

3. **When no count is enough alone, it says so and names kinds of edit.** For
   "notes at once": lower several of `*n`, `.ply` and `.fast`, or play fewer layers
   or notes in a chord together. `PlaybackBudget::advice` holds these words, and
   each one names something that can be written or removed.

4. **An accepted score at half of a limit or more gets the same.** The counts are
   then those that bring it under half, where the advice ends.

5. **Only the command searches.** Live shows the refusal while an author types, and
   gets the lines but not the counts. `mini` gives the places of the counts,
   `cli/check` does the checks, since it has the player that decides.

## The search

- Lower a group of counts to 1. If the score still does not pass, none of them is
  enough alone, and the group is dropped. Otherwise halve it, down to single counts.
- For a single count, halve the distance between 1, which passes, and the written
  value, which does not. The value shown is one that passed. That it is the largest
  is not promised.
- Both steps assume that lowering a count does not raise a cost. Where that is false
  a count may be missed, but no wrong one is shown.
- It ends after 64 checks and shows what it has found. A score just over its limit
  with a hundred small layers could otherwise take seconds.

## Changes

| Where | What | Lines, about |
|---|---|---|
| `mini/budget.mbt`, `budget_words.mbt`, `score_layers.mbt`, `score_compile.mbt`, `playback_admission.mbt` | A place for each source of a cost; the table; the advice | 90 |
| `mini` parser | The places of the counts | 40 |
| `cli/check` | The search and its lines | 90 |
| Tests | Places, each kind of count, no count, near a limit, the bound, and a property: every count shown passes | 170 |

`BudgetSource::Layer` and `Section` get a place, which changes about 30 lines in
existing tests.

## Rejected

- **Only the line and better words.** About 60 lines in place of 220 without tests.
  The author still has to guess which count matters, and the line can be the wrong
  one to edit.
- **Name the call that multiplies the notes most.** It needs a second account of
  costs for each limit, and does not say whether the edit is enough.
- **Search every number.** Section lengths and MIDI notes would be tried, and one
  that happened to pass would be shown as a fix.
- **Lower the tempo.** It makes room in every layer, but changes the whole piece.
- **Fractions such as `.fast(1.0123)`.** They decide the limit for time precision,
  where a smaller number does not help. The advice there stays "divide time into
  simpler fractions".
