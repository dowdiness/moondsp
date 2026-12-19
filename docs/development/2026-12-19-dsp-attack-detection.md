# Which attacks does a dry meter hear?

The [two dry tracks](2026-12-19-dsp-duet.md) in Night and Ripple make
a useful test for [#670](https://github.com/dowdiness/moondsp/issues/670).
The soft metal notes and ringing tails pull a fixed level gate in opposite
directions. Raising the input can *lose* a strike if the preceding tail
stays above the rearm threshold.

Run `python3 -B scripts/duet-study/detect.py --target native` from the root.
The script builds the MoonBit tests in a temporary module, then writes
`attacks.csv` (matched pairs, misses and extra pulses), `trials.csv`
(including silence) and `summary.csv` in the printed directory. Repeat
with `js` and `wasm-gc`. The three CSVs matched byte for byte on all three
targets in this run.

## Timing and parameters

Use the existing [ControlMeter](../../dsp/control_meter_test.mbt) once per
dry sample, before monitor gain. Its 8 ms power recurrence starts at zero.
Read RMS on the sample completing each millisecond, after adding 1000 to
the integer remainder and subtracting Fs on overflow. After n samples
there have been floor(n × 1000 / Fs) reads. This keeps the 44/45-sample
pattern at 44.1 kHz across blocks. The instruments run at 48 kHz.

The [detector](../../dsp/attack_detector_test.mbt) takes only RMS. Evaluate
`rms[k] − past × rms[k−5]` at each read. Store five previous readings in
40 bytes of Double payload, initially zero. Start armed. Rearm strictly
below low, disarm strictly above high. Equality leaves the arm alone.
Emit a pulse on the first such crossing, then only if more than the gap
has elapsed. Consume blocked crossings so a sustained sound cannot fire
late. Report the interval between accepted reads in control ticks (ms).
Zero means unknown until the second event or after more than 1000 ms
without one. Expiry forgets the interval and preceding timestamp. It
does not rearm a high input. Reset restarts both meter and detector.

| Rule | past | Low | High | Gap ms |
|---|---:|---:|---:|---:|
| Issue starting point | 0 | .018 | .043 | 120 |
| Faster level gate | 0 | .038 | .043 | 80 |
| Five-ms rise | 1 | .003 | .015 | 50 |
| Relative rise | 1.5 | .003 | .006 | 50 |

The relative rule requires an increase greater than half the old level plus
.006. The five readings describe the transient. No extra history tap
delays the decision.

## Calibration

Each pulse can match one excitation at or before the read frame, within
25 ms and strictly before the next hit. This scoring window covers the
observed attack ramps and ends before the shortest pair (35 ms).
No matching window enters the audio loop. Times below run from the
synthesis trigger, including any silent first sample, to detection.
Only matched pairs contribute to latency.

| Rule | B matches at ×.25 / .5 / 1 / 2 out of 220 | B mean / max ms at ×1 | A misses / extras at ×1 out of 166 |
|---|---|---|---|
| Issue | 84 / 157 / 162 / 150 | 1.87 / 3.98 | 3 / 0 |
| Faster | 84 / 178 / 220 / 189 | 1.70 / 3.98 | 0 / 0 |
| Rise | 178 / 220 / 220 / 220 | 1.10 / 2.98 | 0 / 17 |
| Relative | 220 / 220 / 220 / 220 | 1.05 / 1.98 | 0 / 0 |

B had no extra pulses. A's low drum can add enough ripple to trip a
fixed rise again. The relative rule caught all 166 A hits at all four
gains with no extras. This gain sweep scales the detector input in Float.
There is no limiter or peak normalization.

The [independent probes](../../dsp/attack_detection_test.mbt) use two
decay times, four velocities including ghosts, sixteenths at 90, 120
and 180 BPM, a close pair, silence, an impulse, a sustained 440 Hz tone
and seeded noise. At unity gain, both rates gave 32, 41, 69 and 68
matches respectively out of 79, with no extras. The relative rule got
all 36 short notes but lost ten attacks against 110 ms tails and one
inside its gap. Doubling the noise produced a startup false positive
at frame 88 (44.1 kHz) or 95 (48 kHz). Use relative rise for tracking
these dry voices. Keep the absolute floor and the musical choice to
ignore weak strokes adjustable.

### Does the lower threshold explain the gain result?

Cross both five-ms weights with both high thresholds, keeping low = .003
and the gap = 50 ms. The two additional controls bring the export to
720 trials (30 inputs × 6 settings × 4 gains).

| Setting | Weight | High | Quiet B at ×.25, out of 220 | Extra A at ×1 | Synthetic at ×1, out of 79 |
|---|---:|---:|---:|---:|---:|
| rise | 1 | .015 | 178 | 17 | 69 |
| rise-low | 1 | .006 | 220 | 88 | 71 |
| relative-high | 1.5 | .015 | 178 | 0 | 65 |
| relative | 1.5 | .006 | 220 | 0 | 68 |

The lower threshold recovers the same 42 soft bells with either weight.
The extra history weight suppresses the repeated bass triggers at both
thresholds. It also makes it harder to hear fresh attacks through ringing
tails. The simple low threshold finds three more synthetic attacks at
each rate, and produces two extra bell pulses at double gain.

## How well can a neighbour follow the spacing?

For each pair of consecutive labelled hits in a take, count an interval
only if both had matching pulses, with no extra pulse in between and a
nonzero estimate at the second. Compare that estimate with the distance
between the two excitation frames in ms. A skipped hit can break two
pairs. Report coverage alongside mean and worst absolute error so a
detector that drops difficult hits cannot win on error alone.

| Rule at ×1 | B pairs out of 216 | B mean / worst ms | A pairs out of 162 |
|---|---:|---:|---:|
| Issue | 107 | 1.290 / 3.000 | 156 |
| Faster | 216 | 1.108 / 3.000 | 162 |
| Rise | 216 | 0.349 / 2.000 | 145 |
| Relative | 216 | 0.287 / 1.333 | 162 |

The 17 extra pulses on A with simple rise break 17 otherwise usable
intervals. On the synthetic inputs, relative rise tracks 49/70 intervals
at each rate with mean absolute errors of 0.641 ms at 44.1 kHz and
0.639 ms at 48 kHz. Simple rise tracks 50/70. These measurements support
using the relative rule on this instrument, with no general claim for
noisy input or sustained resonance.

The offline reference uses a weighted sum for power, absolute tick indices
and the last visits to the two threshold regions. RMS tolerance is 1e−13
for the alternative arithmetic. Pulse frames and intervals are exact.
