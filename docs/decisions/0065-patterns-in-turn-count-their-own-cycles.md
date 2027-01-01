# ADR-0065: Patterns in turn count their own cycles

- **Status:** Accepted
- **Date:** 2026-12-31
- **Related:** issues #840, #878 and #839, [ADR-0024](0024-time-maps-defined-once.md)

## Context

`<a b c>` plays the steps of one text in turn. Whole patterns, with their controls and effects, could not take turns: three bars and a
fill needed a `song`, which ends. Such a pattern can be read in two ways. In cycle 5 of `cat(a, b)`, either a shows its cycle 4, as
the clock says, or its cycle 2, as it has played twice.

Three ways to build it were tried. As a sequence that is slowed down, a song of 64 bars was refused, since each `cat` in another one
multiplied the estimates of precision and of notes. As a stack of patterns that rest in the turns of the others, 64 bars filled the
limit of notes at once, and fades went on while their part was silent. As a rewrite in the compiler, a fade, or `.iter` after a pattern of
gains, had to be refused.

## Decision

1. **A part counts only the cycles that it plays**, and goes on where it stopped. Nothing in it is skipped, and its fades last as many of
   its own cycles as they say.
2. **A number before a part is how many cycles its turn lasts**, `cat(3, beat, fill)`. It does not stretch the part, as `@3` in
   `<a@3 b>` does.
3. **`cat` and `<…>` are one operation in a score**, which goes by whole cycles. `<a@3 b>` stretches a by 3 and gives it 3 cycles.
4. **A note that sounds on after its turn is changed as if its part played alone**, until the turn comes again. So a fixed gain stays what
   it is. From then on the note is changed as the part is in that turn, since a part has one clock. A note longer than a lap can jump there.
5. **A fade in a part goes by how much of the part has been played.** What changes the order of time, as `.rev` or `.loopCycle` of the
   whole does, does not turn it back: the cycles outside are counted as they pass. If they are played in another order, or not in whole
   cycles, the fade can come at another moment than the part does, but it never goes backwards.
6. **What a moment is on the clock of a part is defined once**, in `internal/clock_grid`. The player, the capture of a score and the
   graphs of the editor all go through it.

## Alternatives considered

- **The turn lasts as long as the period of the part.** `.gain("<1 0.5>")` in a part would then change the arrangement.
- **`cat(a@3, b)`.** `@` stretches in quotes, and would not here.
- **Only the slowed sequence, with better estimates.** Those of precision can be made exact, but not those of notes, for which it is not known
  that the boundaries of all levels are the same one.

## Consequences

- A pattern longer than its turn is cut there. Its author gives the number of its cycles.
- An `.every` differs: its two branches play the same cycles of one clock.
