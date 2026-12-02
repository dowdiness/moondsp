# ADR-0042: Graph nodes, parameters and controls are typed from authoring to render

- **Status:** Proposed 2026-12-02
- **Date:** 2026-12-02
- **Source:** the "parse, don't validate" series: PR #337 (one parameter
  domain, bound writes that cannot fail) and PR #345 (a compiled node holds
  its runtime state), and the design review that followed them
- **Refines:** [ADR-0010](0010-compiled-template-runtime-boundary.md)
  (`Array[DspNode]` stays the authoring exchange type; what a `DspNode`
  holds changes) and [ADR-0014](0014-dspnode-compiledtemplate-equality-and-compile-errors.md)
  (the NaN-stable authoring equality is kept)
- **Related:** [ADR-0015](0015-graph-internal-boundaries-and-maintainability.md)
  (facades own their public enums),
  [ADR-0038](0038-one-key-drives-several-targets.md) (binding targets)

## Context

After #337 and #345, a score value is parsed once into the parameter it sets,
and a compiled node cannot lack its state. The representation underneath
still has accidental complexity, and each validation that remains exists
because of it:

- **A node is a flat bag of slots.** `DspNode` stores every kind as
  `value0`–`value4`, `input0`/`input1` with `-1` for "absent",
  `delay_samples`, `seed`, `waveform` and `filter_mode`. What a slot means
  depends on the kind, so a parameter is addressed as
  `(node_index, GraphParamSlot::Value3)`, and `param_domain(node, slot)` has
  to work out at runtime that `Value3` is an envelope's release.
  - Callers write magic slots: the player's note instrument binds release as
    `graph(1, GraphParamSlot::Value3, Release, SecondsToMs)`
    (`player/sounds.mbt`), and the sampler binds `Value0`–`Value4`.
  - The browser wire already names parameters (`"attackMs"`, `"cutoff"`),
    and its decoder translates each name back to a slot.
  - The flat layout's stated reasons do not hold. `DspNode` is a heap
    object in a `FixedArray` either way, so the same size saves no boxing.
    Kind-independent writes are what `param_domain` now has to undo. No
    graph serializer exists to benefit from a uniform layout.
- **In-repo templates address nodes by position.** Even with named
  parameters, a binding would say `node_index=1`, and `NoteTemplate` carries
  `pitch_node`. Positions cannot become typed references inside the
  authoring builder: `GraphBuilder` merges node arrays and shifts every
  index by an offset (`graph/graph_builder.mbt`), so an index taken before a
  merge is wrong after it. The browser's `Graph()` builder already avoids
  this by naming parameters (`g.param('attackMs')`).
- **A debug mode revalidates compiled graphs.**
  `enable_debug_validation` re-checks input indices on every block and
  silences a node that fails. Compile has already proven those indices. No
  production code turns the mode on: it is reached only through the
  `GraphDebuggable` implementation and its re-export.
- **A compiled node is split across arrays.** `CompiledGraph` keeps `nodes`
  (mutable `DspNode` clones), `default_nodes` (more clones, for reset), and
  `runtimes` (state, from #345). Process loops read parameters from one
  array and state from another, and nothing in the types says that
  `nodes[i].kind()` and `runtimes[i]` agree. That split also caused #345's
  measured cost: the feedback loop loads both objects for every node and
  every sample.
- **A control batch stages a full copy of the graph.** `ControlScratch`
  clones every node and stages envelope gates, so that a batch rejected
  halfway changes nothing.
- **Hosts address controls by raw position.**
  - `GraphControl(node_index, slot, value)` is validated on every apply:
    index range, optimized-away node, slot, domain.
  - `Dsp` alone exposes `set_param`, `apply_control`, `apply_controls`,
    `validate_controls`, `gate_on`, `gate_on_bool`, `start_note` and
    `write`, plus `apply_controls_to_all`, `GraphControllable` and the
    browser's `BoundDsp`.
  - The browser's `BoundDsp` already does the right thing: it resolves a
    target once per mount.
  - `GraphControllable` has no user beyond its re-export in `moondsp.mbt`.
    `resolve_controls`, `note_on_graph_controls` and `apply_controls_to_all`
    are called only from tests, a benchmark and one voice helper.
  - `apply_controls_to_voices` applies one batch to voices of several pools.
    Its one production caller, the scheduler's retune, selects voices of
    a single instrument (`scheduler/affected_voice.mbt`).
- **Gates are revalidated per note.** A voice gates its envelopes through
  `gate_adsrs_at_bool(authoring_indices)`, which checks every index on every
  note and aborts if the check fails. Voices keep `_bool` and `_result`
  twins (`note_off_bool`, `set_voice_pan_bool`), because
  `Result[Unit, E]` allocates on `Ok` on native and wasm-gc (measured in
  #336), while `E?` for a payload-free error is an immediate value.
- **Internal packages mirror each other.** `graph/internal/staging` copies
  `graph/internal/runtime`'s `GraphControlError` variant by variant. The
  facade's own copies are required by ADR-0015, because a re-exported enum's
  constructors are unusable without importing its internal origin. The
  internal-to-internal copy has no such reason.
- **A note-on allocates per onset.** `BoundVoicePool::note_on` builds
  closures and a `VoiceFollower` per followed key, and reads values through
  `ControlValue::get() -> Double?`, which boxes on wasm-gc.

## Decision

1. **Parameters have names, not slots.** `GraphParam` replaces
   `GraphParamSlot`. It is a closed enum whose names say the unit, for
   example `AttackMs`, `CutoffHz`, `Q`, `Feedback`, `DelaySamples`, `Amount`
   and `Position`. Each node kind has a fixed set of these parameters, stated
   once next to `param_domain`. `param_domain(node, param) -> ParamDomain?`
   stays as the one check of a name that comes from host data. A node whose
   value is driven by an input has no parameter for it: an oscillator played
   from a frequency input has no `FrequencyHz`.

2. **A graph names the parameters it exposes; templates bind by name.**
   - The authoring builder lets a graph name a parameter where the parameter
     is written, as the browser's `Graph()` does. The name survives merges,
     which shift indices.
   - `AnalyzedGraph` carries those names, each naming one node's parameter,
     and resolves a name to a target once.
   - In-repo templates (player instruments, CLAP) bind keys to names.
     `NoteTemplate`'s `pitch_node`, and every `node_index` in their bindings,
     go away.
   - Addressing by position, `param_target(node, param)`, stays only for a
     raw `Array[DspNode]` that an external DSL hands over without names
     (ADR-0010).
   - Several targets per key stay as several bindings, each with its own
     scale (ADR-0038).

3. **A `DspNode` holds its kind's fields and nothing else.**
   - `DspNode` stays opaque and keeps its typed constructors. Inside, it is
     one variant per kind with named fields.
   - An optional input is an `Option`, not `-1`; for example, a gain's
     envelope input.
   - The public `value0`–`value4`, `input0`/`input1` and slot accessors are
     removed, and no generic reader replaces them. `replay`, the only code
     that reads a node generically, matches the variant inside the package.
     A public reader is added when a consumer needs one.
   - Indices stay in the authoring data, because `Array[DspNode]` is
     index-based by ADR-0010. Compile still checks them and the parameter
     values. That check is essential, since the data is authored.
   - Authoring equality keeps ADR-0014's NaN policy.

4. **A compiled node is one value, and nothing revalidates it.**
   - `CompiledGraph` keeps one `CompiledNode` per node: its kind's
     parameters as mutable fields, its state, and its input buffer indices.
     It replaces `nodes`, `default_nodes` and `runtimes`.
   - Reset restores parameters from the template's immutable `DspNode`.
   - `clone_node`, `restore_node_runtime_params`, and the unstated rule that
     two arrays agree, all go away.
   - The debug validation mode is removed: `GraphDebuggable`,
     `enable_debug_validation`, `disable_debug_validation`,
     `last_validation_errors`, `GraphValidationError`, and the debug process
     loop.

5. **A control batch is checked, then applied.**
   - Every value is checked first, then parameters are set, then gates are
     applied in order. A rejected batch changes nothing, and nothing is
     copied to make that so.
   - Applying gates in order matches today's folding into `PreparedGate`.
     `Adsr::gate_on` restarts from level 0, so on, off is a release from 0,
     and off, on is a fresh attack (`dsp/env.mbt`). `ControlScratch` and
     `PreparedGate` are removed.

6. **Whoever owns a template's lifetime issues its targets and re-resolves
   them.**
   - A `ParamTarget` or `GateTarget` comes from the object that holds the
     template: an analyzed graph, a hot-swap wrapper, a topology controller,
     or a voice pool. A name, or for unnamed graphs a node and a parameter,
     is checked once, when a target is issued.
   - `GraphControl` holds a target: setting a `ParamTarget` to a value, or
     opening or closing a `GateTarget`.
   - When the owner's template changes, the owner re-resolves every target
     it issued, before the change takes effect. For named parameters it
     resolves by name. After a topology edit it resolves through the edit's
     index map.
   - A change that would lose an issued target is rejected and names the
     target. The host releases targets it no longer needs.
   - Applying a target therefore never meets a missing node. The voice
     pool's template-generation check and `StaleTarget` go away.
   - Applying controls returns `GraphControlError?`, which says only that a
     value is outside its domain or that a target came from another owner.
     A target records its owner, because MoonBit's types cannot tie a value
     to one object. `Dsp::write` stays the projecting path for score values.
   - Removed, with no replacement:
     - `set_param(node, slot)`, `apply_control`, `validate_controls`, and
       `gate_on`/`gate_off(node)` with their `_bool` twins, on `Dsp`,
       `StereoDsp` and both hot-swap wrappers.
     - `apply_controls_to_all` and `GraphControllable`.
     - `ControlBindingMap::resolve_controls`.
     - `BoundVoicePool::note_on_graph_controls`.
   - `apply_controls_to_voices` becomes a voice-pool method over that pool's
     voices, which is what the scheduler's retune needs. `start_note` stays
     for hosts that start a note with controls, now over resolved targets.
   - The browser's `BoundDsp` and `GraphControlTarget` become this
     mechanism. The browser's Wasm exports, which take an id and a value,
     are unchanged.

7. **A voice gates resolved targets.**
   - A voice pool resolves its template's `GateTarget`s when it sets the
     template, so gating a voice cannot fail.
   - `adsr_authoring_indices`, `gate_adsrs_at_bool` and its abort are
     removed.
   - Each voice mutator returns one `E?`, in place of a `_bool` / `_result`
     pair.

8. **Internal packages share types; only facades copy them.** Staging uses
   runtime's control error directly. Facade copies remain where ADR-0015
   requires them, and shrink as the error types do.

9. **A note-on allocates nothing per onset.** Each voice slot gets its
   followers when the template is set, sized by the number of bound keys.
   Onset values are read through `ControlValue` without boxing.

## Plan

Each step below is one PR, stacked after #345. Every step leaves the tree
building and the suite passing. The order matters in two places:

- Step 3 moves the render loops onto `CompiledNode` while the authoring
  `DspNode` is still flat. This way, the process, feedback and reset code is
  rewritten once.
- Step 4 then retypes `DspNode`, which only compile, optimization,
  validation, topology edits and `replay` still read.

| Step | Change | Depends on | Evidence required |
|---|---|---|---|
| 1 | `GraphParam` replaces `GraphParamSlot` everywhere: model, facade, bindings, the browser decoder, CLAP, player instruments, tests and the documented parameter table. `DspNode` storage is unchanged. | #345 | Full suite on all three targets, all six boundary checks, browser smoke |
| 2 | Graphs name parameters in the authoring builder; `AnalyzedGraph` resolves names; player instruments and CLAP bind by name; `pitch_node` and in-repo `node_index` bindings are removed. | 1 | Full suite, Player PCM fingerprint, CLAP smoke |
| 3 | `CompiledNode`, built from the flat `DspNode` at compile, merges `nodes`, `default_nodes` and `runtimes`. The runtime stops reading `DspNode`, and the debug validation mode is removed. | 1 | Graph benchmarks against the base (feedback, stereo, voices), graph PCM fingerprint, CLAP allocation audit |
| 4 | `DspNode` becomes a typed variant per kind. Optimizer, validation, compile diagnostics, topology edits and `replay` are rewritten over it, and the slot accessors are removed. | 3 | Graph PCM fingerprint; compile and topology-edit benchmarks against the base |
| 5 | Batches are checked, then applied; `ControlScratch` is removed. | 3 | Batch atomicity and gate-order tests already in the suite, browser smoke, CLAP allocation audit |
| 6 | Owner-issued targets: `GraphControl` over `ParamTarget`/`GateTarget`; re-resolution on template change by the analyzed graph, hot-swap, topology controller and voice pool; a smaller `GraphControlError` returned as `E?`; the removals listed in Decision 6; `BoundDsp` unified with this; staging's error copy removed; the technical reference updated. | 2, 5 | Browser ABI check, browser smoke, hot-swap and topology tests, CLAP smoke and allocation audit |
| 7 | Voices gate resolved targets; voice mutators return `E?`; CLAP moves to them. | 6 | CLAP allocation audit and smoke, voice tests |
| 8 | Per-slot followers, and onset values without boxing. | #345 | Player allocation audits against the base; PCM unchanged |

Step 8 is independent of the others and can land at any point. Steps 2 and
3 both depend only on step 1, and steps 4 and 5 only on step 3, so each pair
can go in either order.

## Consequences

- Every remaining check sits where data enters:
  - Mini source and binding structure.
  - The authored graph, at compile.
  - Issuing a target, and re-resolving it when its owner's template changes.
  - A host value against its domain.
  - A target's owner.

  Block processing and score writes check nothing. Applying a host control
  checks only its value's domain and its target's owner.
- Templates name their parameters, and bindings name them back. The note
  instrument reads `bind(key=Release, param="release", unit=SecondsToMs)`;
  no node position appears in repository code outside external-DSL tests.
- Every step is a breaking API change. No deprecated aliases or shims are
  kept: each step migrates every caller in the repository.
- Step 3 is expected to recover #345's feedback-loop cost, because
  parameters and state then share one object. This is an inference until
  that step's benchmark shows it.

## Out of scope

- **Signal shape typing.** Whether an input is mono or stereo stays a
  compile check: an index-based `Array[DspNode]` cannot carry it in types.
- **Domains at each layer.** Score controls (`Control::least`/`greatest`, in
  score units) and graph parameters (`ParamDomain`, in parameter units)
  differ in units and in what they can know; the cutoff limit depends on
  the sample rate. Each stays where it is.
- **DSP primitives.** `@dsp` primitives such as `Adsr::set_parameters` keep
  normalizing their own inputs. They are public and used outside graphs.
- **Facade copies required by ADR-0015.**
- **Separate `Dsp` and `StereoDsp`.** The output shape is essential: one
  buffer or two. After step 6, the methods both types share are thin
  forwards to the shared core, and there are fewer of them. A generic type
  over the shape would remove only those forwards.

## Alternatives considered

- **Keep the flat `DspNode` and add only named parameters.** This removes
  the magic slots, but keeps the per-kind field mapping, the `-1` inputs, and
  the split compiled arrays. Step 1 is this alternative, taken as the first
  step rather than the end state.
- **Make `DspNode` a public enum with public variants.** External editors
  could match on nodes directly. But under ADR-0015 the facade would have to
  own a full copy of every variant, and only `replay` in this repository
  reads nodes generically. Opaque nodes keep one definition.
- **Typed node references from the authoring builder.** A reference that
  holds an index breaks when `GraphBuilder` merges arrays and shifts
  indices. A name survives the merge, so names were chosen.
- **Map hot-swap targets through the index map on every apply.** It
  reports a lost node on every apply, after the swap, instead of once,
  before it.
- **Kind dispatch in the feedback loop, with an abort on a mismatched
  runtime.** Rejected in #345: it brings back the invariant step 3 removes
  from the types.
