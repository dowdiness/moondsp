# When does a drum accent come back as a rhythm?

In this [#670](https://github.com/dowdiness/moondsp/issues/670) study,
one stronger stroke delays the next bell by **48 ms** and the following
drum by **20.58 ms**. Cut just the return and the bell still moves.
The drum keeps its original time. Give the clocks the **spacing** of the
last two attacks and the effect can last across a bar line.

## Listen

Run from the repository root with Python 3 and the MoonBit dependencies
installed. Each command prints a fresh directory under `.codex-runtime/`.

```sh
python3 -B scripts/duet-study/reply.py --target native --suite touch
python3 -B scripts/duet-study/reply.py --target native --suite music
python3 -B scripts/duet-study/reply.py --target native
python3 -B scripts/duet-study/detect.py --target native
```

Both scripts also accept `--target js` and `--target wasm-gc`. Without a
suite, `reply.py` includes all the music, the longer ringing bars and the
12-second mono comparisons (`--suite study`). The detector command scores
[four rules and two controls](2026-12-19-dsp-attack-detection.md) separately.

### How much does a small change in touch buy?

Start with `touch.wav`. Each four-second pair plays the opening bar of
Signals twice from rest. Only the first drum velocity changes, from .60
to .65. On the stronger stroke the relative rise clears .19 at frame
239, just before 5 ms. The weaker one stays below. In `touch-solo.wav`
only the bell is audible. Listen to the space before its first note.

| Pair starts at | Response | First bell shift | Following drum shift |
|---:|---|---:|---:|
| 0 s | RMS | +4 frames | 0 |
| 4 s | Pulse | +2304 frames | +988 frames |
| 8 s | Hybrid | +1109 frames | +473 frames |

The pulse acts like a switch between two spacings. The hybrid roughly
halves the jump. `touch.csv` gives offsets from each bar start. A pulse
offset of −1 means no read fired in the first 125 ms. Each splice has
a 4 ms fade at the end of the bar.

### Can I play that switch reliably?

Only with some margin. The same command also renders `alignment.wav`
and `alignment-solo.wav`. Each pair now holds velocity constant. Start
**both scores** 34 then 35 frames into the same 1 kHz control window,
by subtracting eight phase units per silent frame from each initial
phase. Trim the leading silence before listening. The two opening drum
signals match bit for bit for the first 6000 frames in each pair.

| Pair | Velocity | Pulses across 48 possible starts | First bell, after trimming 34 / 35 frames | Next drum, 34 / 35 |
|---|---:|---:|---:|---:|
| 0 s | .60 | 0 | 6000 / 6000 | 12870 / 12870 |
| 4 s | .65 | 40 | 8304 / 6000 | 13858 / 12870 |
| 8 s | .70 | 48 | 8304 / 8304 | 13858 / 13857 |

At .65 the read at frame 143 measures RMS **.190431** on the first
bar and **.189838** on the second (`rms_at_143` in the CSV). The
stroke has been sounding for 109 or 108 frames respectively. The
five-ms lookback is still silent, so these numbers fall on opposite
sides of the .19 threshold. No read crosses it for starts 35 through 42.
A one-frame change in the placement of the same drum makes a **48 ms**
difference to the bell and **20.58 ms** to the next drum. These are
different inputs to a fixed control schedule.
Changing only the host block boundaries leaves each version invariant.
Even at .70, when every first bell has the same offset, the next drum can
differ by a frame in this pair. I would keep accents clear of the
boundary for a part I wanted to repeat by hand.

`alignment.csv` records the first 300 ms for all 144 placements. Offsets
are relative to the opening hit. The six examples with a nonnegative
`bar_start` continue through a whole bar for audition.

### Eight bars with a single edit

Use `--suite music` for the short set without the longer decays. Compare
`-plain.wav` and `-edit.wav` from 1.5 seconds. Add `-solo` before
the extension to hear the metal alone. These [eight-bar scores](../../dsp/attack_scores_test.mbt)
use the same tuned PM heads and inharmonic bars as
[Night and Ripple](2026-12-19-dsp-duet.md). One change on A raises
velocity from 0.10 to 1.00 at absolute cell 16. This scales excitation,
pitch sweep and modulation together. The sheet of notes stays the same.

* **Signals** (`signals-edit.wav`). This is my pick for playing accents.
  The little answering strokes are audible, but most leave the other
  clock alone. A calls 20 times in 61 hits and B calls 21 times in 60.
  Listen to the first four B spacings, **202, 250, 250, 298 ms**. On the
  same score `signals-all-edit.wav` listens to every stroke and alternates
  240.1 and 259.9 ms. I prefer the longer breathing space before the next
  strong note. The denser response makes the two halves sound too alike.
* **Lanterns** (`lanterns-edit.wav`). A pulse supplies the main displacement
  and level shapes the approach. The offbeat bell moves 28.83 ms late
  and the pickup follows 12.44 ms late. All 32 quarter notes still land
  on the grid, including silent cells. This is the gentlest of the three.
* **Stones** (`stones-edit.wav`). A short interval pulls the neighbour
  forward and a long one holds it back. The first two affected bells move
  11.25 and 63.25 ms early. Eight drum strokes and six bells move in all.
  The effect reaches bar 3. In `break-edit.wav` both voices rest on beats
  3 and 4 of bar 2. Both interval estimates expire. Only two drum strokes
  and three bells move, and the two dry tracks each match their own
  unedited take bit for bit from 4 s on.

### What if the bell rings longer?

Compare `signals-edit.wav` with `signals-ring-edit.wav`, then make the
same comparison with `signals-rms-edit.wav` and `signals-rms-ring-edit.wav`.
Only the first two metal decay constants change, from 2150 and 1140
samples to 3620 and 2700. The offline room stays fixed.

| Driver on Signals | Drum hits moved | Bell hits moved | Largest drum shift |
|---|---:|---:|---:|
| Level | 30 | 28 | 416 frames |
| Accent pulses | 0 | 0 | 0 frames |

Even the pulse clock takes a different path. The first B pulse discrepancy
at frame 258191 changes A's advance at 258192. The clocks recover before
the affected stroke. A's whole dry signal matches. The result depends
on the material. The longer tail masks a soft bell at 324024 on Lanterns.
A threshold useful for keeping a groove can be a poor transcription rule.

## Compare the routes

Use `pulse-plain-mix.wav` and `pulse-edit-mix.wav` or the corresponding
`-solo.wav` files. Every row uses the same repeating one-bar score, initial
states and edit. The routes already run before the accent, so compare
*within* each pair. Times are the first differing zero-based frames at
48 kHz. A hit time compares the presence of a stroke, ignoring velocity.
The last column gives the shift of each first affected hit, edited minus
plain in ms. A dash means no difference during the take.

| Pair | A cue | B rate | B hit | A rate | A hit | Shift B / A |
|---|---:|---:|---:|---:|---:|---:|
| off | 96000 | — | — | — | — | 0 / 0 |
| rms | 96114 | 96480 | 102083 | 102096 | 108222 | +12.27 / +1.38 |
| pulse | 96823 | 96864 | 102000 | 102048 | 108823 | +48 / +20.58 |
| interval | 96000 | 96048 | 101856 | 104448 | 108000 | +53 / +13.25 |
| hybrid | 96223 | 96240 | 102038 | 102048 | 108285 | +28.85 / +12.35 |
| colour | 96114 | 96144 | 102244 | 102288 | 108240 | +1.58 / +0.13 |
| one-way pulse | 96000 | 96048 | 102000 | — | — | +48 / 0 |

* In **pulse**, A's dry changes at 96824. Its read at 96863 changes B's
  first advance at 96864. The plain bell at 102000 moves to 104304.
  The first dry difference on B is at 102001. At 102047 only the plain
  take has detected that bell. The return changes A's advance at 102048
  and moves its next hit from 108823 to 109811.
  In a separate test A's score contains only rests and its monitor
  is muted. Excite the head once before frame zero. Its dry sound alone
  produces a read at 47, moves B's rate at 48 and delays the first
  bell from 6000 to 8304. There is no A trigger to follow.
* In **interval**, B's pulses first differ at 101903. The plain pulse
  repeats a 250 ms estimate. It takes the edited pulse at 104447
  (303 ms) to change the estimate and the next advance. Ten B hits and
  six A hits move over the take.
* In **rms**, both rates driving B initially hit the same lower bound.
  A's levels diverge at 96143 and B's advances diverge at 96480.
  **Colour** uses the brightness-to-B and level-to-A wiring from the
  [earlier duet](2026-12-19-dsp-duet.md) with this study's bounded clock.
  Magnitudes depend on the chosen gains, mapping and material.

## From the dry sample to the next advance

[Reply](../../dsp/attack_feedback_test.mbt) owns two independent clocks,
instruments and [meter](../../dsp/control_meter_test.mbt) / [detector](../../dsp/attack_detector_test.mbt)
pairs. A score can be shared read-only. Construct and allocate optional
traces before processing. A reset before a frame restarts both scores,
phases, voices, energies, tick remainders, five-read histories, intervals
and offsets. The absolute output and recorder positions continue.

```moonbit
let song = signals_score()
let d = Reply(song, Pulse, edit=true, accents=true, anchor=true, monitor=0)
let out = FixedArray::make(96000, 0.0F)
let log = Some(ReplyTrace(out.length()))
d.block(out, 0, 47, log)
d.block(out, 47, out.length(), log)
```

Pass `None` to both calls to omit the recorder. Muting the drum affects
the returned mix. It still contributes exactly one sample to its meter
per frame.

1. Start each clock at phase 48000, one cell, and rate 8 cells/s.
   Consume a crossing, apply the strike, synthesize one dry Float and add
   the active rate. Send that same sample to the dry tap and monitor.
2. Each meter updates on every sample. On frames 47, 95, … read both
   completed observations. Each detector sees only its own RMS. The
   relative rule uses a .055 high threshold on A and .006 on B. Signals
   selects .19 and .105 to let quieter notes pass without a reply.
3. Record the **used** rates and post-advance phases. Compute both next
   rates from completed observations. Hold them for the next 48 samples,
   with zero extra delay. Neither block boundaries nor voice order carry
   timing information. Apply A monitor gain downstream. Only B feeds the
   [stereo room](../../scripts/duet-study/room.mbt.in) during offline export.

At each read the [clock](../../dsp/attack_feedback_test.mbt) keeps the
offset from steady time in thousandths of a cell. At 48 kHz a 1 ms
advance at one extra cell/s adds 48 phase units, exactly one such unit.

```text
offset += rate − 8
next_rate = 8 + clamp(goal − offset, −6, 6)
```

| Route | Goal from the other voice, negative for later |
|---|---|
| Off | 0, while both meters keep running |
| Level | −min(480, floor(g × RMS)) with g = 1400 to B, 2500 to A |
| Pulse | −384 for 190 ms to B or 100 ms to A after an accepted pulse, then 0 |
| Interval | clamp(2 × (250 − interval_ms), −400, 400), 0 when unknown |
| Hybrid | Average the level and pulse goals, truncate toward zero |
| Colour | To B, −min(480, floor(0.8 × Hz)) for RMS ≥ .01, otherwise 0. To A, level |

For Lanterns and Signals the goal is zero for the last 100 ms of every
500 ms beat. Even the full 480-unit offset can be repaid in 80 ms at six
units per tick. No phase jump is required. Stones uses no anchor.
The 250 ms reference in the interval mapping is a musical choice at
120 BPM. It does not estimate the tempo of an unknown recording.

## Evidence and scope

`takes.csv` lists the settings. `cells.csv` includes rests. `onsets.csv`
matches pulses to hits offline, including intentionally ignored soft notes
as misses. In `*-clock.csv` each rate applies from `first_frame` through
`read_frame`. The phase is after the latter frame. `first.csv` uses −1
for no difference. `shifts.csv` and `tails.csv` compare like cells across
edits and decay settings respectively. The Float files precede PCM16
conversion. The stereo room fades over the last 100 ms and there is no
peak normalization. Verify `SHA256SUMS` in each render directory.

On this host Native, JS and Wasm-GC agreed byte for byte on 72 WAVs,
200 Float streams and 42 CSVs. This includes all 17 pairs, the touch
comparison and the placement sweep. The compiler and target fields in
`run.json` are specific to each run. Compare data files across targets
after checking each directory's own manifest.

An independent offline calculation started with the exported dry Floats.
It recomputed both energies as weighted sums, detected pulses and
integrated the clocks from the control log. Over 976,000 voice readings,
maximum absolute errors were 1.12e−15 RMS and 4.61e−12 Hz rounded up.
Pulse frames, intervals, rates and cell frames matched exactly. Comparing
sets of hit frames and scanning the Float bits also reproduced all the
first differences in `first.csv`.

The [frame reference](../../dsp/attack_reference_test.mbt) shares the
voices and score. It derives advances from the absolute time, unwrapped
clock and an indexed RMS history. The block instrument accumulates an
offset and keeps only five RMS readings per voice. Compare finite dry and
monitor Float bits, used rates, phases, strikes and completed observations.
A reset at frame 105317 interrupts a control window after the accent.
Compare the suffix to a fresh performance, with the reset on a block edge
and inside a 128-frame block. Empty blocks leave even a pending reset alone.

In temporary faulty builds, consuming the observation on its last input
changed B's rate / phase at frame 47 from 8 / 384 to 2 / 378 on all
three targets. Requiring a score trigger also failed the silent-score
test on all three. A one-sample lag left B at phase 392 instead of 386
at 48 on JS. Other JS tests caught double synthesis at 1, post-monitor
measurement at 47, a swapped pulse source at 48 and a stale interval
of 177 ms at 105364 after reset. These changes were reverted.

Share sample observation, the control clock, edge history and interval
estimation. Leave thresholds, the choice to hear only accents, the
mapping to musical time and the beat constraint to each instrument.
The [host measurements](../performance/2026-12-19-dsp-attack-feedback.md)
and [replay tests](../../dsp/attack_replay_test.mbt) cover this private
example. Stereo output driving a clock remains open in #670.
