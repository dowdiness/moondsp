# Editor audio preview handoff

This contract defines how an external authoring UI such as Canopy hands graph
preview work to MoonDsp without moving parser, lowering, template analysis, or
compile work onto the audio callback. It builds on the external DSL lowering
contract and the Mini/graph bridge contract rather than redefining either one.

## Ownership boundary

An editor or external graph DSL owns the authoring model:

- source text, CST/projection state, and source ranges;
- graph node names, stable across edits; MoonDsp addresses nodes by these
  names;
- control declarations: stable control keys, target node names, target
  `GraphParam`s, and declaration source ranges;
- source-language diagnostics before a `GraphDocument` exists;
- the last-good source/lowering snapshot when the current edit is invalid.

MoonDsp owns runtime artifacts and validation at the graph boundary:

- `AnalyzedGraph::analyze(GraphDocument)` as the single crossing from an
  authoring graph snapshot to a template artifact;
- `BoundTemplate::of(template, bindings)` validation against that template;
- `Dsp::compile` / `StereoDsp::compile`, which raise
  `GraphCompileError` for MoonDsp graph rejection;
- keyed runtime-control validation against each template's bindings;
- `DspHotSwap`, `StereoDspHotSwap`, topology controllers, and
  `BoundVoicePool::set_template` block-boundary staging.

Parser work, projection, semantic lowering, `AnalyzedGraph::analyze`,
binding validation, compile, hot-swap setup, and voice-pool template replacement
are editor/control-thread work. The audio callback only processes already
compiled runtimes and applies already prepared block-boundary controls or swaps.

A `Ready` or last-good preview bundle should contain the authoring revision,
source maps, the `GraphDocument` snapshot, the `AnalyzedGraph`, bindings
proven against that template, and the compiled runtime or owning wrapper
(`DspHotSwap`, stereo hot-swap, topology controller, or
`BoundVoicePool`). The editor owns the metadata and source maps; MoonDsp runtime
objects own their compiled graph state. Replace the bundle only after every
piece for the candidate revision validates.

## Preview state machine

The preview panel should expose the state of the current authoring revision, not
just whether audio is currently audible.

```text
Idle
  | enable preview or first graph edit
  v
Analyzing(authoring_revision)
  | valid lower + analyze + bindings + compile + stage
  v
Ready(runtime_revision)
  | topology/control-declaration/default edit
  v
Analyzing(next_authoring_revision)
  | failure and previous ready runtime exists
  v
UsingLastGoodTemplate(last_good_runtime_revision, diagnostics)
  | next successful topology analysis/compile/stage
  v
Ready(next_runtime_revision)

Analyzing(first_authoring_revision)
  | failure and no previous ready runtime exists
  v
Failed(diagnostics)
```

State meanings:

| State | Meaning | Audio behavior |
| --- | --- | --- |
| `Idle` | Preview is disabled or no graph has been requested. | No MoonDsp preview runtime is required. |
| `Analyzing` | The editor/control side is validating, lowering, analyzing, building bindings, compiling, or staging a candidate. | Keep the current runtime playing if one exists; never block the audio callback on this work. |
| `Ready` | A template, binding map, and runtime have been prepared and accepted for preview. | Process the active runtime; apply accepted controls at block boundaries. |
| `UsingLastGoodTemplate` | The latest edit failed, but a previous ready runtime/template remains usable. | Continue playing the last-good runtime/template and display diagnostics for the failed candidate. Do not queue a hot-swap or replace a voice-pool template from the failed candidate. |
| `Failed` | The latest edit failed and there is no last-good runtime/template for this preview session. | Show diagnostics; no preview audio is available until the next successful candidate. |

Parameter-only edit rejection does not require a topology state transition. A
bad control batch is reported as a control diagnostic while the existing
`Ready` or `UsingLastGoodTemplate` runtime remains unchanged. If the UI models a
combined transaction containing both a topology edit and live controls, reject
the whole transaction and keep the last-good runtime/template.

## Which edits require topology analysis

Use topology analysis and replacement when the authoring graph snapshot changes:

- adding, deleting, inserting, or rewiring DSP nodes;
- changing a node kind;
- changing the output channel count (mono `Dsp` vs stereo `StereoDsp`) or
  graph routing shape;
- changing graph-authored static defaults encoded in `DspNode` values;
- adding/removing a control declaration, changing a control key, or changing a
  declaration's target node name or `GraphParam`;
- rebuilding or replacing a prepared template selected by Mini or another
  external pattern/control layer.

Topology replacement flow:

```text
normalized authoring graph revision
  -> GraphDocument::of (named nodes)
  -> AnalyzedGraph::analyze
  -> rebuild ControlBindings from stable declarations
  -> BoundTemplate::of(template, bindings)
  -> Dsp::compile / StereoDsp::compile
  -> queue hot-swap, queue topology controller edit, or BoundVoicePool::set_template
  -> publish at the next block boundary
```

For editor diagnostics, prefer compiling the full candidate snapshot with
`Dsp::compile` before staging. Topology controller queue errors are still
useful for result-typed edit batches, but `GraphTopologyQueueError::RecompileRejected`
does not carry the same source-mappable detail as `GraphCompileError`.

## Which edits are control updates only

Use the control path when the graph topology and control declarations are
unchanged and only runtime values change:

- `GraphOperation::SetParam`-style edits for an already declared parameter;
- `write(slot, value)` / `set_all(batch)` addressing slots the current
  `BoundTemplate` resolves for keys it binds to live parameters or envelope
  gates, or `set(key, value)` for a one-off write;
- Mini/pattern `ControlMap` events addressed through the current
  `BoundTemplate`;
- scheduler live voice-control edits that target already-sounding voices.

Control update flow:

```text
stable control key
  -> slot resolved once against the current BoundTemplate
  -> staged control batch
  -> runtime validation / preflight
  -> transactional block-boundary apply
```

A valid control batch does not rebuild the template. An invalid batch rejects
transactionally: none of its controls are applied, no graph recompilation is
attempted, and the preview reports a control diagnostic. During an in-flight
hot-swap, controls must validate against both active and pending graphs; if
either graph rejects the batch, neither graph is mutated.

## Diagnostic mapping for Canopy

Canopy should keep source mapping data alongside each authoring revision:

- node name -> source ranges for the node, each input slot, and each
  parameter;
- stable control key -> declaration source range and target node name/param;
- edit-batch item -> source range for topology controller diagnostics.

Use those maps as follows:

- Parser, projection, name-resolution, and semantic-lowering errors are Canopy
  diagnostics. Report them directly from the source/projection layer and stop
  before constructing a `GraphDocument`.
- `GraphDocument::of` raises `GraphDocumentError` for an invalid, duplicate, or
  missing node name. Treat it as a lowering defect and map the name to its
  source range.
- `ControlBindingError` reports the offending binding's index in the
  bindings array, or a node name. Map the index to its control declaration,
  and node names to their source ranges.
- `GraphCompileError` names the authoring node. Map the name to the narrowest
  known source range for the reported input slot or `GraphParam`. Global
  compile errors such as missing/multiple outputs should highlight the graph or
  terminal declaration region.
- A rejected control returns a field-less `GraphControlError`; the graph
  owner's `last_rejection()` (`GraphRejection`) reports the key, and for a
  value outside its domain the target's node name and param. Map it through
  the active preview revision's control declarations and source map and show
  it as a rejected parameter
  update, not as a topology failure. A topology controller whose bindings no
  longer fit an edited document reports
  `GraphTopologyQueueError::InvalidBindings`; map its `ControlBindingError`
  like a binding diagnostic.
- `GraphTopologyQueueError::InvalidEdit(error)` carries a `GraphDocumentError`.
  `Topology(edit_index, reason)` maps first to the source range of the submitted
  edit operation, then to the node names carried by that operation; a missing,
  duplicate, invalid, or retired name maps to the source range of that name. If
  the queue reports `RecompileRejected`, reproduce the candidate snapshot
  through `Dsp::compile` for source-mappable details when the UI needs a
  precise diagnostic.

`AnalyzedGraph::analyze` itself is infallible and does not validate source
language semantics or numeric parameter domains. Diagnostics shown in the
`Analyzing` state therefore come from the editor's own analysis/lowering,
control-binding validation, compile diagnostics, runtime-control validation, or
queue/staging APIs.

## Staged preview example

A typical external UI edit should follow this shape:

1. User inserts a filter or clip node in Canopy.
2. Canopy updates its normalized graph, node names, and source-range maps.
3. On the control side, Canopy lowers the valid snapshot to a `GraphDocument`,
   analyzes it, rebuilds bindings from stable control declarations, and calls
   `Dsp::compile`.
4. If compile succeeds, Canopy queues a hot-swap or replaces the bound voice
   pool's prepared template. The audio callback observes the replacement only at
   the next block boundary.
5. If compile fails, Canopy enters `UsingLastGoodTemplate` when a previous
   runtime exists, or `Failed` when none exists, and maps diagnostics through
   the node-name/source-range tables.
6. If the user then turns a knob for an already declared gain/cutoff/frequency,
   Canopy addresses the declared control key and applies the control batch at
   a block boundary without rebuilding the graph.

The checked fixture in `editor_preview_handoff_test.mbt` exercises this pattern:
it builds a named `GraphDocument`, stages an append-only topology
replacement through `DspHotSwap::queue_swap`, applies a keyed parameter update
while the replacement is pending, and verifies that a failed
candidate's compile diagnostic names the authoring node while the last-good
runtime remains usable.
