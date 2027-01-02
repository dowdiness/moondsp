# ADR-0072: The live editor renders ahead in a worker

Accepted 2026-12-30 · first recorded in ADR-0059

**In short:** the live editor makes its sound in a worker, a little before it is heard. The
audio callback of the browser only copies it.

## Background

The engine ran in the audio callback, which has 2.67 ms for a block of 128 frames at
48 kHz. Since a score can define
sounds and effects, an edit may have to make new ones. That took 5 to 30 ms for a large text and
41 ms for one long echo, and the sound would stop for that long.

## Decision

- One worker renders 60 ms ahead, into memory that it shares with the callback.
- Another worker compiles the text.
- If sound is missing, the callback gives silence and skips no note. The engine then goes 20 ms
  further ahead, up to 200 ms.

This is about scores in the live editor. `PatchEngine`, for patches without a score, still
renders in the callback.

## Rejected

Each was built and measured ([record](../performance/2026-12-29-the-engine-in-a-worker.md),
[what was learned](../plans/2026-12-29-sounds-in-the-editor.md)).

| Option | Why not |
|---|---|
| Stay in the callback, and make new sounds in slices | An edit is heard sooner, after 11 to 27 ms. But with 24 sounds changed ten times a second, the garbage collector of Firefox stopped the sound for about 50 ms every 4 seconds |
| One worker that also compiles | It needs 100 ms of lead, and what is added to it can stop the sound |
| Render far ahead, and again after an edit | Each block is calculated twice, and the lead is lost when most has to be done |

## Impact

- On one computer an edit was heard after 73 to 132 ms, and after 107 to 226 ms if it changed
  long echoes. These are medians, and the audio device adds to them.
- The page needs COOP and COEP headers for the shared memory.
- The engine may allocate in the live editor. Plugins and boards still may not in their callback.

## Open

- Unconfirmed: Safari, a phone, and a tab in the background. None was tried.
- On a computer that was busy on all cores, sound was missing in some runs. In the WebKit of the
  test program it was also missing on a quiet one, and there even on pages without the engine.
- What a block may ask of a score was measured again in the worker on 2027-01-01
  ([record](../performance/2027-01-01-what-the-work-limit-counts.md)). Unconfirmed: whether a
  plugin, which has the deadline of a callback, can afford the same.
