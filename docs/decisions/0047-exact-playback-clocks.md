# ADR-0047 — Exact clocks for admitted playback

Accepted 2026-12-16 · [Issue #569](https://github.com/dowdiness/moondsp/issues/569)

This replaces the authored-content entry point in [ADR-0030](0030-players-accept-scores.md)
and the snapshot and entry types in [ADR-0031](0031-playback-material-is-one-view.md).
The [document work limits](0039-pattern-documents-carry-their-query-cost.md)
still apply.

## Problem

At 48 kHz with 128-frame blocks, `bpm(120.001); note("0").fast(0.9999997)`
lost the onset at sample 983,896,097. An absolute rational numerator grew
with elapsed time. Multiplying it by the rate could overflow even though the
cycle, phase and output sample were all representable. Skipping that piece
turned arithmetic failure into a musical rest.

## Keep cycle and phase together

A [position](../../internal/clock_grid/position.mbt) holds a floor cycle `c`
and a coprime phase `p/q` with `0 ≤ p < q`. Every transform operates on both
parts. A positive rate `n/d` applied around an anchor splits the difference
in whole cycles by `d` before multiplying. Only the remainder and the
fractional phase enter the common denominator calculation. Reflection
reverses the side of a boundary. `try_retime` accepts only positive rates.
`try_reflect` mirrors a position around the middle of a cycle. The query
also swaps the reflected endpoints. Half-open spans give a shared onset to
the right-hand query alone.

A section uses `Placement::to_local_time` to find the portion to query and
`Placement::to_parent_time` to place the result. Event spans and control
samples use the same segment of the time map.

`every` sees the cycle on its own input clock, including inside another
rate change. Degradation uses the local whole onset. A clipped part affects
visibility without changing that identity. One-shot signals measure age
from entry. Periodic signals use the phase at the sample, with an explicit
side for a discontinuity. The control and event use one composed placement
through the section and repetition. Source-frame coordinates are captured
locally before enclosing transformations.

## Prove the clock at compilation

The [compiler](../../mini/score_clock.mbt) starts with the actual tick grid
and the denominators of the placement and repetition boundaries for one
occurrence. Independent parts can use independent grids. For a grid `D`
and rate `n/d`, cancellation leaves a factor dividing `H = D / gcd(D,n)`.
Check `H × (n + d)` against the signed integer range before computing the
phase sum. The child denominator divides `H × d`. On the inverse transform
the denominator introduced by `d` cancels. A separate path bound limits
growth of whole-event boundaries. Unsupported paths produce a `Magnitude`
diagnostic before playback.

The [transport horizon](../../internal/clock_grid/horizon.mbt) limits the
outer position to less than `2^63 / (384000 × 240000)` cycles at every
sample rate, about 100,080,000 cycles. The product of the larger of each
rate's numerator and denominator along a path is at most 10,000,000.
Even scaling the entire horizon by that factor stays below `1.01 × 10^15`
cycles. Reflections and slot boundaries use local anchors. A unit offset
at each of the 64 levels, each enlarged by the full factor, adds at most
640,000,000 cycles. The whole-cycle calculation therefore has room in a
signed 64-bit register independently of the phase denominator.

The [arrangement sweep](../../mini/arrangement_windows.mbt) counts work in
an entire block. A width of `k` full laps plus a residual `r` contributes
`k` copies of each part, plus each interval overlapping the residual at
either side of the seam. A window starting inside an occurrence may touch
an additional copy even for `r = 0`. Process tied boundaries together so
adjacent intervals do not inflate the peak. Authoring and compilation run
the same sweep.

## Keep authority with the destination

[`Player::compile`](../../player/README.mbt.md) accepts a frozen
`PlaybackInput` and returns a cue bound
to the player's program, clock and voice layout. The audio callback executes
that program using preallocated registers. A solo selects from that same
program. `ScoreInfo` describes music and supplies the selection targets.
The transport retains its own finite tick and deadline range.

A `PatternSnapshot[A, O]` carries `Unit` or `EventOrigin` as its origin
type. `entry(index)` returns an optional handle containing the member and
its control bindings. A song lists those handles directly. A missing handle,
an empty query and an unrepresentable time are distinct outcomes.

The offline renderer accepts patterns and songs directly. A pattern loops
each entry at its own bounded period. A song plays once. `song.repeat()`
requests another pass after every complete arrangement, including its gaps.
The choice belongs to that use of the song and leaves the song finite.
`play`, `replace` and `queue` check the music before changing the renderer.
A caller can also capture a `PlaybackSnapshot` to inspect and reuse it.

Lowering selects the tracked or untracked entry constructor once. The
renderer combines the resulting entries before the first event query.
A tracked onset keeps its source atom, reference path and source frame
through placement. Untracked onsets sound without reporting a source.

Arbitrary MoonBit callbacks run through [OfflineRenderer](../../scheduler/README.mbt.md).
Their rational interfaces can require a time outside the signed numerator
range. Propagate `QueryError::TimeOverflow` through queries and controls,
restoring the caller's output prefix. Check a complete block and its
followers before dispatching onsets or committing a pending edit. A failed
query clears the voices and output and leaves the clock in place.

## Verification

The [late-clock tests](../../mini/score_clock_wbtest.mbt) cover the failing
onset, nested transforms and split boundaries. The
[continuous test](../../scripts/score_admission/check-long-playback.sh)
renders 7,694,200 consecutive blocks from sample zero and compares all
10,260 onset samples. The [kernel check](../../scripts/score_admission/check-kernel.sh)
checks allocation behavior independently.
