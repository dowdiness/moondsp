# Count the notes a block really meets

- **Status:** Built
- **Date:** 2026-12-29
- **Refines:** [ADR-0039](../decisions/0039-pattern-documents-carry-their-query-cost.md)
- **Issue:** [#827](https://github.com/dowdiness/moondsp/issues/827)

## The problem

A score is refused when a block could meet more than 256 notes. The number compared
is an upper bound, and it was often far above what the score can do. The song of #819 was
refused for 273 and starts 154. A section that counted 194 played once and was refused when
played twice in a row, for 388, though no block meets twice as many notes.

## One idea

What a block meets is of two kinds, and only one of them grows with the block:

- **share**: how much of each note's length lies in the block, added up.
- **cuts**: the ends that the block clips.

There are never more notes than `share + cuts`. Two rules follow:

- `.ply(n)` multiplies the share by `n` and leaves the cuts, since each end still cuts
  one copy.
- Parts that follow one another divide the block between them. Their shares add up only
  while they sound together. Their cuts always add up.

## Decision

1. **Both counts use the two rules.** One count is made from the text before compiling
   (`score/cost_algebra.mbt`) and can name the line. The other is made from the compiled score
   (`internal/score_program/build/cost.mbt`). A score composed in code, one that the
   browser compiles and an export only pass the second, so it goes on refusing.

2. **The text's count** already had a part that grows, `d`, and a part that does not, `r`.
   `r` is now a bound on the cuts: one note alone can be cut at both ends, so its
   `inside` is 2.

3. **The compiled count is an `Amount`**: `count`, `share` and `fixed`, which for notes is the cuts.
   The amount is at most `count` and at most `share + fixed`. All five compiled amounts (notes, note copies, lookups,
   steps and control reads) are measured so, and all follow the rule for parts.
   The share must stay in proportion to the width. Of two bounds on the same amount,
   the smaller `count` and `fixed` are kept, but not the smaller share.

4. **The player counts before it writes.** For each note it finds the first and the last copy
   inside the block by halving. It then writes the kept copies from the back. It
   uses no more rows than it keeps, where it reserved `n` for each note before.

The limits do not change, and every figure stays an upper bound.

## What it changes

| Score | Before | Now | Notes found |
|---|---|---|---|
| The song of #819 | 273 | 171 | 154 |
| Seven rolls | 351 | 253 | 243 |

- Of 16 scores that were refused while #819 was tried out, nine play unchanged. Three stay
  over notes at once, three over pattern work and one over time precision.
- Of 320 random scores and songs, given to the old and the new command, none was
  accepted only by the old one, and no exported score had more notes in a block than
  its count. Compiled, 6,602 more were met by 1.5 million blocks of many widths, and no block
  spent more than was counted of any of the five amounts.
- Rendering costs no more than before. Eight cycles at 1000 bpm took 1.5 s for a
  score accepted before (247 of 256) and 1.3 s for the heaviest newly accepted one tried
  (185 of 256), with the native command. This was not measured in an AudioWorklet.

## What it does not do

A count can still be far above what is met. With 96 parts at once, cuts alone count 192.

## Rejected

- **Raise the limits.** The count would still say something untrue, and advice from it would
  still ask for changes that are not needed.
- **Judge by the text's count alone.** Scores without text would have no judge.
- **Judge by the compiled count alone.** The editor and the line of a mistake need the count
  before compiling.
- **Count by playing.** Songs can be long and random choices do not repeat, so it is
  no upper bound.
