# ADR-0060: A range of cycles is measured as it sounds in the whole score

- **Status:** Accepted
- **Date:** 2026-12-30
- **Related:** issue #745,
  [ADR-0051](0051-layers-are-measured-from-one-performance.md),
  [ADR-0052](0052-a-render-chooses-its-length.md),
  [ADR-0057](0057-one-command-plays-a-score.md)

## Context

After an edit to one chorus, `moondsp` played the whole song again. The author wants the
levels of the chorus as they are in the song, in a time that depends on the chorus.

To begin in the middle is easy: the score answers for any time. What is hard is the past.
A held note, a room or a delay can reach into the range, and nothing in the result shows
that it is missing.

Four prototypes were compared with the same frames of a whole render. Every large error
had the same cause: a limit on how far to look back, or a guess about how long a sound
lasts. Beginning a fixed 8 seconds early lost up to 9.2 dB of a held note. Walking
from cycle 0 and starting only the notes that reach in had a stolen voice 4.2 dB off.

## Decision

1. **`--cycles 16..32` measures that range.** This is how the report writes the place of a
   part, so it can be copied from there. There is one form, for songs and patterns alike.
   One number is refused, since `8` could be a length or a place. It cannot stand beside
   `--loop`, which chooses the cycles itself.
2. **The result is that of the whole score.** The score is played from early enough, and
   if it is not known what is early enough, from where that is certain. So the time can
   vary, and the numbers do not. There is no limit in seconds, and no option for it.
3. **Early enough is known from the score** (`Cue::start_at`). Going back from the start of the
   range, it is
   - the time in which what goes through the sounds, the room or the delay, and the master
     falls by 75 dB, and in which their effects forget what went into them, one after the other;
   - then the start of the earliest note that is held there.
4. **A sound says how long it lasts after its note, or that this is not known**
   (`Patch::tail`). It is read from the parts of its patch: a product is over with its
   first factor, a sum with its last term, a filter rings by its resonance and lowest
   cutoff, and a loop is over when all its turns to come are 75 dB down. It is not known
   of a loop that does not get weaker, or that has a filter while something
   in it moves, such as its time. The same rules
   say which loops the engine has to hold down.
5. **An effect says after how long what went into it makes no difference any more**
   (`Patch::forgets_after`). Silence says nothing of that, as the next note can bring back what a product
   silenced: in `signal * signal.ago(0.5)` that is what is half a second old. So a node remembers all
   that one of its inputs does. If it may never forget, it is played from the start of its section, since it
   began there. That is one with a loop that does not get weaker, or in which something
   moves by itself or counts, as `sine(0.3)` and `rate(3)`: where that is depends on when it started.
6. **The report says how much was played before the range, and why.**
7. **`-o` writes the range,** with what sounds in it from before, and without a ring.
   Notes count their place from its start, as in a loop.

A cue can start at a frame, a multiple of the block, so that signals move at the same
frames as from the beginning. It starts at the block in which the whole score finds the
note or the section, since that can be the block before the one in which it is heard.

## Consequences

- 123 ranges of 37 scores were compared with the same frames of the whole. What differs
  is at least 85 dB below the sound, and the average levels are equal.
- `examples/light-orbit.mini` takes 9.4 seconds, and a range of it 0.4 to 2.0.
- An echo that keeps 0.9 takes 33 seconds to fall by 75 dB, so its song begins that much
  earlier. A sound that hums for ever is played from cycle 0.
- To find the held notes, all blocks before the range are looked at, but not played. That
  takes about a second for each hour of music.
- A song has the cycles that its report shows, also when it repeats. What its end leaves in
  its beginning is heard with `--loop`.
- A `Song` remembers the sounds that it writes and the range of each control.
- A layer that no part in the range uses is not in the report. One is called silent only
  for parts that are in the range as a whole.

## Rejected alternatives

- **Cutting a new score out of the song.** It was right wherever it began early enough,
  but it needs a second form of every score, song and part number.
- **Starting only the notes that reach in.** It is quicker for a very long note. But which
  voice is stolen depends on the notes left out.
- **Playing all at a lower rate.** Hats were 21 dB too low at 12 kHz.
- **`--only`.** It says what it does, but `--only drums` looks as natural, and that is
  something else.
- **Names of parts.** A pattern has none, and a chorus is often several parts.
