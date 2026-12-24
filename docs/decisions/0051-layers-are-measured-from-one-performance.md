# ADR-0051: Layers are measured from the voices of one performance

- **Status:** Accepted
- **Date:** 2026-12-24
- **Related:** issues #737 and #740,
  [ADR-0037](0037-playback-reports-typed-observations.md)

## Context

`moondsp render --layers` played the score once for each `let`, and once more
for each part it checked for silence. A song with 56 layers took minutes. A
solo also played what the mix never does: no other layer ducked it or took its
voices, and the master compressor heard it alone.

## Decision

1. **A host can observe every voice.** While observed, the pool also mixes each
   voice into a scratch buffer and reports it with the onset that started it.
   The mix itself takes the same path as before.
2. **A voice is observed where it leaves its channel strip:** after its gain,
   pan and ducking. The instrument's shared body, the reverb, the delay, the
   output gain and the master come later. They mix voices together, so what
   they add belongs to no layer.
3. **The player keeps nothing.** The host decides which layers an onset belongs
   to, and how to measure them. The number of layers has no limit in the
   engine.
4. **A layer is silent in a part when none of the notes that part started is
   ever above -75 dBFS.** A note is judged by the part that started it, for as
   long as it sounds, so a neighbouring part's decay cannot hide it and a slow
   swell is not missed. The threshold is fixed: relative to the mix, a score
   with nothing but a broken layer would lower its own threshold. The quietest
   part of our examples peaks at -54.9 dBFS, and a sample cut to nothing at
   -83.6 dBFS.
5. **The reverb and delay sends are reported as levels,** averaged over a
   layer's voices by energy. A constant send reads as the number in the score.

## Consequences

- `--layers` costs one performance plus the measuring. See the
  [measurements](../performance/2026-12-24-layers-in-one-performance.md).
- Layer levels include ducking and voice stealing by other layers, and exclude
  the effects, so they changed. The report names them `before_mix`.
- A quiet voice through a loud shared body measures quieter than it sounds. No
  instrument the command line offers has a shared body.
- When equal waveforms overlap with different sends, their average differs from
  the level that reaches the effect: by 6 dB for four voices of which one sends.
- Solo playback had no other use and is gone from the player and the scheduler.

## Rejected alternatives

- **Add up each voice's level instead of its samples.** Peaks and the level of
  correlated voices would be wrong.
- **A bus for each layer inside the player.** The engine would need to know
  about layers, allocate for their number, and run it in the browser too.
- **Pass the slice as a value type.** It cost seven Wasm-GC constructions for
  each report. One reused object costs none.

The command line's own sums use a value type, which allocates on Wasm-GC but
not on native or linear-memory Wasm, the two targets it is built for.
