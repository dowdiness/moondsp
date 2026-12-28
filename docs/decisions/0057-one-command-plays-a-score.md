# ADR-0057: One command plays a score and says how it sounds

- **Status:** Accepted
- **Date:** 2026-12-29
- **Related:** issues #737, #743 and #745,
  [ADR-0045](0045-project-samples.md),
  [ADR-0052](0052-a-render-chooses-its-length.md),
  [ADR-0054](0054-one-report-to-read.md)

## Context

The command line had `check`, which said whether a score can be played, and
`render`, which said that and how it sounds. An author had to know which one to
run, and which options each took. Some options set a player that is not the one
in the browser. A score with its own samples needed `--sample-bank` each time.

A loop file was cut with `--cycles N`, where N came from the report of an earlier
run. The cut began with silence before the first note and dropped what rang at
its end, so the join could be heard.

## Decision

1. **`moondsp <score>` is the whole command.** It says what is known before
   anything is played, then plays the score and says how it sounds. Without a
   score it shows its use, examples and every sound a score can name.
2. **`-o` writes a file, and its extension says what.** `.wav` is the sound,
   `.jsonl` its notes. No file takes its name
   before all are complete.
3. **The report is the same whatever is written.** What was read, written or cut
   goes to standard error.
4. **Samples come from the `samples.json` beside the score.** Only the recordings
   that the score plays are opened. An error in the list fails every score beside
   it, since the names in it decide what a score means.
5. **A WAV is 16-bit stereo, and is refused above 0 dB.** Clipping would damage
   the sound in the file while the command says it succeeded. `--normalize`
   scales the sound that is written to a peak.
6. **`--loop` writes the pass that a listener hears when the score plays on.** The
   score is played again, through its one-shot changes and then for as many
   passes as its ring lasts, and at least one. The next pass is written, with the
   notes that start in it. Its frames are those from the first of the pass to the
   first of the next, so a pass that is not a whole number of frames needs no
   rounding rule. Only a score that repeats has a loop.

This replaces the options that ADR-0045 gave the command line, and item 5 of
ADR-0052.

## Consequences

- An accepted score is always played, which takes seconds for a long song. A part
  of a song cannot be played alone yet (#745).
- A file cannot be cut after a chosen number of cycles.
- `--loop` plays the score a second time. What only settles is not kept in
  memory.
- When the sound rings for over a minute, the loop settles for a minute, and the
  command warns that it may not join exactly.
- A note may last beyond the end of its loop. It sounds at the start, since the
  pass before left it there.
- Two passes of a loop can differ slightly, since a note starts on a frame and
  signals move in blocks of 128 frames. The file is one of them.

## Rejected alternatives

- **Add the ring to the start of the loop.** Between 10 and 82 dB below the peak
  was wrong, because ducking and the master depend on the whole mix. The pass
  after settling was within 75 to 147 dB on the same six scores.
- **Settle for the ring alone.** A kick with no sound leaves no ring and still
  ducks what follows it.
- **Move the tempo so that a pass is a whole number of frames.** It did not make
  the join better.
- **Keep `check` for speed.** The first part of the report is the check, and is
  written before anything is played.
- **Write a float WAV, or clip at 0 dB with a warning.** Most programs that take
  a WAV expect 16 bits, and a warning beside a damaged file is easily missed.
