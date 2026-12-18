# When does a push reach the next clock?

This [#394 experiment](https://github.com/dowdiness/moondsp/issues/394)
isolates amplitude feedback from ORBIT 3. The [model](../../dsp/orbit_reference_test.mbt)
uses three separate [cell clocks](2026-12-18-dsp-clock-replay.md) at 48 kHz.
Bass (0) feeds metal (1), metal feeds drum (2), and drum feeds bass. All
three use the same cell sound. The base rates of [8, 9, 7] cells/s, gain
g = 1 and zero extra delay are choices for this experiment.

## One completed window

Start with zero clock states, sums and window count. Hold the base rates.
Apply operations in input order before reading frame n. Push sets only
the bass bump to 1. Reset restores all three clocks, sums, count and rates,
preserving absolute time and the score cursor. Its frame starts a new
window. Push then Reset cancels the push. Reset then Push keeps it.

Read each old phase once for the dry Float sample and cell crossing.
Frame 0 emits zero with no hit. Advance once at the held rate multiplied
by (1 + bump). Widen the same dry sample to Double and sum its absolute
value. After 48 frames, compute every next rate from the intact sums
using `base[i] + g * (sum_abs[(i + 2) % 3] / 48)`, then clear the sums.
Only amplitude crosses an edge. Frames 0–47 set the rates for advances
48–95. The earliest affected sample is 49. Blocks never close a window.

## First differences

Each triple lists zero-based frames in **bass, metal, drum** order.
Compare each push with no push over 48,017 frames. The rate excludes bump,
q is the position after the advance, and a hit records the first read of
a changed cell.

| Push | Held rate | q after tick | Dry Float | Hit flag |
|---:|---|---|---|---|
| 46 | 144, 48, 96 | 46, 48, 96 | 47, 49, 103 | 3219, 5305, 6801 |
| 47 | 192, 96, 144 | 47, 96, 144 | 48, 97, 145 | 3220, 5305, 6801 |
| 48 | 192, 96, 144 | 48, 96, 144 | 49, 97, 145 | 3220, 5305, 6801 |

Moving Push from 47 to 46 puts the first changed bass sample inside the
first window. Drum q changes at 96, yet the two dry values round to the
same Float through 102. At 103 the bits are `0x3e9c96ea` and `0x3e9c96eb`.
Comparing Push 47 directly with Push 48, drum samples first differ at
148 and all three hit sequences remain identical throughout this take.

At g = 0 the other voices stay unchanged. Cutting only drum → bass keeps
both forward effects while bass holds 8 cells/s. Each control has its own
unpushed take. Reversing voice order, muting the metal monitor or recording
its dry output leaves the feedback and the clocks unchanged.

## Comparing [#395](https://github.com/dowdiness/moondsp/issues/395) candidates

Pass `render=` to `check_orbit_partitions` and `check_orbit_monitors` in the
[tests](../../dsp/orbit_replay_test.mbt). Fill the fresh take's preallocated
traces and final state. The oracle matches absolute frames and sums stored
samples. The block path consumes events in `[start, end)` and accumulates
as it goes. Test 1, 64, 128, 480 and the repeating schedules
[31, 512, 79, 1, 131] and [47, 0, 1, 0, 1, 79]. The long take ends with
17 samples in the last window.

At fixed arithmetic on each target require finite, bit-identical dry samples,
exact operations, rates, bumps, positions, hits and final clock and window
state. Delaying rate use by one frame first failed at bass frame 48 even
without a push (8 instead of 8.08218597972882). A separate offline comparison
of the four ring reference traces above found identical bits on Native, JS
and Wasm-GC with moonc 1.0.0-rc2. The tests run each target independently.

```sh
for t in native js wasm-gc; do
  NEW_MOON_MOD=0 moon test dsp/orbit_replay_test.mbt --target "$t" || exit 1
done
```

Instantaneous cycle rejection, other observations such as brightness and
onset intervals, longer history (#670) and production costs remain open.
