# ADR-0072: The live editor renders ahead in a worker

Accepted 2026-12-30 · first recorded in ADR-0059

**In short:** the live editor makes its sound in a worker, a little before it is heard. The
audio callback of the browser only copies it.

## Background

The engine ran in the audio callback, which has 2.67 ms for a block. Since a score can define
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

Each was built and [measured](../performance/2026-12-29-the-engine-in-a-worker.md).

| Option | Why not |
|---|---|
| Stay in the callback, and make new sounds in slices | An edit is heard sooner, after 11 to 27 ms. But in Firefox the garbage collector stopped the sound for about 50 ms, again and again |
| One worker that also compiles | It needs 100 ms of lead, and what is added to it can stop the sound |
| Render far ahead, and again after an edit | Each block is calculated twice, and the lead is lost when most has to be done |

## Impact

- An edit is heard about 70 to 130 ms after it is sent, plus what the audio device adds.
- The page needs COOP and COEP headers for the shared memory.
- The engine may allocate in the live editor. Plugins and boards still may not in their callback.

## Open

- Unconfirmed: Safari, a phone, and a tab in the background. None was tried.
- On a computer that is busy on all cores, sound was missing in some runs.
- The limit for pattern work was made for the callback and is not yet measured again
  ([#893](https://github.com/dowdiness/moondsp/issues/893)).
