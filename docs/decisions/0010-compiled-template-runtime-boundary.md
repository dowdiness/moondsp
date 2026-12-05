# ADR-0010: AnalyzedGraph as the runtime exchange boundary

- **Status:** Accepted; amended by #349. `GraphDocument` (named nodes)
  replaced `Array[DspNode]` as the authoring exchange type (steps 3 and 16),
  and `AnalyzedGraph::analyze(GraphDocument)` is the one crossing.
  `StereoDsp` merged into `Dsp` (step 10), compiles raise instead of
  returning `Self?`, and no boundary exception remains. The Context and the
  signature migration tables and the Consequences record the v0.3.1 change; the Decision,
  boundary and enforcement sections below describe the current rule.
- **Date:** 2026-05-17
- **Source:** [Graph boundary type design](../superpowers/specs/archive/2026-05-17-graph-boundary-type-design.md)
- **Related:** ADR-0001 (layered package architecture), ADR-0003 (AnalyzedGraph as topology artifact)
- **Naming update:** 2026-09-20 — this document uses the `AnalyzedGraph`,
  `Dsp` and `GraphDocument` names. Checked executable programs remain
  internal.

## Context

By v0.3.1, `Array[DspNode]` is the public exchange type across 14
entries in `graph/pkg.generated.mbti` and 4 more in
`voice/pkg.generated.mbti`. `AnalyzedGraph` (ADR-0003) exists as a
side-door artifact via `Dsp::compile_template(AnalyzedGraph, ctx)`,
but the front door `Dsp::compile(Array, ctx)` makes the side
door optional. Three consequences:

1. `optimize_graph` runs multiple times per template — wasted work,
   with no type-level way to share the result.
2. ADR-0003's principle — "topology questions go to a topology
   artifact, runtime questions go to `Dsp`" — is not enforced.
3. Future capabilities (incremental computation via `dowdiness/incr`,
   Phase 7+ structural editing) need a stable runtime-side type.

## Decision

`GraphDocument` is the **authoring** exchange type. `AnalyzedGraph` is the
**runtime** exchange type. New public functions take whichever side they
belong on; they do not take both.

Stated tighter: **runtime types do not accept a `GraphDocument`. Only
authoring owner types and `AnalyzedGraph::analyze` do.**

The boundary is crossed by exactly one canonical operation:
`AnalyzedGraph::analyze(GraphDocument) -> AnalyzedGraph`.

### Signature migration at v0.3.1 (graph/, historical)

| Current signature | New signature |
|---|---|
| `Dsp::compile(Array[DspNode], DspContext) -> Self?` | `Dsp::compile(AnalyzedGraph, DspContext) -> Self?` |
| `StereoDsp::compile(Array[DspNode], DspContext) -> Self?` | `StereoDsp::compile(AnalyzedGraph, DspContext) -> Self?` |
| `Dsp::compile_template(AnalyzedGraph, DspContext) -> Self?` | **removed** (collapses into `compile`) |
| `StereoDsp::compile_template(AnalyzedGraph, DspContext) -> Self?` | **removed** |
| `optimize_graph(Array[DspNode]) -> (Array[DspNode], FixedArray[Int])` | **package-private** |

### Signature migration at v0.3.1 (voice/, historical)

| Current signature | New signature |
|---|---|
| `VoicePool::new(Array[DspNode], DspContext, max_voices?) -> Self?` | `VoicePool::new(AnalyzedGraph, DspContext, max_voices?) -> Result[Self, VoicePoolError]` |
| `VoicePool::set_template(Self, Array[DspNode]) -> Bool` | `VoicePool::set_template(Self, AnalyzedGraph) -> Result[Unit, VoicePoolError]` |
| `BoundVoicePool::new(Array[DspNode], DspContext, ControlBindingBuilder, max_voices?) -> Result[Self, BoundVoicePoolError]` | `BoundVoicePool::new(AnalyzedGraph, DspContext, ControlBindingBuilder, max_voices?) -> Result[Self, BoundVoicePoolError]` |
| `BoundVoicePool::set_template(Self, Array[DspNode], ControlBindingBuilder) -> Result[Unit, BoundVoicePoolError]` | `BoundVoicePool::set_template(Self, AnalyzedGraph, ControlBindingBuilder) -> Result[Unit, BoundVoicePoolError]` |

### Public additions at v0.3.1 (historical)

- `AnalyzedGraph::adsr_authoring_indices(Self) -> FixedArray[Int]`
  — runtime gating for voice/. Returns **authoring** indices of ADSR
  nodes that survived optimization, in authoring order — never runtime
  indices. (Authoring-vs-runtime matters: `Dsp::gate_on/gate_off`
  take authoring indices and map through `index_map` internally;
  returning runtime indices would double-map and target wrong nodes.)
- `GraphBuilder::analyze(Self) -> AnalyzedGraph` — sugar.
- `VoicePoolError { InvalidMaxVoices, OrphanAdsr, CompileRejected }` —
  mirrors `BoundVoicePoolError` minus `Binding(...)`.

## Authoring APIs

These take or return a `GraphDocument`:

- `AnalyzedGraph::analyze` (the one crossing)
- `GraphDocument::of`, `::edit`, `::entries`, `::node` and the other
  document accessors
- `GraphBuilder::document`
- `replay(GraphDocument, root~)`, a round-trip over the authored document
- `DspTopologyController::from_document`: a composite that owns its current
  document and analyzes every edited one itself

No public function takes an `Array[DspNode]`, and there are no boundary
exceptions.

## Consequences

**Positive** (at v0.3.1)

- `optimize_graph` runs exactly once per template, statically enforced.
- ADR-0003's principle enforced at the type level.
- `voice/` no longer holds `Array[DspNode]` in its public surface (or
  internal storage — `Array[DspNode]` snapshots become
  `FixedArray[Int]` ADSR index snapshots).
- VoicePool's silent Option/Bool returns become named-error Results,
  reaching parity with BoundVoicePool.
- Future incr-driven incremental pipeline has a clear stage type.

**Negative** (at v0.3.1; no boundary exception remains, `VoicePool`'s
constructor raises and its controls return named errors, and `AnalyzedGraph`
derives `Eq`)

- Breaking change across ~530–800 lines (graph + voice + tests).
- Boundary exceptions remain — principled but not absolute.
- Eq derivation for AnalyzedGraph deferred (NaN policy needs
  separate design).

**Follow-ups recorded at v0.3.1 (historical; the compile migration and the `StereoDsp` merge are done)**

- `AnalyzedGraph` / `DspNode` `Eq` with NaN policy. Land when incr
  Phase 6+ needs Salsa-style early cutoff.
- `Dsp::compile` Result migration (`Self?` → `Result[Self,
  GraphCompileError]`). Blocks splitting
  `VoicePoolError::CompileRejected` into finer variants.
- `AnalyzedGraph::is_node_live` / `node_at` / `length` public
  promotion. Reserved for the Phase 7+ structural editor; promote when
  a concrete consumer drives the shape (e.g., `live_indices() -> Iter[Int]`
  for highlighting eliminated nodes in the editor UI).
- `derive(Debug)` cascade for `DspNode` / `Waveform` / `BiquadMode`.
  Not needed by current consumers; add when the first consumer arrives.

See the source spec's §What's Deferred for the canonical list and the
deferral rationale per item.

## Test enforcement

`scripts/check-public-boundary.sh` audits the public `.mbti` files of
`graph`, `voice` and the root facade and fails on any `Array[DspNode]`
entry.
