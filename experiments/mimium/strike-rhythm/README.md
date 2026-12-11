# STRIKE rhythm and gesture studies

Start with **Contours**. Hold density at 0.5 and move along the bottom edge of the map. Kick and snare keep their onset positions; hats drop out before new offbeat hats enter. Stop in the middle and play the loop for several bars. The first STRIKE hardware question is whether the player can find that groove again with one knob. The roll and two-bar lending scores are retained as comparisons.

## Reproduce the audio

Use mimium-cli 4.1.4 and Python 3. Run from this directory with the CLI on PATH or set MIMIUM_CLI to its full path. The helper runs the official CLI offline and converts its CSV output at fixed gain to a 48 kHz mono or stereo WAV. Choose a new output filename for each run.

```sh
python render.py map/contours.mmm contours.wav --seconds 24
python render.py gravity-roll.mmm roll.wav --seconds 16
python render.py lending.mmm lending.wav --seconds 12
python render.py bow/strike.mmm dry.wav --seconds 8
python render.py bow/trace.mmm return.wav --seconds 8
python render.py bow/performance.mmm performance.wav --seconds 36
```

| Files | Listening comparison |
| --- | --- |
| map/contours.mmm | 0–12 s: X in steps from 0 to 1 at Y=0. 12–16 s: raise Y with X held at 1. 16–18 s: same corner, density from 0.50 to 0.84. 20–24 s: return to the start. |
| map/contours-live.mmm | Same groove with mimium Control! sliders. Run `mimium-cli map/contours-live.mmm` on a GUI/audio host. |
| gravity-roll.mmm | Button-timed fill leading into the next strong beat. At 4.25 s the long press plays seven hits; at 6.75 s the late press plays three; releasing the third gesture early leaves space. |
| map/fixed, threshold, velocity, probability, hybrid (.mmm) | A fixed 16-step baseline and four event rules on an original 2×2 strength map. The four rule scores use the same path and voices. Render 8 s. |
| map/freeze.mmm | Raise mutation, hold the resulting pattern, then resume change. |
| lending.mmm | Store four offbeat strengths across two bars. Memory, return order and the deterministic sequence (seed term 173) are visible in the score. |
| surface.mmm | The return excites a resonant stereo surface. Compare with the event-only lending study by listening to what survives between strikes. |
| bow/strike, loop, sustain, inertia, trace (.mmm) | Same 8 s gesture. Previous surface alone, raw 120 ms loop, overlapping grains, inertial release, and release following the last gesture backwards. |
| bow/performance.mmm | 36 s arrangement. At 15.77 s capture the backing; the beat drops out at 16 s, and the gesture releases at 18.93 s. |

Each source is a standalone snapshot. For the return gesture, a hold of 100 ms captures the preceding 120 ms of **sound**. The last 750 ms of **control movement** can drive the read heads backwards along their earlier path after release. A fresh manual strike can interrupt the return. In the 36 s reference run the pre-quantization peak was 0.9006332. An independent run of the interactive WASM with the same control score reproduced the CLI PCM16. These are host observations; listening preference, physical control feel and board performance still need trials.

## Why the map changed

In Grids' [map](https://github.com/pichenettes/eurorack/blob/master/grids/pattern_generator.cc), nodes 14 and 16 are neighbors. In an analysis of their [published strengths](https://github.com/pichenettes/eurorack/blob/master/grids/resources.cc), with a strict threshold of 127, zero perturbation and floating-point linear interpolation, the kick positions were {0,16,20} at one end, {0,16} halfway and {0,16,24,28} at the other (zero-based, 32 steps). This compares source data; it is not a bit-exact firmware capture. A midpoint can be a sparse groove in its own right.

Contours has **original** 16-step anchors. At Y=0 and density=0.50 the one-based kick positions are {1,7,9,15} and snare {5,13} throughout the recorded X sweep. Hats are {1,5,7,9,13,15} at X=0, {5,13,15} at X=0.70 and {3,5,11,13,15} at X=1. The X=0.35 and 0.50 bars have identical onset positions. Whether such plateaus make a groove easier to revisit or feel unresponsive is a physical listening test. The three-part score is the reference for that test; STRIKE will also need to resolve simultaneous hits on its single voice.

## Porting notes

Use moondsp transport for onsets. STRIKE owns which offbeats may move and how collisions retrigger its voice. For capture, first try the existing FractionalDelayLine split read/write interface. Compare the oldest/newest impulse and wrap boundary explicitly: fractional interpolation and the convention for zero lag can change which sample is heard. Keep the 120 ms audio history separate from lower-rate knob history. The mimium memory layout is a reference for behavior, not an embedded memory budget.

Original patterns, synthesis code and scores under the repository's Apache-2.0 license. Prior art: [Grids pattern generation](https://github.com/pichenettes/eurorack/blob/master/grids/pattern_generator.cc), [Marbles timing](https://github.com/pichenettes/eurorack/blob/master/marbles/random/t_generator.cc), and [Clouds grain playback](https://github.com/pichenettes/eurorack/blob/master/clouds/dsp/granular_sample_player.h). No upstream pattern tables or firmware are included.
