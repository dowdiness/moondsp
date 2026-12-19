# Which sample comes back?

This [#394](https://github.com/dowdiness/moondsp/issues/394) experiment
keeps the [compiled graph contract](../technical-reference.md#34-cycle-detection-and-feedback).
Frames start at zero. At 48 kHz, the [PatchRuntime test](../../graph/graph_feedback_test.mbt)
renders constant 1 with gain 0.5 and no internal delay feedback. It compares
16 samples per run against indexed history, including the next block for
each fixed runtime size (1, 2, 8). For total lag d, y[n] = 1 + 0.5 y[n−d],
with y[n] = 0 before frame 0.

| Extra delay after prev | d | First eight outputs | Frame 8 |
|---|---:|---|---:|
| Absent or 0 | 1 | 1, 1.5, 1.75, 1.875, 1.9375, 1.96875, 1.984375, 1.9921875 | 1.99609375 |
| 1 | 2 | 1, 1, 1.5, 1.5, 1.75, 1.75, 1.875, 1.875 | 1.9375 |
| 2 | 3 | 1, 1, 1, 1.5, 1.5, 1.5, 1.75, 1.75 | 1.75 |

[PatchBuilder::feedback](../../graph/patch.mbt) closes the graph.
The [compiled back edge](../../graph/internal/runtime/graph_process.mbt)
already carries one zero-initialized sample. Adding a delay stacks the
two lengths. Separately, [DelayLine](../../dsp/delay.mbt) can feed its own
delayed read into its write. Its zero-delay output still depends on the
current input even though a later read can see the saved sample.

## Candidate rule for an explicit loop

Start with the initialized step and composition in [#675](2026-12-18-dsp-composition-laws.md).
Given `body : P[(A,H),(B,H)]`, a finite seed of type H and a fixed positive
sample count d, `loop(body, seed, d) : P[A,B]` needs just d cells of H.
For each frame apply operations in order, read all old taps, evaluate
the body once, return B and commit each H once. Reset refills all cells
and rewinds their cursors before that frame. A unit delay is a one-cell
history. Longer delays compose these or use a ring. Independent histories
can be paired. No additional sample is implied by connecting a return.

The [test model](../../dsp/causal_feedback_test.mbt) classifies dependencies
at construction. Remove only edges guaranteed to read strictly past,
initialized data. The remaining edges must admit a topological order.
Include each dry bypass, even through a stateful effect. A variable tap
that can reach zero counts as current throughout its permitted range.
Allow it off cycles or guard the cycle elsewhere. A stronger guarantee
would require enforcing a positive minimum or revalidating outside render.
The model uses fixed, small buffers and hand-written sample code. It
neither schedules arbitrary graphs nor solves instantaneous equations.

We checked 19,683 three-vertex patterns (absent, current or past per edge)
against an independent list of all simple cycles. 3,968 admit a current
order. A separate case puts a dry path beside a delayed path. Exempting
an entire component containing one delay missed word 32 and a dry subloop.
Adding one sample changed the lag-one output at frame 1 from 1.5 to 1.
Writing the first history early changed A at frame 2 from −0.625 to
−0.59375. The restored code matches finite Float bits on Native, JS and
Wasm-GC, including after a mid-block reset with unequal nonzero seeds.

## Evidence and boundaries

| #394 acceptance | Evidence | Remaining boundary |
|---|---|---|
| Types, operation order and minimality | [#675](2026-12-18-dsp-composition-laws.md) derives identity and fanout, this note derives storage from finite history | Choice of exposed operations |
| Generated laws, sharing, reset and causality | #675 independent histories and series, this enumeration and mutual recurrence | No general compiler proof |
| Partition invariance | [#672](2026-12-18-dsp-clock-replay.md), [#674](2026-12-18-dsp-orbit-replay.md) and the mutual example include empty and uneven blocks | PatchRuntime uses its configured size |
| First output, impulse, branches, simultaneous operations | #672 old phase and ordered operations, #675 mute, freeze and reset, [#673](2026-12-18-dsp-plate-replay.md) new displacement | Trigger semantics remain operator-specific |
| Exact and approximate laws | Fixed arithmetic and backend for exact replays, #673 tolerance for changing the grouping of linear sums, 0 vs 8 nonlinear crossings | No general reassociation or cross-target bit guarantee |
| Implementation tradeoffs | Options below and [#395](https://github.com/dowdiness/moondsp/issues/395) | Mixed-rate history, processed stereo return and integration are separate work |

| Authoring choice | Reproducibility | Predictability and author effort |
|---|---|---|
| Keep existing feedback | Existing patches retain their timing | Brief, count the built-in sample when adding effects |
| Declare length and seed on the return | A declared lag of one gives row one directly | Write both parameters, reject unguarded wiring at construction |
| Insert delays on more cycles | Moving a cut or adding a tap can change the instrument | Short expressions, hard to infer total lag from the code |

Keep existing patches intact. For experiments use explicit histories
and reject dry cycles. Public syntax belongs to [#397](https://github.com/dowdiness/moondsp/issues/397).

Run `NEW_MOON_MOD=0 moon test graph/graph_feedback_test.mbt --target native`
and `NEW_MOON_MOD=0 moon test dsp/causal_feedback_test.mbt --target native`.
Repeat with `js` and `wasm-gc`.
