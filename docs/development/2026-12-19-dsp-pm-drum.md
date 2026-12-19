# Can the level of one drum move the next hit?

This [#396](https://github.com/dowdiness/moondsp/issues/396) study keeps
the [same mono voice](../../dsp/pm_drum_test.mbt) for three clocks.
At 48 kHz, a strike of velocity v restarts both Q0.32 phases at zero and
replaces three tails. Each Float envelope returns its old level, multiplies
by a prepared exp(−1/τ) and goes to exact zero after eight time constants.

| Parameter | Initial excursion | τ in samples | Samples before cutoff |
|---|---|---:|---:|
| Amplitude | 0.75 v | 960 | 7,680 |
| PM depth | 0.44 v turns | 384 | 3,072 |
| Pitch above 144 Hz | 192 v Hz | 576 | 4,608 |

The modulator tracks the instantaneous carrier frequency at 3.125 times
the rate. Depth times its sine offsets only the carrier read. Both phases
advance by their unmodulated steps once per active frame. The last strike
before a frame wins. Calling `strike(0)` resets the voice. A rest in the
score makes **no call**, preserving the tail. This hard restart can create
a discontinuity. The [hit voice study](../../scripts/float_study/hit_voice/hit_voice.mbt)
uses a different envelope, glide and drive. Existing ADSR retrigger from
the current level stays intact.

`PmDrum(StraightPM())` takes the current pitch, depth and level as
arguments. `PmDrum(SerialPM())` writes two steps and two scales through
the children of a [typed chain](2026-12-19-dsp-composition-trials.md)
before its one tick. The chain saves little here. Prefer the direct call.
Another constructor call supplies independent state. A different decay
curve belongs in the envelope, another modulator in the tone. The clock
needs neither change.

## Same score and gain, different time

Start on cell zero at frame zero. Repeat these velocities without randomness
for 576,000 samples. Zeroes are rests.

```text
1  0  .45  0  .75  .40  0  .55  1  0  0  .32  .72  0  .50  .38
```

Read the cell before advancing. Add the current speed to a Double phase
with one cell per 48,000 units. The coupled speed starts at 8 cells/s.
After each 48 dry samples, set the **next** speed to 8 + 20 times the
mean absolute sample. The matched clock replays the time average of all
12,000 speeds actually used. It requires the completed take.

| Clock | Mean cells/s | Cells | Hits | Second hit | Raw RMS |
|---|---:|---:|---:|---:|---:|
| Fixed | 8 | 96 | 60 | 12,000 | 0.077183 |
| Coupled | 8.62785417 | 104 | 65 | 10,862 | 0.080486 |
| Matched constant | 8.62785417 | 104 | 65 | 11,127 | 0.080487 |

All 64 later hits moved relative to matched time, from 328 samples early
to 408 late. The first changed dry sample was 10,863 because phase zero
sounds at zero. Peak magnitude was 0.746487 for all three. These are
measurements before WAV conversion. Listening and aliasing remain open.

The [tests](../../dsp/pm_drum_replay_test.mbt) compare the two paths
bitwise, single frames against uneven blocks including zero, and check
a single strike by independent phase and envelope arithmetic. A control
that used the next rate one frame early initially preserved every hit.
Checking the phase itself caught it at frame 47 (384 vs 392.141111).

Run `NEW_MOON_MOD=0 moon test dsp/pm_drum_replay_test.mbt --target native --release`
and repeat with JS and Wasm-GC. Run `python3 scripts/render-pm-study.py`
to write raw Float words, PCM16 mono WAVs and cell, rate and summary CSVs
under the printed ignored directory. The [offline exporter](../../scripts/render-pm-study.py)
uses the checked Native replays and rounds every sample times 32,767
without per-take normalization.
