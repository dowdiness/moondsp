# ADR-0039: Pattern documents carry the cost of one query

- **Status:** Accepted 2026-11-30
- **Date:** 2026-11-30
- **Amended:** 2026-12-29 ([notes a block meets](#amendment-2026-12-29-shares-and-cuts), #827)
- **Source:** [Amp thread T-01a21a9b](https://ampcode.com/threads/T-01a21a9b-fab6-7313-a39e-14cd212134d5);
  measurements in the [performance record](../performance/2026-11-27-playback-admission-sequences.md)
- **Refines:** [ADR-0024](0024-time-maps-defined-once.md) (each time transform
  is defined once): the cost of a query is defined beside the query it bounds.
- **Related:** [technical reference, player admission](../technical-reference.md#browser-player-ownership-and-source-updates)

## Context

Before the player accepts a source, admission bounds what one query over the
player's window can cost, in events and in work. `mini` owns that bound: it
turns the syntax into a private `MiniQueryWork` tree and estimates it.

That estimate restates, in another package, how `pattern` cuts a query into
pieces, and the two have drifted apart twice. After ADR-0024 a sequence
queries each slot's child over the intersected piece only, but the estimate
still charges a whole child cycle per slot, so a nested arpeggio estimates
16 times its flat spelling and songs that would play are refused. `.s(...)`
was estimated as an ordinary merge while its query grew with note length.

The estimate's work has no unit a query can be measured in, so its soundness
cannot be tested; its error multiplies with nesting depth; and one flag,
`aligned`, carries two meanings.

Admission also has to stop alias DAGs (`let a1 = a0 + a0.fast(2); …`), whose
layers double per level. Their documents were exponential to build only
because `MiniDocBuilder` kept each node's content as text that embedded its
children's; keeping the composable seed instead (`550c970`) makes building
proportional to the source. Lowering stays exponential, because each layer is
its own playback material, so admission must run before lowering.

## Decision

1. **Every `PatternDoc` carries the cost of querying its root.** A document
   computes it the first time it is asked, from its nodes' rules and the
   costs the documents it holds already carry, and keeps it: documents never
   change, so the cost cannot go stale, and a definition shared by many
   references is costed once. Each node's rule sits in `pattern` next to the
   lowering it bounds, and the piece rules read the same `TimeMap` the query
   reads. Documents hold no opaque runtime pattern, so every document has a
   cost.

2. **A cost is summarised independently of the query width.** Events and
   work are each `q·w² + d·w + r`: `d` a peak density in the node's own
   cycles, `r` a boundary term that depends on how the query lies on those
   cycles (exactly one cycle, starting on a boundary, ending on one, inside
   one cycle, or anywhere), and `q` only from merges. The cost also carries
   the composed exact-time magnitude, because exact times otherwise overflow
   silently, and the query depth, because a deep chain overflows the stack.

3. **Work is counted in query calls, the events each layer returns, and
   each step of a merge's fold**, including the layers lowering adds, on
   `pat()` and on both per-entry playback paths. A private counter in
   `Pat::query` and the merge kernels, read only by `pattern`'s whitebox
   tests, measures it; property tests check that the counted cost never
   exceeds the bound.

4. **The work limit is a time budget: one third of an audio quantum**,
   divided by the time per unit measured in a Chromium AudioWorklet running
   the release build. When a shipped source does not fit, the arrangement
   multiplier is examined for slack; the budget is not raised.

5. **Admission checks each finished document once, before it is lowered**:
   a pattern's root, or each song section. `pattern` owns the mechanism
   (`PatternDoc::query_cost`); `mini` owns the policy, the limits. An
   intermediate expression is not judged on its own.

6. **Songs keep their arrangement rule.** The largest section cost is
   multiplied by `maximum_overlap × (ceil(width / minimum_length) + 2)`,
   capped at the occurrence count, and doubled when the song repeats.

7. **The notation projection asks for the cost of a query that starts on a
   cycle boundary, and bounds only its work, depth and growth.** The editor
   already counts the events the projection query returns against its
   256-occurrence limit, so the projection does not compare the event bound
   with it a second time. A sequence's density is its densest slot's, which
   overcounts a whole-cycle window (a layer whose weights total 256 has 17
   events and an event bound of 257); with the count as the only event limit,
   that overcount costs the projection nothing, and no whole-cycle or
   average-density term is added to `pattern` for it.

8. **`mini` keeps only construction limits**: source length, nesting, Euclid
   steps, weights and occurrences. `MiniQueryWork`, its
   estimate, `aligned`, the width guard and the per-expression check leave
   `mini`.

## Consequences

- `pattern` gains a public cost API and one cost record per document node,
  built off the audio thread.
- A change to how a node queries must change its cost rule in the same
  file; the property tests catch a rule that falls behind.
- Admission verdicts change: nested sequences that were refused are
  accepted, and `note("60*1000 ~")` is accepted. Sources the old estimate
  refused for amplification stay refused.
- Exact-time overflow that returns wrong answers without admission is a
  defect of `pattern` itself, outside this decision.

## Alternatives considered

- **Estimate each slot over its intersected piece, in `mini`.** It fixes the
  reported case, but keeps a second copy of `TimeMap`'s rule, leaves about
  2× per nesting level, and keeps work unmeasurable.
- **Check after every document constructor.** Unnecessary once building is
  linear, and a wide `stack` would still do its work before the check.
- **Carry the cost on the lowered `Pat`.** Lowering an alias DAG is
  inherently exponential, so admission must run before it.
- **Query one period and take the worst window, or compile an event table
  per period.** Periods can be millions of cycles, so either needs a static
  fallback, and two estimators would answer one question.
- **A work budget at query time.** It drops events while playing and refuses
  nothing before Play.
- **Raise the limits.** The gap between spellings would remain.

## Amendment 2026-12-29: shares and cuts

Decision 6 is replaced, and decision 2 made more exact (#827,
[design](../plans/2026-12-29-true-note-count.md)).

- For events, `d·w` bounds the share of each note's length that lies in the query and
  `r` the ends that the query clips. `.ply(n)` therefore multiplies `d` alone.
- Parts that follow one another divide a query's width. A window spends the largest sum
  of `d·w` among parts that sound at one instant, plus the `r` of every part it touches.
- The compiled score is counted by the same two rules, for each amount that has a limit.
