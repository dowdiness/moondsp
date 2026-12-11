# STRIKE rhythm and gesture studies

Start with `lending.mmm`. At 120 BPM the first two bars (0–4 s) play the reference phrase. In the next pair the four offbeats lend 0%, 45%, 90% and 100% of their strength to the answer. At 8–12 s the same gesture is repeated with the four values returned in reverse order. The downbeat clock keeps running throughout.

## Reproduce the audio

Use mimium-cli 4.1.4 and Python 3. Run from this directory with the CLI on PATH or set MIMIUM_CLI to its full path. The helper runs the official CLI offline and converts its CSV output at fixed gain to a 48 kHz mono or stereo WAV. Choose a new output filename for each run.

```sh
python render.py lending.mmm lending.wav --seconds 12
python render.py bow/strike.mmm dry.wav --seconds 8
python render.py bow/trace.mmm return.wav --seconds 8
python render.py bow/performance.mmm performance.wav --seconds 36
```

| Files | Listening comparison |
| --- | --- |
| map/fixed, threshold, velocity, probability, hybrid (.mmm) | A fixed 16-step baseline and four event rules on an original 2×2 strength map. The four rule scores use the same path and voices. Render 8 s. |
| map/freeze.mmm | Raise mutation, hold the resulting pattern, then resume change. |
| lending.mmm | Store four offbeat strengths across two bars. Memory, return order and the deterministic sequence (seed term 173) are visible in the score. |
| surface.mmm | The return excites a resonant stereo surface. Compare with the event-only lending study by listening to what survives between strikes. |
| bow/strike, loop, sustain, inertia, trace (.mmm) | Same 8 s gesture. Previous surface alone, raw 120 ms loop, overlapping grains, inertial release, and release following the last gesture backwards. |
| bow/performance.mmm | 36 s arrangement. At 15.77 s capture the backing; the beat drops out at 16 s, and the gesture releases at 18.93 s. |

Each source is a standalone snapshot. For the return gesture, a hold of 100 ms captures the preceding 120 ms of **sound**. The last 750 ms of **control movement** can drive the read heads backwards along their earlier path after release. A fresh manual strike can interrupt the return. In the 36 s reference run the pre-quantization peak was 0.9006332. An independent run of the interactive WASM with the same control score reproduced the CLI PCM16. These are host observations; listening preference, physical control feel and board performance still need trials.

## Porting notes

Use moondsp transport for onsets. STRIKE owns which offbeats may move and how collisions retrigger its voice. For capture, first try the existing FractionalDelayLine split read/write interface. Compare the oldest/newest impulse and wrap boundary explicitly: fractional interpolation and the convention for zero lag can change which sample is heard. Keep the 120 ms audio history separate from lower-rate knob history. The mimium memory layout is a reference for behavior, not an embedded memory budget.

Original patterns, synthesis code and scores under the repository's Apache-2.0 license. Prior art: [Grids pattern generation](https://github.com/pichenettes/eurorack/blob/master/grids/pattern_generator.cc), [Marbles timing](https://github.com/pichenettes/eurorack/blob/master/marbles/random/t_generator.cc), and [Clouds grain playback](https://github.com/pichenettes/eurorack/blob/master/clouds/dsp/granular_sample_player.h). No upstream pattern tables or firmware are included.
