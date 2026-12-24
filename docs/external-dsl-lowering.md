# External DSL lowering contract

This guide defines the public boundary for editors, text DSLs, or graph DSLs
that generate MoonDsp graphs. It complements ADR-0010 (the internal
`AnalyzedGraph` runtime boundary), ADR-0014 (authoring equality and typed
compile diagnostics), the Mini/graph bridge contract in
`docs/mini-graph-authoring-boundary.md`, and the editor preview handoff in
`docs/editor-audio-preview-handoff.md`.

## Intended flow

```text
validated authoring graph
  -> Patch(entries) (named nodes)
  -> Patch::with_controls(bindings)
  -> AudioPatch(patch, context)
  -> compile, LivePatch::swap, or VoicePool::set_patch on the control side
```

Parser, projection, semantic lowering, `Patch(...)`,
`Patch::with_controls`, and `AudioPatch(...)` compilation are
editor/control-thread work. They are not audio-hot path work. The audio thread
should only process already compiled graphs and apply block-boundary controls
or swaps.

## What the external DSL owns

An external DSL owns source-level facts that MoonDsp cannot reconstruct from a
graph:

- source ranges and diagnostics for parser/projection errors;
- the name of every node, stable across edits;
- control keys and their target node names plus `NodeParam`s;
- last-good source/lowering state if the current edit is invalid.

Reject syntax errors, unresolved names, type errors, ambiguous names, and other
source-language failures before building a `Patch`. Do not encode
those failures as sentinel graph nodes just to hand them to MoonDsp.

## `Patch` contract

A `Patch[K]` is the authoring patch snapshot (with internal analyzed/optimized
IR). `Patch(entries)` takes `(name, Node)` entries in authoring order and checks:

- every name is a valid id (`[A-Za-z0-9_.:-]`, non-empty) and names one entry
  (`InvalidNodeId`, `DuplicateNodeId`);
- every input a node names is an entry of the document
  (`UnknownInput(node, input)`). Entries may come in any order; a cycle of
  inputs is a feedback loop, and declaration order changes nothing.

The entries do not have to be topologically sorted; MoonDsp sorts the reachable
graph during compile. Beyond that:

- Emit exactly one `Output`.
- Numeric parameters should satisfy the domains in
  `docs/technical-reference.md`. Sample-rate-independent domains are checked by
  `Patch(...)` (`PatchError::InvalidParamValue`); sample-rate-dependent domains
  and topology rules are checked by `AudioPatch(...)` (`PatchCompileError`).
- Dead nodes may exist in the patch. They remain visible to authoring
  equality, but internal optimization can eliminate them. Do not bind
  controls or voice gates to nodes that optimization eliminates.
- Runtime controls, bindings, topology edits, and compile diagnostics address
  nodes by name. `Patch::edit` applies `PatchEdit` batches by name; a name
  an edit removes is retired and never names a new node.

## Internal analysis

`Patch(...)` runs internal graph optimization and liveness analysis once
(behind `graph/internal/`) without taking a `DspContext`. Use
`AudioPatch(patch, context)` for sample-rate-dependent and topology
compilation checks.

## Compile and last-good behavior

Compile a `Patch[K]` with `AudioPatch(patch, context)`; it raises a
`PatchCompileError` that explains the rejection.

On a `PatchCompileError`, keep the last-good runtime patch alive,
show the diagnostic through the external DSL's source mapping by node name,
and do not stage a `LivePatch::swap` or call `VoicePool::set_patch`.

## Control bindings

A lowering layer keeps, for every control, its external key, target node name,
and `NodeParam` (or the envelope whose gate it drives). Call
`patch.with_controls(bindings)` with the lowered `Binding`s. It checks that
each named node exists, param compatibility (and that a gate names an `Adsr` or a `Decay`),
post-optimization liveness, and duplicate bindings, raising `PatchError`
carrying the first failing binding's index otherwise.
Rebind whenever the patch changes; bindings are proven against the patch they
were validated on.
The `AudioPatch` compiled from it resolves each key once to a slot
(`control(key)`) and writes handles: `set_handle(handle, value)` and `apply(update)`
with a staged `ControlBatch`; `set(key, value)` resolves and writes in one
call.

## Public example

```moonbit
let context = DspContext(sample_rate=SampleRate(48000.0), block_size=128)

// Produced by a validated external DSL.
let patch = Patch([
  ("osc", Node::oscillator(Waveform::Sine, 440.0)),
  ("amp", Node::gain("osc", 0.25)),
  ("out", Node::output("amp")),
]).with_controls([
  Binding::param(key="freq", node="osc", param=NodeParam::Frequency),
  Binding::param(key="gain", node="amp", param=NodeParam::Gain),
])

let next_runtime = AudioPatch(patch, context) catch {
  error => {
    // Editor side: keep the previous runtime alive and map the node names in
    // `error` to source ranges.
    ignore(error)
    return
  }
}
// Control side: install `next_runtime` directly, stage `patch` into a
// `LivePatch::swap`, or pass `patch` into `VoicePool::set_patch`.
ignore(next_runtime)
```

For an external semantic failure, stop earlier:

```text
source edit -> parse/project/lower -> Err(unresolved node name)
```

No `Patch` is built in that case, so the current runtime patch is
left untouched.
