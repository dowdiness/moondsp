# Modal resonator listening and porting references

These mimium 4.1.4 experiments preserve a reference for a MoonBit implementation and a playable Sapling instrument. Scores and coefficients assume 48,000 Hz. Start with the contact experiment. Both versions play the same weak–strong–weak phrase. A returns the plate alone. B also sends rising threshold crossings of the **plate displacement** into six independently ringing metal modes. The contact threshold is 0.20.

Run from this directory with mimium-cli 4.1.4 and an empty config.toml (an empty file is sufficient):

```sh
mimium-cli rattle-A.mmm --no-gui --config config.toml --backend wasm --times 120000 -o A.csv
mimium-cli rattle-B.mmm --no-gui --config config.toml --backend wasm --times 120000 -o B.csv
```

Read the ch0 column, omitting the header. Both files contained 120,000 finite samples in the reference run. Maximum absolute B − A by zero-based half-open frame interval:

| Frames | Gesture | Max absolute difference |
| --- | --- | ---: |
| [0, 40800) | First weak hit | 0 |
| [40800, 77760) | Strong hit | 0.17090816 |
| [77760, 120000) | Last weak hit over the ringing metal | 0.00399296 |

The last difference measures the remaining sound. To detect a new contact in a port, count the rising edges separately. For audition, import ch0 as mono samples at 48 kHz using the same gain for both files.

| Sources | What to compare |
| --- | --- |
| complex_{8,16,32,64}.mmm | Explicit complex rotations with prepared coefficients. Start at 8 or 16. For the grouped 64-mode program prefer the native VM for numerical comparison: an earlier run with default WASM memory placement diverged from the analytic impulse response. |
| complex_16_audio_rate.mmm, complex_16.mmm | Per-sample calculation versus prepared coefficients. Desktop timings cannot predict Pico callback time. |
| tpt_16.mmm, macro_16.mmm | Matched-pole TPT-SVF and compile-time generation of independent stateful call sites. |
| strings-A.mmm, strings-B.mmm, performance-v3.mmm | Shadow Strings paired scores and a later performance. Render as zero-input scores. |
| voice.mmm, wire.mmm, material.mmm | Fracture Plate and Ice Loom component sources. These require host-supplied inputs; wire uses host delay taps and material uses host-read wavetable samples. Capture, memory scanning and the performance schedule are outside these kernels. |

The MoonBit port should compare a single mode against its analytic impulse, then compare bank waveforms and gesture windows. Keep excitation position and pickup position separately routable. Hardware deadlines, headroom under repeated strikes, Float tolerances and playable control ranges require their own measurements.
