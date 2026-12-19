# RETURN 64 listening guide

A one-sample difference in the delay send moves **16 played onsets** in
*Hinge*. The pulse stays at 120 BPM. Start eight seconds into the two
takes to hear which part of the bar answers. The other two scores give
the room and the delay different jobs.

## Render the eight performances

From the repository root with the MoonBit dependencies installed, run

```sh
python3 -B scripts/duet-study/return64.py --suite music --target native
```

The first line names a new directory under `.codex-runtime/`. Set `out`
to that directory for the check below. Use the same
command with `--target js` or `--target wasm-gc`. Each performance runs in
its own test process. No external samples or audio software are required.
To verify the complete eight bars, pass that directory to the
[score and timing check](../../scripts/duet-study/check-return-music.py).

```sh
python3 -B scripts/duet-study/check-return-music.py "$out"
```

It reads the recorded rates, recovers cell crossings with integer
division and checks drum, bell and rest positions against independent
bar patterns. Run it on either the music suite or the default full export.
New scores can still be rendered freely.

| Play these WAV files in order | Listen for |
|---|---|
| `joinery-off`, `joinery` | Follow the foot against the pairs of mallets, especially in bars 1 and 5. |
| `cistern-off`, `cistern` | Follow the soft repeat of the same note on the left. Compare the first call with the next three. |
| `hinge-19`, `hinge` | Start at 7.5 s. Follow the pickups before and after each low C. |
| `hinge-19-off`, `hinge-off` | Same two send gestures, with the clock gain at zero. |

Append `-wet` or `-dry` before `.wav` to solo either side of the mix.
These are stems of the same performance. The OFF takes still play through
the effects. All use 48 kHz stereo PCM16 with a common gain of 0.90 and a
linear fade over the last 4,800 frames. The Float data, detector and clock
never see either change. There is no per-take normalization. Leave the
playback gain fixed between takes.

Each [score](../../dsp/return_scores_test.mbt) has eight bars of sixteen
cells. A low PM head on the beat, a shorter head on pickups and individually
ringing bars come from [the duet](../../dsp/duet_voices_test.mbt). Negative
score entries are ghost notes. A zero leaves space for the effects. The
following choices are compositional judgements based on measured timing,
levels and separation of the parts. A listening panel and device playback
are still open.

## Groove · Joinery

The D bass figure returns in bar 5. The room still carries the end of
bar 4. To keep a steady foot, give the clock **two cells per 250 ms**.
Only the first 125 ms take a new bend from the energy of the reverb.
The other half repays the displacement in the remaining time, with no
phase reset. Gain −1.1 and a 63 ms lag make a louder tail postpone the
second sixteenth. The signal is `P / (P + 0.00035)` before gain and tanh.

All 64 eighth-note positions stay fixed. All 60 played odd cells move
later, by 29 to 1,868 frames (0.60–38.92 ms, median 32.97 ms). The first
has little tail to work with. This leaves a reliable point for another
player to join while the space between the hands changes.

## Echo · Cistern

A bell calls, a quieter mallet touches the same bar, then a lower drum
answers. Send 0.68 into the delay and use its stereo return alone for the
attack detector. A pulse accelerates the clock for 42 ms before smoothing.
The clock repays the advance by the next quarter.

The first nonzero left echo is at frame 9,001. The detector fires at
9,071 and the first faster advance is at 9,072. The second mallet lands at
10,496 instead of 12,000. It cuts off the ringing bar on that very frame.
Once the repeats overlap, earlier echoes can set up a new strike **before**
the reflection of the current call becomes audible.

At gain 0.7938, 21 of 23 played answers land exactly 9,000 frames
(187.5 ms) after the call. This is the delay time, measured between
triggers. The attack waveform can start later. Cells 2 and 66 are the
exceptions, at offsets +1,496 and +1,468 from the nominal reflection.
Both follow an opening in the texture. Their small gap gives a listener
a chance to pick out the two sources.

This alignment is deliberately tuned. In the 13-point scan, gains 0.7937
and 0.794 put the median answer one frame after and one frame before the
nominal echo. The clock spends 28.98% of this take at its lower bound
while it pays back the advances. It is an effect for this sparse score.
A busy part would have much less room for that return stroke.

## Edge · Hinge

At the fifth bar, lift the delay send from 0.460 to 0.464 for 19 or
20 frames, then restore it. Only sample 384,019 has a different send
coefficient. The drum, score, detector settings and starting state match.
The [test](../../dsp/return_music_test.mbt) follows the extra sample
through a detector on the delay return with a deliberately high threshold.

| Event | 19 frames | 20 frames |
|---|---:|---:|
| First different echo sample | 393,019 | 393,019 |
| Rise at frame 393,215 | 0.05099704 | 0.05100070 |
| Cross 0.051 | no | yes |
| First advance with a different rate | 393,216 | 393,216 |
| Mallet at cell 66 | 396,000 | 394,540 |
| Short drum at cell 67 | 402,000 | 398,978 |

The longer gesture brings the mallet forward by 30.42 ms and the next drum
by 62.96 ms. In the 8–12 s passage, the two versions respond on alternating
quarters. For example, on the next quarter the shorter gesture fires and
the longer one stays below threshold. The accent switches sides. All
quarter boundaries still agree. The two phase traces agree continuously
from 12.5 s through the end of this take.

Two controls isolate this effect. With both clock gains at zero, the echo
changes but all dry samples and played onsets agree. With the longer send
and the shorter take's **recorded rates**, the extra pulse still occurs
at 393,215. The later pulses follow the shorter take. See `hinge-path.csv`
for the three rise values at every disputed read. This particular phrase
needs the clock response to carry the change beyond the original edit.

## Other settings

```sh
python3 -B scripts/duet-study/return64.py --suite alternatives
python3 -B scripts/duet-study/return64.py --suite sweep
```

The alternatives have the same scores and all three monitors. The sweep
writes `cistern-offsets.csv` and the [clock study](2026-12-19-dsp-return-64.md)
writes onset comparisons. Use repeatable `--take` options in the default
suite to compare selected versions in one directory.

| Take | Why keep it as a contrast |
|---|---|
| `joinery-loose` | Room level and colour move 90 hits in both directions, including the bass pickups. The earliest moves 72.29 ms ahead. |
| `cistern-wide` | Gain 0.7 leaves a small separation between echo and mallet. |
| `cistern-fast` | Gain 1.5 lets some answers lead the echo by over 30 ms. |
| `cistern-long` | A 320 ms exclusion interval rejects intervening echoes. The responses cluster near 219 ms. |
| `hinge-easy` | Lowering the threshold to 0.045 admits 12 pulses, including weaker calls. |
| `hinge-hard` | Gain 2.0 pulls the last pickup almost 100 ms early and squeezes the shortest gap to 61.65 ms. |

The tempo constraints and detection thresholds belong to these pieces.
See the [performance measurements](../performance/2026-12-19-dsp-return-64.md)
for the separate cost of observation and recording.
