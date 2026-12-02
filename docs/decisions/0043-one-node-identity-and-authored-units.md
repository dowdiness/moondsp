# ADR-0043: A graph node has one identity, authored units are physical, and channel count is not a node kind

- **Status:** Proposed 2026-12-02
- **Date:** 2026-12-02
- **Source:** the design review of
  [ADR-0042](0042-graph-nodes-and-controls-are-typed.md) (PR #346), which
  kept three authoring contracts as constraints
- **Supersedes in part:** [ADR-0010](0010-compiled-template-runtime-boundary.md)
  (the authoring exchange type is no longer a positional `Array[DspNode]`;
  `AnalyzedGraph` stays the runtime exchange type)
- **Related:** [ADR-0009](0009-stable-identity-groundwork.md) (stable node
  identities), [ADR-0014](0014-dspnode-compiledtemplate-equality-and-compile-errors.md)
  (authoring equality), [ADR-0042](0042-graph-nodes-and-controls-are-typed.md)

## Context

ADR-0042 removes the validations caused by flat parameter slots and split
runtime arrays. It keeps three authoring contracts as they are, and each one
still causes accidental complexity of its own.

- **A node has two identities: its position and its id.**
  - Inputs refer to array positions. Every transformation therefore has to
    translate positions:
    - the builder shifts every input by an offset when it merges two node
      arrays (`node_with_offset_inputs`);
    - the optimizer returns an `index_map`;
    - topology edits return index maps (`correspondence`);
    - a topology edit that deletes a node discards all runtime state, because
      positions after it shift: `queue_topology_edits_impl` skips
      `copy_compatible_runtime_state_from` whenever an edit is a
      `DeleteNode` or `DeleteChain` (`graph_topology_controller.mbt`).
      Insertions append, so they keep positions and state;
    - ADR-0042's declared bindings would need the same remapping on merges.
  - Stable ids already exist beside the positions. `GraphDocument` keeps
    `ids` and `nodes` as two parallel arrays (`GraphDocument::from_nodes(ids~,
    nodes~)` raises `LengthMismatch`), and translates through
    `GraphIndexMap` "at the boundary where controls, bindings, and topology
    edits are translated to existing indices"
    (`graph/internal/authoring/graph_identity.mbt`).
- **Authored units follow the implementation, not the music.**
  - Envelope times are milliseconds (`attack_ms`; on the browser wire
    `attackMs`). Scores use seconds, so bindings convert with
    `ControlUnit::SecondsToMs`, which exists only for this.
  - Delay length and capacity are samples: `delay_samples`,
    `max_delay_samples`, the `DelaySamples(max)` domain, and
    `DelaySym::delay(Self, Int32, Int32, Double)`. A template therefore
    means a different time at each sample rate, and has to be authored for
    one.
- **Channel count is part of the node kind.**
  - `Gain`/`StereoGain`, `Clip`/`StereoClip`, `Biquad`/`StereoBiquad`,
    `Delay`/`StereoDelay` and `Output`/`StereoOutput` are separate kinds
    that do the same thing per channel.
  - Signal shape is an `Int32` (`MONO_SIGNAL_SHAPE`, `STEREO_SIGNAL_SHAPE`),
    and the tagless traits duplicate their operations (`StereoSym`,
    `StereoFilterSym`, `StereoDelaySym`).
  - The runtime names the stereo variants 58 times.
  - The browser wire does not have this problem: its `Graph()` exposes only
    `oscillator`, `adsr`, `biquad`, `gain`, `mul` and `output`.

## Decision

1. **A node is identified by its id, and inputs refer to ids.**
   - The authoring exchange type is an identified graph: every node carries
     a `GraphNodeId`, and every input names one. `GraphDocument` becomes this
     type, holding id and node together, so `LengthMismatch` and
     `GraphIndexMap` go away. `AnalyzedGraph::analyze` takes it. Positions
     exist only inside analysis and compile, which order the nodes
     topologically.
   - The builder gives every node a fresh id. Combining two builder values
     takes the union of their nodes and rewrites no reference, so the merge
     offset goes away.
   - An external DSL lowers to ids of its choosing; duplicate or missing ids
     are analysis errors. The browser wire keeps its positional encoding.
     Positions are a fine serialization, and the decoder assigns ids, as it
     already assigns bindings.
   - Bindings, topology edits and hot-swap state transfer name nodes by id.
     A delete therefore keeps every surviving node's state, instead of
     resetting the whole graph.
     The optimizer's and edits' index maps become internal to analysis.
     Hot-swap carries a node's state to the node with the same id and kind,
     whatever its position.
   - `scripts/check-public-boundary.sh` checks the new exchange type instead
     of `Array[DspNode]`. The same step updates the standing rules that name
     `Array[DspNode]` as the authoring exchange type: the boundary line in
     `AGENTS.md`, and `docs/external-dsl-lowering.md`.

2. **Authored values are in physical units, independent of sample rate.**
   - Times are seconds: envelope stages, delay length and delay capacity.
     Frequencies are Hz and levels are linear.
   - Compile converts to samples at the graph's sample rate. A delay length
     written at runtime is projected to the nearest sample within capacity,
     as `Dsp::write` already projects every value.
   - `ControlUnit::SecondsToMs` is removed, and graph and score agree on
     seconds. `MidiToHz` stays, because a pitch is not a frequency.
   - `@dsp.Adsr` and `@dsp.DelayLine` take seconds as well, so that one unit
     runs through the engine.
   - The browser wire's `attackMs`, `decayMs` and `releaseMs` become
     `attack`, `decay` and `release`, in seconds. This is a breaking change
     to the browser package.
   - The cutoff's sample-rate limit (Nyquist) stays a domain check, because
     that limit is physical.

3. **Channel count is a property of a signal, not a kind.**
   - `Gain`, `Clip`, `Biquad` and `Delay` process every channel of their
     input; `StereoGain`, `StereoClip`, `StereoBiquad` and `StereoDelay` are
     removed.
   - `Output` takes either shape, and whether the graph compiles to `Dsp`
     or `StereoDsp` follows from its output's channel count. `StereoOutput`
     is removed.
   - `Pan` (one channel to two) and `StereoMixDown` (two to one) remain,
     because they change the channel count.
   - Analysis infers each node's channel count from its inputs, as
     `Channels::{Mono, Stereo}` instead of an `Int32`.
   - Combining signals of different counts (`Mul`, `Mix`) stays a compile
     error, reported with both node ids.
   - Compile allocates per-channel state (a biquad or delay line per
     channel).
   - The tagless traits lose their stereo duplicates; `pan` and `mixdown`
     remain.

## Combined order with ADR-0042

ADR-0043 and ADR-0042 change some of the same code. In the order below,
nothing is rewritten twice, and ADR-0042's binding remapping on merges is
never built. Each row is one stacked PR.

| Order | Step | Why here |
|---|---|---|
| 1 | ADR-0042 step 2: `CompiledNode`, debug validation removed | The runtime then reads no authoring node, so decisions 1–3 here touch only analysis and compile |
| 2 | ADR-0042 step 4: check-then-apply batches | Depends only on `CompiledNode` |
| 3 | ADR-0042 step 7: per-onset allocations | Independent |
| 4 | Decision 1: one node identity | Before declared bindings and typed nodes, which then refer to ids from the start |
| 5 | Decision 2: physical units | Before `GraphParam` names exist, so they are named once (`Attack`, not `AttackMs`) |
| 6 | Decision 3: channel count | Before typed nodes, so they are typed over the merged kinds |
| 7 | ADR-0042 step 1: `GraphParam`, declared bindings, `BoundTemplate` | Bindings refer to ids; there is no remapping |
| 8 | ADR-0042 step 3: typed `DspNode` | Over ids, physical units and merged kinds |
| 9 | ADR-0042 step 5: owners hold a `BoundTemplate` | — |
| 10 | ADR-0042 step 6: voice gates; CLAP as a bound instrument | After order 3 |

Evidence for orders 4–6:

- **Order 4:** graph PCM fingerprint and Player PCM fingerprint against the
  base, bit-identical; hot-swap and topology tests, including a new one: a
  topology edit that deletes a node leaves every surviving stateful node's
  state on it across the swap. That test fails on the base, which discards
  all state after a delete.
- **Order 5:** PCM fingerprints, judged in two groups. Fixtures without
  envelopes, whose delay lengths are whole samples at 48 kHz, must stay
  bit-identical. Envelope fixtures may differ only by rounding, since a time
  in seconds times the sample rate is not computed with the same operations
  as one in milliseconds. The record states the largest sample difference,
  which must be below 1e-12. The browser smoke and live-smoke suites must
  pass, with the browser package's breaking change in `CHANGELOG.md`.
- **Order 6:** PCM fingerprints, including the stereo fixtures; graph
  benchmarks for stereo processing against the base; the CLAP allocation
  audit.

## Consequences

- A node's id is its only identity across authoring, edits, bindings and
  hot-swap. No public API returns or takes an index map.
- Templates are portable across sample rates.
- Of the parameter conversions, only those that change meaning remain:
  pitch to frequency, and per-target scale.
- The node vocabulary loses five kinds, and the tagless traits lose three
  stereo operations.
- These are breaking changes for external DSLs (the exchange type), for the
  browser package (envelope parameter names and units), and for `@dsp`
  (envelope and delay units). No aliases are kept.

## Alternatives considered

- **Keep positions and translate at boundaries** (the status quo, kept by
  ADR-0042). Every transformation and every consumer then needs an index map.
  This is the cost this ADR removes.
- **One arena per graph build, with handles.** References would not shift,
  but the tagless constructors (`ArithSym::constant`) take no build context.
  An arena would have to thread one through every expression. Fresh ids give
  the same stable references without a context.
- **Keep milliseconds and add seconds aliases.** Two units for one quantity
  is the accidental complexity this ADR removes.
- **Broadcast a mono signal against a stereo one in `Mul` and `Mix`.**
  Doing so would silently turn a wiring mistake into a stereo signal.
  Converting explicitly with `Pan` keeps the intent visible; broadcasting
  can be added later if a template needs it.
