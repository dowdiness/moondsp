# ADR-0054: The command line writes one report, to be read

- **Status:** Accepted
- **Date:** 2026-12-25
- **Related:** issues #737, #742 and #391,
  [ADR-0051](0051-layers-are-measured-from-one-performance.md),
  [ADR-0052](0052-a-render-chooses-its-length.md)

## Context

An author who cannot listen, such as an agent, changes a score, renders it and
compares the two reports. The report made that hard:

- Averages included the ring, so a longer reverb made a score look quieter.
- Only a `let` was a layer. A pattern of `$:` lines was one lump.
- Parts were given in seconds, while a score is written in cycles.
- A score learned about a playback limit only by being refused.
- The score's path was in the text, so two versions always differed.
- The same facts were also written as JSON, which no program we have needed.

## Decision

1. **There is one report, in text.** It starts with sentences that a person
   would say, and keeps tables for what is worth comparing down a column. The
   samples are in the WAV and the notes in the onset log, so a program that
   needs numbers reads those. `--format` is gone.
2. **Averages cover the score, the peak covers the sound.** Level, brightness
   and notes per second stop where the score does. The ring may still clip, so
   the peak and the clipping include it. `--normalize` uses that peak.
3. **A layer is what the author can change on its own:** a used `let`, or a
   branch of the stack that a pattern is, such as a `$:` line or an argument of
   `stack(...)`. A branch's notes are those whose outermost reference, or else
   atom, is written in it. The engine already carries that serial, so playback
   does no extra work. Layers overlap, and are measured only over the parts that
   use them. What spends a budget is named the same way, so it can be found in
   the table.
4. **The check that could refuse a score is the measurement.** Admission and
   compiling return what they found the score to spend, and the report shows it.
   Naming what spends the most means measuring again, so only the nearest limit
   is explained, when it is shown. A budget has one name, which the refusal, the
   report and the live editor share.
5. **The report names no file.** `score.mini -> song.wav` goes to standard error.
   A refusal keeps `path:line:column`, which editors follow.

## Consequences

- `diff` between two reports shows what a change did to its figures, and nothing else.
  [ADR-0061](0061-two-versions-are-compared-as-they-play.md) tells what it did to the sound.
- The text can change in any release. A script that parses it will break.
- After the nearest limit is fixed, the next one is explained only by running
  again.
- A change of gain where a `let` is used shows on the row of that `let`.
- A score that runs out of notation or compiled size is refused before a full
  count exists, so the refusal gives the place instead of a figure.
- A song's notes outside every `let` are one row, `(rest)`, but a budget names the
  branch of the section that spends it.
- A pattern's 1024-cycle period, `ply` over 64 and Euclidean rhythms over 128
  steps are rules rather than budgets, and are not in the report.

## Rejected alternatives

- **Keep JSON next to the text.** Two forms of one result need two sets of
  tests, and each new figure has to be designed twice.
- **Explain every limit.** A table of twelve limits with their causes hid the one
  that mattered.
- **Move the line into the onset as data for the engine.** The outermost serial
  already tells it.
