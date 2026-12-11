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
  `NodeParam`s, and declaration source ranges;
- source-language diagnostics before a `Patch` exists;
- the last-good source/lowering snapshot when the current edit is invalid.

MoonDsp owns runtime artifacts and validation at the patch boundary:

- `Patch(entries)` and `Patch::with_controls(bindings)` (with internal
  `AnalyzedGraph` analysis behind `graph/internal/`);
- `AudioPatch(patch, context)`, which raises `PatchCompileError` for MoonDsp
  compile rejection;
- keyed runtime-control validation against each patch's bindings;
- `LivePatch` (`swap` / `edit`) and `VoicePool::set_patch` block-boundary
  staging.

Parser work, projection, semantic lowering, `Patch` construction and
binding validation, `AudioPatch` compile, `LivePatch` setup, and voice-pool
patch replacement are editor/control-thread work. The audio callback only
processes already compiled runtimes and applies already prepared
block-boundary controls or swaps.

A `Ready` or last-good preview bundle should contain the authoring revision,
source maps, the validated `Patch[K]` snapshot, and the compiled runtime or
owning wrapper (`AudioPatch`, `LivePatch`, or `VoicePool`). The editor owns the metadata and source maps; MoonDsp runtime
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
- changing the output channel count (a hot swap refuses a graph with another
  count, and a topology controller keeps its own) or
  graph routing shape;
- changing graph-authored static defaults encoded in `Node` values;
- adding/removing a control declaration, changing a control key, or changing a
  declaration's target node name or `NodeParam`;
- rebuilding or replacing a prepared template selected by Mini or another
  external pattern/control layer.

Topology replacement flow:

```text
normalized authoring graph revision
  -> Patch(entries) (named nodes)
  -> rebuild Bindings from stable declarations
  -> patch.with_controls(bindings)
  -> AudioPatch(patch, context) / LivePatch::swap / LivePatch::edit / VoicePool::set_patch
  -> publish at the next block boundary
```

`LivePatch::swap` and `LivePatch::edit` carry the underlying `PatchError` or
`PatchCompileError` directly (`LivePatchError::Compile`,
`LivePatchEditError::InvalidPatch`, `LivePatchEditError::RecompileRejected`),
so editors can map every rejection back to authoring node names and control
declarations.

## Which edits are control updates only

Use the control path when the graph topology and control declarations are
unchanged and only runtime values change:

- `GraphOperation::SetParam`-style edits for an already declared parameter;
- `set_handle(handle, value)` / `apply(update)` addressing slots the current
  `Patch` resolves for keys it binds to live parameters or envelope
  gates, or `set(key, value)` for a one-off write;
- Mini/pattern `ControlMap` events addressed through the current `Patch`;
- scheduler live voice-control edits that target already-sounding voices.

Control update flow:

```text
stable control key
  -> slot resolved once against the current Patch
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
  before constructing a `Patch`.
- `Patch(...)` and `Patch::with_controls(...)` raise `PatchError` for invalid,
  duplicate, or missing node names, out-of-domain sample-rate-independent
  parameters, or invalid control bindings (carrying the offending binding's
  index or node name). Map them back to their source ranges or control
  declarations.
- `PatchCompileError` names the authoring node. Map the name to the narrowest
  known source range for the reported input slot or `NodeParam`. Global
  compile errors such as missing/multiple outputs should highlight the patch or
  terminal declaration region.
- A rejected control returns a field-less `ControlStatus`; the patch
  owner's `last_rejection()` (`PatchRejection`) reports the key, and for a
  value outside its domain the target's node name and param. Map it through
  the active preview revision's control declarations and source map and show
  it as a rejected parameter update, not as a topology failure.
- `LivePatch::edit` raises `LivePatchEditError`: `InvalidPatch(PatchError)`
  carries `PatchError::Edit(edit_index, reason)` (mapping to the submitted
  `PatchEdit` operation and node names) or a binding validation failure, and
  `RecompileRejected(PatchCompileError)` carries the source-mappable compile
  diagnostic directly.

## Staged preview example

A typical external UI edit should follow this shape:

1. User inserts a filter or clip node in Canopy.
2. Canopy updates its normalized graph, node names, and source-range maps.
3. On the control side, Canopy lowers the valid snapshot to a `Patch`,
   attaches bindings from stable control declarations (`with_controls`), and
   compiles it (`AudioPatch` / `LivePatch::swap`).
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
it builds a named `Patch`, stages an append-only topology
replacement through `LivePatch::swap`, applies a keyed parameter update
while the replacement is pending, and verifies that a failed
candidate's compile diagnostic names the authoring node while the last-good
runtime remains usable.
