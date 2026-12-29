# ADR-0059: The engine of the editor renders ahead in a worker

- **Status:** Accepted
- **Date:** 2026-12-30
- **Related:** issue #805,
  [Sounds in the browser editor](../plans/2026-12-29-sounds-in-the-editor.md),
  [measurements](../performance/2026-12-29-the-engine-in-a-worker.md),
  [ADR-0018](0018-playback-visualization-origin-truth.md), whose transport for
  observations this replaces, and
  [ADR-0056](0056-sounds-are-written-as-mini-is.md)

## Context

The engine of the live editor ran in the audio callback. There it has 2.67 ms for a
block, and nothing may be allocated. So a score had to reach it through 12.9 MB of shared
memory with 131 slots, which were made for a fixed set of voices.

A text can now define its own sounds and effects. Making them allocates, and takes 5 to
30 ms for a large text and 41 ms for one long echo. In the callback the music would stop for that long.

Four trials were built on the same player, and one program recorded what each of them sent to
the speakers in three browsers.

## Decision

1. **The engine runs in a worker, 60 ms ahead of what is heard.** The audio callback copies
   from a ring in shared memory and does nothing else.
2. **Texts are compiled in a second worker**, by the same WebAssembly program. It sends the
   numbers of the compiled score as one message. As both are the same program, the numbers need no version.
3. **The engine takes a score between two blocks, with `Cue::start` and `Cue::replace`**, as any
   other host does. Shared memory for scores, `ScoreChannel` and `Stream` are gone.
4. **While it makes something new, it goes on filling the ring**, after each sound and each effect.
5. **If the sound is not there in time, the music waits.** The callback gives silence,
   takes no frame, and counts a miss, which the page shows. No note is skipped. After
   each miss the engine goes 20 ms further ahead, up to 200 ms.
6. **The page says what is to be heard, and the callback obeys at once.** Start, pause and stop
   do not wait for the engine.

## Why not otherwise

- **In the callback, with changes cut into slices.** An edit of a small text is heard after 11 to 27 ms,
  and here after 69 to 80. But the garbage collector of Firefox then runs in the callback and
  stopped the music for 50 ms again and again. For writing, 70 ms is soon enough.
- **One worker for reading, compiling and playing.** The least code. But it needs 100 ms of lead, and all that
  is added later can stop the music.
- **Far ahead, and computing again after an edit.** Every block is computed twice, and
  the lead is thrown away when most is to be done.
- **The scores through shared memory as before**, and only the sounds as a message. Then there
  are two ways to install a score, one of them only in the browser.

## Consequences

- An edit is heard about 70 ms after it is sent.
- What the browser plays is, bit by bit, what the player renders without one. A test
  compares them.
- Notes and positions are known before they are heard. The page keeps them until then.
- Nothing of the player has to be free of allocation for the browser. Embedded devices
  and plugins still need it, and the check for native code stays.
- A machine that is too slow is shown by its count of misses.
- `GraphEngine`, for patches without a score, still renders in the callback. It makes
  nothing while it plays.
