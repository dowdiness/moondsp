# Count the notes a block really starts

- **Status:** Design, tried in a throwaway prototype, not reviewed. Nothing is built
- **Date:** 2026-12-29
- **Refines:** [ADR-0039](../decisions/0039-pattern-documents-carry-their-query-cost.md)
- **Issue:** [#827](https://github.com/dowdiness/moondsp/issues/827)

## The problem

A score is refused when a block could start more than 256 notes. The number compared
is an upper bound, and it is often far above what the score can do. The song of #819 is
refused for 273 and starts 154. A lead with two `.off` and two `.ply` is
refused for 550, and the fullest block found has 18.

## One idea

The notes in a block are of two kinds, and only one of them grows:

- **share**: how much of each note's length lies in the block, added up. It grows with
  the block. `.ply(n)` multiplies it by `n`.
- **cuts**: the ends that the block clips. `.ply(n)` leaves them as they are, since
  each end still cuts one copy.

There are never more notes than `share + cuts`. Each part of the present count that
is too large multiplies or repeats something that should be one of these.

| Where | Today | With the two kinds |
|---|---|---|
| `.ply(n)` | `n × (share + cuts)` | `n × share + cuts` |
| Where one part follows another | Each part is counted over the whole block | They share the block: the largest `share` of parts that sound together, plus the `cuts` of all |
| The compiled score | Counted again by another rule, and refused by either | Notes at once are judged once |
| The player's `.ply` | Reserves `n` places for each note, then drops most | Counts the copies it keeps, then reserves those |

The second row matters most for songs. `s("hh*256").ply(40)` counts 194 and plays.
A song that plays that section twice in a row counts 388 and is refused, though no block
starts more notes than before.

## Decision

1. **`.ply(n)` multiplies the share only.** In `score/cost_algebra.mbt` a bound already
   has a part that grows, `d`, and a part that does not, `r`. `r` becomes a bound on
   the cuts: one note alone can be cut at both ends, so its `inside` is 2, not 1.

2. **The score's text decides notes at once.** The compiled count stops refusing them.
   The first count is made before compiling, can name the line, and is what Live
   shows. The limit of 256 guards no buffer. The player's buffer holds 512 rows, and
   "note copies" of the compiled score guards it as before.

3. **The compiled count keeps rows as count, share and cuts.** It still needs the rows
   to work out control reads, note copies and pattern steps. After `.ply(n)`
   the count is the smaller of `n × count` and `n × share + cuts`, so it is never larger
   than today's. A control multiplies all three by its reads for each note.

4. **The player counts before it writes.** For each note it finds the first and the
   last copy inside the block by halving, at most 7 steps for each end. It then
   writes the kept copies from the back. Every note keeps at least one copy, so no write
   reaches a note that is still to be read. The pass that moved the kept rows together goes.

5. **Parts that follow one another share the block.** For the parts that a block can
   touch, take the largest sum of shares among those that sound at the same instant, and add the
   cuts of all. The same rule holds for pattern work. A block longer than the song
   keeps today's sum.

The limits do not change, and every figure stays an upper bound.

## What the prototype showed

- **16 refused scores of #819:** nine play unchanged. Of the seven others, three are over
  notes at once. Two of those have 275 and 288 notes in one block, and the third
  could not be counted. The other four are over pattern work or time precision.
- **340 random scores and songs, by the old and the new command:** 315 were accepted by
  both, 24 only by the new one, one by neither, and none only by the old one. No block
  of an exported score started more notes than the count it was given, where the report gave one, or
  more than 256.
- **The 605 tests of `mini`:** 602 pass. They compare each row of the compiled player with a second
  implementation, and its counters with the compiled bound. The three that fail state the rules
  that change: the second limit, and doubling where a part follows itself (twice).
- **`cli/check`, before the rule for parts:** nine of 31 tests fail. Each uses `.ply` or `.every`
  to go over a limit and needs another score.

| Score | Today | Prototype | Notes found |
|---|---|---|---|
| The song of #819 | 273 | 171 | 154 |
| Seven rolls | 351 | 253 | 243 |
| Two rolls | 284 | 80 | 75 |
| Four steps `*64`, `.ply(56)` | 276 | 166 | 162 |

## What it does not do

- **Note copies, control reads, pattern steps and lookups still add up where parts meet.**
  Each is a product of several counts, and it is not shown that two short pieces cost no more
  than one long piece. A section above half of one of these limits is still refused
  when it is played twice in a row. It is a separate problem, not solved here.
- **The number for a layer can still pass the number for the whole.** Each is a bound of its own.

## Before it can be merged

- A property test for the first count against the compiled player, for patterns and
  for songs whose parts meet, that fails when the cuts are left out.
- The accepted scores of the docs and tests stay accepted.
- The search in the player must not allocate. The prototype used closures, which may.
- Scores that start close to 256 real notes in a block were refused until now. The heaviest are
  measured in the AudioWorklet. If a block is late, the work limit is what has to change, not
  this count.
- ADR-0039 gets an amendment: what `r` means, and that notes at once are judged once.

## Size

About 200 lines of code in seven files, from the prototype, and about 200 of tests.
Most of the code is in `internal/score_program/build/cost.mbt`.

**Smaller:** only decisions 1 and 2, about 10 lines. The song of #819 plays and six of the 16
do. A section played twice in a row still counts twice, and the lead that
starts 18 notes is still refused.

## Rejected

- **Raise the limits.** The count would still say something untrue, and advice from it would
  still ask for changes that are not needed.
- **Count by playing.** Songs can be long and random choices do not repeat, so it is
  no upper bound.
- **Judge by the compiled count and drop the first.** Live and the line of a mistake need
  the count before compiling.
- **Give `n` down to each note, and count its copies there.** Exact for one `.ply`, but
  the rows between the note and the `.ply` need the count without it.
