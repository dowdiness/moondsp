# ADR-0052: A render chooses its own length

- **Status:** Accepted, item 5 replaced by [ADR-0057](0057-one-command-plays-a-score.md)
- **Date:** 2026-12-25
- **Related:** issues #737, #741 and #594,
  [ADR-0048](0048-recording-music.md),
  [ADR-0051](0051-layers-are-measured-from-one-performance.md)

## Context

`moondsp render` refused a pattern or a repeating song without `--cycles`, and
cut the last notes unless a tail was given. The caller had to know the length of
the loop and guess how long it rings.

`Pat::entry_period` looked like the answer. It is only the clock a player loops
by, and leaves out `every`, `jux`, signals and random choice. On 9,049 random
patterns that do repeat, it was wrong for 3,443.

## Decision

1. **Each pattern and signal says how it goes on.** `Repeat` holds when the last
   one-shot change ends (`settles`) and whether values then stay, repeat or vary
   (`then`). Two things that sound together combine with `&`. The same type
   describes events and control signals, and replaces two separate rules.
2. **A one-shot is read by its age, everything else by its position.** So a time
   map moves a fade's end only when it changes speed or start. `loopCycle` does
   not repeat a fade, and `rev` does not mirror it.
3. **A render plays what the score has to play once.** A song once, or a loop
   for one pass, after enough whole passes for the one-shot changes. If nothing
   repeats, or that is more than 8 cycles and 180 seconds, it plays 8 cycles.
4. **Then it rings until silent.** The end is where the mix, after the master,
   stays 75 dB below its peak for 2 seconds and no voice is left. Two seconds is
   the longest delay, so a pause between echoes does not end it. A voice can be
   silent for longer under a slow gain, so voices are asked too. The ring stops
   after 60 seconds.
5. **`--cycles N` is exactly N cycles.** Nothing rings, because a loop file needs
   the exact cut. `--tail` and `--play-on` are gone.

## Consequences

- The report states the choice and the ring. `tail_frames` still separates the
  score from its ring. Layers are measured over the score alone.
- A render reserves its score and the longest ring before it starts, about 23 MB
  more, and trims what it did not need.
- Browser and live playback do no extra work. The repeat is asked for only by
  an offline render.
- A score with `degradeBy` or `scramble` may be cut in the middle of a longer
  progression. The report says that no repeat was found.
- Fading a whole loop out ends in one silent pass.

## Rejected alternatives

- **Always play 8 cycles.** Fewer than a third of the random patterns with a
  period repeat within a divisor of 8. The report could not tell the length a
  loop file needs.
- **Find the period by comparing onsets.** A signal can still move while the
  onsets repeat, as in `examples/sidechain-pulse.mini`.
- **Wait for a fixed time of silence without asking the voices.** A held note
  under a slow square gain was silent for 8 seconds and then came back.
- **A fixed threshold of -75 dBFS.** Normalizing a quiet score made the cut
  audible.
