# Six strikes on a ringing plate

The [#394 model](../../dsp/plate_reference_test.mbt) borrows only the three
plate modes and weights from [rattle-B](../../experiments/mimium/modal/rattle-B.mmm).
Replace its three strikes with [#649](https://github.com/dowdiness/moondsp/issues/649)'s
0.33 impulses at zero-based frames 0, 13062, 22041, 27756, 31837 and 34286.
Run 120000 frames at 48 kHz. There is no metal output or gain stage.

## One transition per instance

At construction, multiply each pair by `hypot(c,s)^(1/L − 1)` in Double.
Each plate owns three zeroed pairs. For each mode, read the old pair once,
commit `(cu − sv + x, su + cv)` and use the **new** v in the weighted sum d.
An impulse at rest first emits zero. Every plate advances through silence.
Strikes add excitation without clearing tails. Reset restores initial state.

Each E owns one previous displacement, initially zero. Emit 1 only for
`previous ≤ threshold < d`, then store d. A sums six such detector outputs,
preserving simultaneous contacts. C reads the same six displacements, adds
them in strike order and detects once. B sums simultaneous inputs before a
single advance of its own plate and has a separate detector. Dry error is
the absolute difference between B and C **before** detection, over all frames.

| Decay | A · Σ E(Pᵢ(xᵢ)) | B · E(P(Σ xᵢ)) and C · E(Σ Pᵢ(xᵢ)), Double | Max dry error |
|---|---|---|---:|
| L=1 | none | none | 6.523e−16 |
| L=4 | none | 22696, 27972, 28448, 28998, 30043, 30621, 31653, 34301 | 1.416e−15 |

With identical linear transitions, aligned updates and zero initial states,
summing states commutes with the transition in real arithmetic. Rounding
breaks exact equality. Use #649's **< 5e−14** only for this Double dry
comparison. It covers the measured errors and stays far below the nearest
threshold distance (2.052e−6 at 30042 for L=4). The tests check that the
peak error stays below the minimum distance for each run. A and C share
every plate sample, so their different counts isolate detector placement.
In a separate wiring test, strike two plates at frame 0 and reset only B's
plate before frame 23. Only C fires at 23. This catches a C detector
reading B by mistake, which the six-strike score alone cannot expose.

## Why the fifth contact moves

Following [ADR-0042](../decisions/0042-float-dsp-signals.md), Float I/O rounds
impulses, plate outputs and each mix addition. Its weights, coefficients and
recurrence stay Double. RoundedCS additionally rounds only the scaled c,s
to Float and widens them back. AllFloat uses Float weights and arithmetic
throughout the recurrence and mode sum. The detector compares in signal
precision (0.20 or 0.20F), with exact widening for storage.

The table gives B's displacement and signed distance to threshold at L=4
(moonc 1.0.0-rc2, Native, JS and Wasm-GC). A stays empty. B and C have
identical contact frames within each row. Only the fifth contact moves.
At L=1 all detectors stay silent.

| Arithmetic | 30041 (d, Δ) | 30042 (d, Δ) | 30043 (d, Δ) | Fifth | Max dry error |
|---|---|---|---|---:|---:|
| Double | 0.198530272, −1.470e−3 | 0.199997948, −2.052e−6 | 0.201435168, +1.435e−3 | 30043 | 1.416e−15 |
| AllFloat | 0.198537901, −1.462e−3 | 0.200005829, +5.826e−6 | 0.201443285, +1.443e−3 | 30042 | 1.185e−6 |
| FloatIO | 0.198530287, −1.470e−3 | 0.199997962, −2.041e−6 | 0.201435179, +1.435e−3 | 30043 | 2.980e−8 |
| RoundedCS | 0.198537230, −1.463e−3 | 0.200005159, +5.156e−6 | 0.201442599, +1.443e−3 | 30042 | 2.980e−8 |

The coefficient change alone suffices here. For other arithmetic, inspect
coefficient generation, rounding sites and evaluation order before deciding
which comparisons apply. These results give no one-frame scheduling allowance.

## Replay gate for #395

Pass a block renderer to `check_plate_partitions(render=...)` in the
[tests](../../dsp/plate_replay_test.mbt). The oracle scans absolute frames.
Blocks consume strikes in `[start, end)` using a separate cursor. As in the
[clock experiment](2026-12-18-dsp-clock-replay.md), preallocate before replay.
At fixed arithmetic and backend require identical finite dry bits, all three
contact traces and final modes and detector histories. Test 1, 64, 128, 480,
repeating [31, 512, 79, 1, 131] and a split at 22696 with an empty block
and two single frames. The latter checks both the crossing and held level.

```sh
for t in native js wasm-gc; do
  NEW_MOON_MOD=0 moon test dsp/plate_replay_test.mbt --target "$t"
done
```

Multiple clocks and rejecting instantaneous cycles remain in #394.
The public bank (#575), listening study (#649) and production costs remain open.
