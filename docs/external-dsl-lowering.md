# External DSL lowering contract

This guide defines the public boundary for editors, text DSLs, or graph DSLs
that generate MoonDsp graphs. It complements ADR-0010 (the
`AnalyzedGraph` runtime boundary), ADR-0014 (authoring equality and typed
compile diagnostics), the Mini/graph bridge contract in
`docs/mini-graph-authoring-boundary.md`, and the editor preview handoff in
`docs/editor-audio-preview-handoff.md`.

## Intended flow

```text
validated authoring graph
  -> GraphDocument::of (named nodes)
  -> AnalyzedGraph::analyze
  -> BoundTemplate::of (control bindings)
  -> Dsp::compile / StereoDsp::compile
  -> compile, hot-swap, or voice-pool replacement on the control side
```

Parser, projection, semantic lowering, `GraphDocument::of`,
`AnalyzedGraph::analyze`, binding validation, and compile are
editor/control-thread work. They are not audio-hot path work. The audio thread
should only process already compiled graphs and apply block-boundary controls
or swaps.

## What the external DSL owns

An external DSL owns source-level facts that MoonDsp cannot reconstruct from a
graph:

- source ranges and diagnostics for parser/projection errors;
- the name of every node, stable across edits;
- control keys and their target node names plus `GraphParam`s;
- last-good source/lowering state if the current edit is invalid.

Reject syntax errors, unresolved names, type errors, ambiguous names, and other
source-language failures before building a `GraphDocument`. Do not encode
those failures as sentinel graph nodes just to hand them to MoonDsp.

## `GraphDocument` contract

A `GraphDocument` is the authoring graph snapshot. `GraphDocument::of` takes
`(name, DspNode)` entries in authoring order and checks:

- every name is a valid id (`[A-Za-z0-9_.:-]`, non-empty) and names one entry
  (`InvalidNodeId`, `DuplicateNodeId`);
- every input a node names is an entry of the document (`MissingNodeId`).
  An input may name a later entry; that is a feedback edge.

The entries do not have to be topologically sorted; MoonDsp sorts the reachable
graph during compile. Beyond that:

- Emit exactly one `Output`.
- Numeric parameters should satisfy the domains in
  `docs/technical-reference.md`. If they do not, `Dsp::compile` raises a
  typed `GraphCompileError` naming the node.
- Dead nodes may exist in the document. They remain visible to
  `AnalyzedGraph` equality, but optimization can eliminate them. Do not bind
  controls or voice gates to nodes that the analyzed template eliminates.
- Runtime controls, bindings, topology edits and compile diagnostics address
  nodes by name. `GraphDocument::edit` applies topology edits by name; a name
  an edit removes is retired and never names a new node.

## What `AnalyzedGraph::analyze` does

`AnalyzedGraph::analyze(GraphDocument)` is the single canonical crossing
from authoring data to the runtime template artifact. It snapshots the
document and runs graph optimization/liveness analysis once.

`analyze` is infallible and does not take a `DspContext`. It is not a
numeric-domain validator. Use `Dsp::compile` for MoonDsp graph rejection
after analysis.

## Compile and last-good behavior

Compile a `BoundTemplate` with `Dsp::compile(template, context)` or
`StereoDsp::compile(template, context)`; both raise a `GraphCompileError`
that explains the rejection.

On a `GraphCompileError`, keep the last-good runtime graph/template alive,
show the diagnostic through the external DSL's source mapping by node name,
and do not queue a hot-swap or replace a voice-pool template.

## Control bindings

A lowering layer keeps, for every control, its external key, target node name
and `GraphParam` (or the envelope whose gate it drives). After
`AnalyzedGraph::analyze`, call `BoundTemplate::of` with the same analyzed
template and the lowered `ControlBinding`s. It checks that each named node
exists, param compatibility (and that a gate names an `Adsr`),
post-optimization liveness, and duplicate keys, and raises a
`ControlBindingError` carrying the first failing binding's index otherwise.
Rebind whenever the template
changes; a `BoundTemplate` is proven only against the graph it was made with.
The graph compiled from it resolves each key once to a slot (`slot(key)`) and
writes slots: `write(slot, value)` and `set_all(batch)` with a staged
`ControlBatch`; `set(key, value)` resolves and writes in one call.

## Public example

```moonbit
let context = DspContext(sample_rate=SampleRate(48000.0), block_size=128)

// Produced by a validated external DSL.
let document = GraphDocument::of([
  ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
  ("amp", DspNode::gain("osc", 0.25)),
  ("out", DspNode::output("amp")),
])

let template = BoundTemplate::of(AnalyzedGraph::analyze(document), [
  ControlBinding::graph(key="freq", node="osc", param=GraphParam::Frequency),
  ControlBinding::graph(key="gain", node="amp", param=GraphParam::Amount),
])

let next_runtime = Dsp::compile(template, context) catch {
  error => {
    // Editor side: keep the previous runtime alive and map the node names in
    // `error` to source ranges.
    ignore(error)
    return
  }
}
// Control side: install `next_runtime` directly, queue it into a hot-swap,
// or pass the template/runtime pair into a voice-pool replacement flow.
ignore(next_runtime)
```

For an external semantic failure, stop earlier:

```text
source edit -> parse/project/lower -> Err(unresolved node name)
```

No `GraphDocument` is built in that case, so the current runtime template is
left untouched.
