# ADR-0067: Sounding voices read their controls as functions of time

Accepted 2026-10-26 · first recorded in ADR-0019

**In short:** a note that sounds gets new values of `.gain`, `.lpf` and other controls from a
function of time. The query that finds new notes is not used for this.

## Background

A control was applied once, when its note started. `.gain("0.3 0.6")` or `.lpf(sine)` could
not change a note that already sounded.

The first idea was to use the query that finds the notes of each block. It also returns pieces
of notes that sound already, so each piece could be matched to its voice. That failed:

- One note got a gain of 0.3 from a query of 1/8 cycle, and 0.6 from one of a whole cycle.
- The five notes of `chord("Dm9")` had the same source and start, so nothing told them apart.
- A query returns nothing after the end of a note, so the release could not follow a fade.

## Decision

- Compiling a score turns each control into a function of time.
- A note gets the functions of its controls when it starts.
- Those that may change a sounding note are read for it once per block, also in its release.
- `Control::follows` says which these are. The envelope and the start and end of a sample, for
  example, keep the value from the start of the note.

## Rejected

| Option | Why not |
|---|---|
| Give each event an identity | The value still depends on the query, and a release still gets none |
| Each voice queries the score | The number of queries grows with the voices |
| Apply controls to the sum of a part | Not possible for the filter of each voice |

## Impact

- An operation that changes time has to change the functions in the same way.
- After an edit, old notes go on with the functions of the old score.
- Values change from block to block. Smoothing between them is up to each DSP part.

## Open

- Unconfirmed: the time that reading takes today, and in a browser. Only a native prototype of
  October 2026 was measured, at about 41 ns for reading one function.
- Left out of this decision: a control whose change starts anew with each note.
