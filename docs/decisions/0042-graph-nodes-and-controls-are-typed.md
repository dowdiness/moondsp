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

2. **A `DspNode` holds its kind's fields and nothing else.**
   - `DspNode` stays opaque and keeps its typed constructors. Inside, it is
     one variant per kind with named fields.
   - An optional input is an `Option`, not `-1`; for example, a gain's
     envelope input.
   - Readers use `kind()`, `inputs()` and `param(GraphParam) -> Double?`.
     The public `value0`–`value4`, `input0`/`input1` and slot accessors are
     removed.
   - Indices stay in the authoring data, because `Array[DspNode]` is
     index-based by ADR-0010. Compile still checks them and the parameter
     values. That check is essential, since the data is authored.
   - Authoring equality keeps ADR-0014's NaN policy.

3. **A compiled node is one value.**
   - `CompiledGraph` keeps one `CompiledNode` per node: its kind's
     parameters as mutable fields, its state, and its input buffer indices.
     It replaces `nodes`, `default_nodes` and `runtimes`.
   - Reset restores parameters from the template's immutable `DspNode`.
   - `clone_node`, `restore_node_runtime_params`, and the unstated rule that
     two arrays agree, all go away.

4. **A control batch is checked, then applied.**
   - Every value is checked first, then parameters are set, then gates are
     applied in order. A rejected batch changes nothing, and nothing is
     copied to make that so.
   - Applying gates in order matches today's folding into `PreparedGate`.
     `Adsr::gate_on` restarts from level 0, so on, off is a release from 0,
     and off, on is a fresh attack (`dsp/env.mbt`). `ControlScratch` and
     `PreparedGate` are removed.

5. **Hosts resolve control targets once.**
   - `AnalyzedGraph::param_target(node, param)` and
     `AnalyzedGraph::gate_target(node)` are the only places where an
     authoring index and a parameter name are checked.
   - `GraphControl` holds a resolved target: setting a `ParamTarget` to a
     value, or opening or closing a `GateTarget`.
   - Hosts apply controls with `Dsp::apply_controls(...) ->
     GraphControlError?`. It rejects only a value outside its domain, or a
     target from a different template. A target records the template it was
     resolved against, which replaces the voice pool's template-generation
     check. `Dsp::write` stays the projecting path for score values.
   - These are removed: `set_param(node, slot)`, `apply_control`,
     `validate_controls`, `gate_on`/`gate_off(node)`, their `_bool` twins,
     and `apply_controls_to_all`.
   - `GraphControllable` takes resolved controls. The browser's `BoundDsp`
     and `GraphControlTarget` become this mechanism; the browser's
     id-and-value Wasm exports are unchanged.
   - A hot-swap or topology wrapper holds graphs of different templates over
     time, so it owns re-resolution. Its targets name authoring identity: a
     node and a parameter, checked once against the wrapper's current
     template. On each apply, the wrapper maps the target into every graph it
     holds through that graph's index map, including both graphs during a
     crossfade. If an incoming template lacks the node, that apply reports
     `StaleTarget`. This check is essential, because the template changed
     under a handle the host still holds. `DspHotSwap::set_param` and
     `apply_control` are removed with the other index-addressed calls.

6. **A voice gates resolved targets.**
   - A voice pool resolves its template's `GateTarget`s when it sets the
     template, so gating a voice cannot fail.
   - `adsr_authoring_indices`, `gate_adsrs_at_bool` and its abort are
     removed.
   - Each voice mutator returns one `E?`, in place of a `_bool` / `_result`
     pair.

7. **Internal packages share types; only facades copy them.** Staging uses
   runtime's control error directly. Facade copies remain where ADR-0015
   requires them, and shrink as the error types do.

8. **A note-on allocates nothing per onset.** Each voice slot gets its
   followers when the template is set, sized by the number of bound keys.
   Onset values are read through `ControlValue` without boxing.

## Plan

Each step below is one PR, stacked after #345. Every step leaves the tree
building and the suite passing. The order matters in two places:

- Step 2 moves the render loops onto `CompiledNode` while the authoring
  `DspNode` is still flat. This way, the process, feedback and reset code is
  rewritten once.
- Step 3 then retypes `DspNode`, which only compile, optimization,
  validation, topology edits and `replay` still read.

| Step | Change | Depends on | Evidence required |
|---|---|---|---|
| 1 | `GraphParam` replaces `GraphParamSlot` everywhere: model, facade, bindings, the browser decoder, CLAP, player instruments, tests and the documented parameter table. `DspNode` storage is unchanged. | #345 | Full suite on all three targets, all six boundary checks, browser smoke |
| 2 | `CompiledNode`, built from the flat `DspNode` at compile, merges `nodes`, `default_nodes` and `runtimes`. The runtime stops reading `DspNode`. | 1 | Graph benchmarks against the base (feedback, stereo, voices), graph PCM fingerprint, CLAP allocation audit |
| 3 | `DspNode` becomes a typed variant per kind. Optimizer, validation, compile diagnostics, topology edits, `replay` and debug are rewritten over it, and the slot accessors are removed. | 2 | Graph PCM fingerprint; compile and topology-edit benchmarks against the base |
| 4 | Batches are checked, then applied; `ControlScratch` is removed. | 2 | Batch atomicity and gate-order tests already in the suite, browser smoke, CLAP allocation audit |
| 5 | Resolved host targets: `GraphControl` over `ParamTarget`/`GateTarget`; a smaller `GraphControlError` returned as `E?`; the template check on targets; hot-swap and topology wrappers re-resolving by authoring identity; `BoundDsp` unified with this; staging's error copy removed; the technical reference updated. | 1, 4 | Browser ABI check, browser smoke, hot-swap and topology tests, CLAP smoke and allocation audit |
| 6 | Voices gate resolved targets; voice mutators return `E?`; CLAP moves to them. | 5 | CLAP allocation audit and smoke, voice tests |
| 7 | Per-slot followers, and onset values without boxing. | #345 | Player allocation audits against the base; PCM unchanged |

Step 7 is independent of the others and can land at any point. Steps 3 and
4 both depend only on step 2, so either can go first.

## Consequences

- Every remaining check sits where data enters:
  - Mini source and binding structure.
  - The authored graph, at compile.
  - Target resolution against a template.
  - A host value against its domain.
  - A target's template.

  Block processing and score writes check nothing. Applying a host control
  checks only its value's domain and its target's template.
- Callers name parameters. A binding reads
  `bind(key=Release, node_index=1, param=ReleaseMs, unit=SecondsToMs)`.
- Every step is a breaking API change. No deprecated aliases or shims are
  kept: each step migrates every caller in the repository.
- Step 2 is expected to recover #345's feedback-loop cost, because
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

## Alternatives considered

- **Keep the flat `DspNode` and add only named parameters.** This removes
  the magic slots, but keeps the per-kind field mapping, the `-1` inputs, and
  the split compiled arrays. Step 1 is this alternative, taken as the first
  step rather than the end state.
- **Make `DspNode` a public enum with public variants.** External editors
  could match on nodes directly. But under ADR-0015 the facade would have to
  own a full copy of every variant, and only `replay` in this repository
  reads nodes generically. Opaque nodes with `param` and `inputs` keep one
  definition.
- **Kind dispatch in the feedback loop, with an abort on a mismatched
  runtime.** Rejected in #345: it brings back the invariant step 2 removes
  from the types.
