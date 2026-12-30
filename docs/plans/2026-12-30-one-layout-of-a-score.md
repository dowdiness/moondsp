# One layout of a score

- **Status:** Accepted, built
- **Date:** 2026-12-30
- **Scope:** `internal/score_program`, `song`, and the code in `scheduler`, `player`, `mini` and
  `palette` that uses their numbers. What is heard and what playing costs do not change. A score is a little smaller, so
  one that was just too large for the compiler can fit now.

## Problem

A compiled score is one row of numbers. `core` reads it through types: `Node`, `RouteStep`, `PartRow`. `song`
cannot see these types, so it writes the numbers by offsets of its own: `words[offset + 3]`. Each fact about where
something stands is written twice, in two packages, and nothing compares the two.

## Decision

A package `internal/score_program/layout` says what stands where, for the one that writes and the one that reads.

- **It has** the types of `core/layout.mbt` and `core/node.mbt`, and beside each of them how it is written.
- **It does not have** what the numbers mean in time or sound. Whether a `Degrade` leaves out a note, and where a
  `Scramble` reads, stay in `core`, as private methods on the types.
- **It imports** `control`, because a key says which instrument it belongs to, and nothing else of moondsp.
- `core`, `build` and `song` import it, and the tests of `mini`. `scripts/check-architecture-boundaries.sh` allows that.

### Writing

What is written at once is a record: a value with names, and `to_words`, which gives its numbers. `NodeRecord` has a case for
each operation. `ScoreWriter` of `song` only appends records and says where in the text it was when there is no
room. It knows no offset.

What is filled in later, a table of routes or of members, has its place from the same function for both sides:
`PatternTable::member_slot(i)` is where `member_row(i)` reads.

A test writes each record and reads it back through the types.

### Fewer numbers

| Now | Then |
|---|---|
| A section has the letters of its name | Nothing reads them. Gone |
| A pattern has the end of its last member | Nothing reads it. Gone |
| The score has the window and the comparisons that it was measured for | Nothing reads them. Gone |
| The header has a highest tempo of 1000000, and `seal` writes another over it | It stands once, with what was measured |
| `Slow` is an operation | It is written as `Fast` at the reciprocal rate |
| Operations have the numbers 0 to 30 with four gaps, and `Unknown` for these | 0 to 25, by their order in one list, and no `Unknown`. A number that is none aborts by its index |

Only the numbers of a `Slow` change. Its address and its seed keep the word, so `.slow(3).degradeBy(0.4)` leaves out the
same notes. A song that does not repeat has a highest tempo too, the highest that there is.

## One walk along a route

Who reads a route has to know the same rule: a note passes each step, a sounding note may stop at an effect, an
effect stops at the next one, and what is about sound outside of an effect is not about the note.

| Who goes along a route | Now |
|---|---|
| `read_route`: reads the controls of a note that starts, of one that sounds, and of an effect | the walk |
| `choose_controls`: which controls of a note change while it sounds | the walk, for a note that sounds |
| `count_reads` and `follower_read_cost`: what reading these costs | the walk, for a note that sounds |
| `effect_read_cost`: what an effect costs | the walk, for an effect |
| `mark_sets`: whether a filter is set after an effect | the walk, for an effect |
| `signal_serial`: which signal moves a control | the walk, once for all controls: `copy_signals` |
| `effect_on_route`: the innermost effect | its own loop. It asks for no control |
| `onset_reads_on_route`: the most that a note costs, whatever plays it | its own loop. It counts every control |

One object `RouteWalk` knows the rule, with the reading (`Onset`, `Follow`, `Effect`) that it is made for. It counts the
steps it passes. A reader and a follower have one each, use it again, and allocate nothing.

What a score is said to cost stays as it is. In particular the count for a note that starts still takes every control on its
route, whatever instrument it is for.

## One number of a pool

`palette.Sound::pool` says which pool plays a sound: 0 for the samples, then one for each instrument. `song` and
`scheduler` ask it, and `build`, which does not know sounds, is given it.

## None is `None`

- `scheduler.Onset::part_index` is `Int32?`. It was −1 for a pattern.
- A value of a written effect that does not change has no node: `Int32?`, as the packages that pass it on do not see the
  layout. It was 0.
- The context of an effect in a route that is being written is `None` when there is none. The step around it is
  `no_step`, as the layout has it.

A score as words still has −1 and 0 for these, in the one place that writes and reads them.

## Order of the work

1. The package, moved. The words of the scores that are compared stay the same.
2. `song` writes records. The words stay the same, but for the place of a pan of `.jux`.
3. Fewer numbers. Notes, controls and costs of these scores stay the same.
4. One walk. 5. One number of a pool. 6. `None`.

Reading a score while it plays, and compiling one, are measured before and after:
[the numbers](../performance/2026-12-30-one-layout-of-a-score.md).
