# A score over a playback limit

- **Status:** Design, not reviewed. Nothing is built
- **Date:** 2026-12-29
- **Builds on:** [ADR-0039](../decisions/0039-pattern-documents-carry-their-query-cost.md),
  [ADR-0054](../decisions/0054-one-report-to-read.md),
  [ADR-0058](../decisions/0058-the-command-teaches-the-score.md)
- **Issue:** [#819](https://github.com/dowdiness/moondsp/issues/819)

## The problem

A score over a playback limit is refused with the names of its heaviest layers and
an aim, such as "let fewer notes start together". It gives no line and nothing to
edit.

There is a problem before that one. The number in the refusal is an upper bound,
and often a loose one. The song in the issue is refused for 273 notes at once.
The fullest block found in it has 154, and the limit is 256. Advice on how to
lower such a number changes music that could have been played as written.

## What was tried

Four throwaway candidates, on the same scores:

| Candidate | Added code | What it showed |
|---|---|---|
| Name single counts that work, each checked | about 220 lines, estimated | Nothing to say for 6 of 16 refused scores |
| Show the multiplication | about 850 lines | Exact for one of the two estimates of notes at once, and not for other limits. A row can be long to read |
| Hand over a checked diff | about 2,900 lines | Always an answer for the 16 scores, but it guesses what matters: it removed all the effects of a pad, and 952 items of a dense stack |
| Show each call with its count, and the notes really there | 962 lines | The cause is easy to see, for every limit decided from the text. The edit is left to the author |

The second and the fourth found the loose bound independently.

**Refused for notes at once, against the notes found in the fullest block.** A
block is at most 1/90 of a cycle, which is 128 frames at 1000 bpm. "Found" is a
search of some cycles, so it is a lower bound. The scores were written to break
limits, so they do not show how often this happens in real songs.

| Score | Refused for | Found |
|---|---|---|
| The issue's song | 273 | 154 |
| `wet.ply(52)` | 259 | 152 |
| A roll where two parts meet | 506 | 172 |
| Seven rolls | 351 | 243 |
| A lead with two `.off` and two `.ply` | 550 | 18 |
| Two rolls | 284 | 75 |
| Four steps `*64`, `.ply(56)` | 276 | 162 |
| `*64`, `.ply(12)`, `.fast(4)`, `.fast(8)` | 300 | 275 |
| 96 parts at once | 466 | 288 |
| 984 counts | 52080 | not known |

Two of ten were shown to be over the limit, and seven were not.

## Where the bound is loose

A bound has a part that grows with the stretch asked for, and a part for the notes
its two ends may cut into. For `s("shaker*256").ply(52)` it is
`256 × 52 ÷ 90 + 2 × 52`. The second part should be 2: `.ply(n)` packs notes as
closely as `.fast(n)` does, and each end still cuts only one of them.

The count is also made twice, by `score/cost_algebra.mbt` from the text and by
`mini/score_cost.mbt` from the compiled score. Both multiply everything by `n`.
Where two parts meet, both parts are counted over the whole block.

A two-line change to the first estimate passes its property tests, which compare
the bound with real queries. With the second estimate of notes at once switched off,
six of the 16 refused scores play unchanged, the issue's song among them (171 of 256).

## Decision

1. **First make the count true.** `.ply(n)` multiplies the part that grows with the
   stretch, not the notes at the ends. Both estimates follow the same rule,
   or notes at once are estimated in one place. The bound stays a bound: a score
   that passes never exceeds the limit. The limits stay as they are.

2. **Then show each call with its count.** One table replaces the list of shares.
   The refusal starts with the place where the count rises most.

   ```text
   song.mini:1:35: the score is over the limit for notes at once (278 of 256, 108%)
     Place  Code         Layer  Counted
     1:9    s("hh*64")   g            3
     1:19     .ply(12)               11
     1:27     .fast(4)               37
     1:35     .fast(8)              276
   ```

   These counts are worked out by hand from the rule in the first step. The table shows
   the cause for pattern work and time precision too, where
   there is often no single number to lower.

3. **Then name an edit that was checked.** Each `*n`, `.ply(n)` and `.fast(n)` is
   lowered alone until the score plays. If none is enough alone, all of
   them are lowered by the same factor. If that is not enough either, the command
   says so, and the table shows what to remove. It never chooses what to remove.

4. **An accepted score at half of a limit or more gets the same table and edits.**

5. **Live gets the places, not the checked edits.** `mini` gives the table as data.
   The checks need the player, and Live reads the text at every key.

The order matters. With the present count, the third step tells the author to
lower `.ply(52)` to 48 in a song that needs no change.

## The first step is separate work

It changes which scores play, in the browser as well as in the command, so it gets
its own issue and pull request. It needs:

- a property test over compiled queries for the second estimate, like the one the
  first has;
- the most demanding scores that are newly accepted, measured in the AudioWorklet;
- a decision on whether the second estimate of notes at once can go.

The place where two parts meet is looked at there too. Whether the bound can be
tightened there is not known yet.

The examples and the third step are measured again after it, since the scores that
are still refused will be other ones.

## Not taken from the candidates

- **The arithmetic in full.** It is exact for one limit and one estimate. The counts
  in the table say the same in one number for each call.
- **A diff.** Two small edits are easier to read as `.ply(14) in place of .ply(24)`.
- **Removing effects, layers or notes.** The command cannot know which of them matter.
- **The notes really there, as a column.** It shows that a bound is loose. Once the
  bound is close it says little, and it means playing up to 8 cycles.

## Size

| Step | Lines, about |
|---|---|
| The count | 2 for the first estimate; the second is not designed yet |
| The table | 300, and 150 of tests |
| The checked edits | 130, and 100 of tests |

These are estimates from the candidates, not measurements.
