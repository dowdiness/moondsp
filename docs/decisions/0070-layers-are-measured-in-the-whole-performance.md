# ADR-0070: Layers are measured in the performance of the whole score

Accepted 2026-12-24 · first recorded in ADR-0051

**In short:** the command line plays a score once and measures each layer in it. It does
not play a layer alone.

## Background

The report gives the level of each layer. The score was played again for each of them, without
the others. This had two faults:

- It was slow. 48 seconds of a score with 56 layers took 31.3 seconds.
- It measured another sound. Alone, a layer is not ducked by others, loses no voices to them,
  and has the compressor at the end for itself.

## Decision

- The score is played once.
- The player shows each voice to the host, with the note that started it.
- The host adds up the voices of each layer and measures them.
- A voice is taken after its gain, pan and ducking, and before what mixes voices together.

## Rejected

| Option | Why not |
|---|---|
| Add up the levels of voices, not their samples | Wrong peaks, and wrong levels for voices that are alike |
| A bus for each layer in the player | The engine would have to know layers and run them in the browser too |

## Impact

- The same score takes 2.7 seconds ([record](../performance/2026-12-24-layers-in-one-performance.md)).
- A level includes ducking and stolen voices. It does not include the sounds after a phrase,
  such as `.echo(0.3)`, the room, the delay or the master. The report says so.
- A quiet voice in a loud body that an instrument shares measures quieter than it sounds.

## Open

- Unconfirmed: whether the levels agree with what one hears. The sound was not listened to for
  [the change](https://github.com/dowdiness/moondsp/pull/759).
