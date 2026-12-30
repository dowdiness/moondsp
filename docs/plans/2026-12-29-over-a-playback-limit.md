# A score over a playback limit

- **Status:** Accepted
- **Date:** 2026-12-30
- **Builds on:** [ADR-0039](../decisions/0039-pattern-documents-carry-their-query-cost.md),
  [ADR-0054](../decisions/0054-one-report-to-read.md),
  [ADR-0058](../decisions/0058-the-command-teaches-the-score.md)
- **Issue:** [#819](https://github.com/dowdiness/moondsp/issues/819)

## The problem

A score over a playback limit is refused with the names of its heaviest layers and
an aim, such as "let fewer notes start together". It gives no line and nothing to
edit.

The count itself was often too high as well. That was
[#827](https://github.com/dowdiness/moondsp/issues/827), and it is fixed: the song in
the issue now plays, and so do nine of the 16 scores that four candidates were tried on.

## What is still refused

| Score | Limit | Used | Why |
|---|---|---|---|
| `s("hh*64").ply(12).fast(4).fast(8)` | notes at once | 278 of 256 | each call multiplies the last |
| A part 96 times at once | notes at once | 466 of 256 | the parts |
| 24 stacks of 40 rolls | notes at once | 20400 of 256 | the stack, and each roll |
| 24 equal lines with `.off`, `.superimpose`, `.jux` | pattern work | 33177 of 3500 | the lines, and each call |
| 24 uses of one `let` | pattern work | 5995 of 3500 | the uses |
| Chords with `.ply`, `.fast`, `.superimpose`, `.off`, `.jux` | pattern work | 6254 of 3500 | each call multiplies the last |
| Five odd fractions | time precision | far over | each call multiplies the last |

These scores were written to break limits, so they do not show how often each
happens. Two kinds of cause are there: calls that multiply one another, and many
things that sound together. In each, the count grows along one way through the
score: from a literal, through the calls and stacks around it, to the whole.

## Decision

1. **Show that way.** From the whole score down, take the heaviest branch of each
   stack, to the literal. Print it from the literal up, each step with the count
   that the score would have if it ended there. A step that changes the count by
   less than a factor of 1.5 is left out, and more if ten steps are not enough. The way
   always ends at the figure of the refusal.

   ```text
   song.mini:1:35: the score is over the limit for notes at once (278 of 256, 108%)
     The largest shares come from:
       g (line 1)            107%
       s("bd*4") (line 2)  under 1%
     How it adds up along the heaviest single pattern:
        1:9  s("hh*64")               3
       1:19  .ply(12)                11
       1:27  .fast(4)                37
       1:35  .fast(8)               276
        2:4  2 patterns together    278
     To make room, lower a *n, .ply or .fast, or play fewer layers together.
   ```

   The shares stay. They say what is beside the heaviest way, and the steps say what
   is along it. The two can differ: a `let` in three light patterns can spend more in
   all than the one heaviest pattern. So the steps are said to be of a single pattern.

2. **Start the refusal with the step that multiplies the count the most**, or with the
   literal, if that is over the limit by itself. An editor can then go to it. The step
   that adds the most would nearly always be the last one, since each multiplies all
   before it. A stack starts where its first pattern does. Parts are written in no one
   place, so if they multiply the most, the refusal has none.

3. **Each count comes from the rule that refused the score.** A step is
   `query_cost` of the expression up to there, at the same width. There is no second
   estimate.

4. **Give the line of every named layer** in the shares.

5. **An accepted score at half of a limit or more gets the same.**

The steps are there for the limits that are counted from the text: notes at once, pattern
work and time precision. Nesting grows by one with each call, so steps would say
nothing. The other limits are counted from the compiled score and keep the shares.

Live shows the refusal and the shares, as before, and marks the place where the
refusal starts. The steps are data of the refusal, so it can show them later.

## Not taken

- **A single number that is enough, found by trying.** It was measured again on the
  seven scores above: one lower number is enough for two. For the 96 parts
  it finds `bd*60`, which leaves the cause as it is. The steps show the same
  numbers, and what to change is then a choice of the author.
- **A row for every call.** The score with 984 counts would get 984 rows.
- **The arithmetic in full, a diff, and removing layers.** The command cannot know
  which notes matter.
