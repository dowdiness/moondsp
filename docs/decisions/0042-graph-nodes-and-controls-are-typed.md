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
  this: it declares each binding where it writes the parameter
  (`g.param('attackMs')`), and its decoder emits nodes and bindings together.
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
   once next to `param_domain`. A node whose value is driven by an input has
   no parameter for it: an oscillator played from a frequency input has no
   `FrequencyHz`. Most bindings never name a `GraphParam`, because they are
   declared where the parameter is written (Decision 2). The name is needed
   only to bind by position, which is what an external DSL does with a raw
   `Array[DspNode]`. There, `param_domain(node, param) -> ParamDomain?` is
   the one check of the name.

2. **A template declares its controls where it builds its graph, and the
   two are one value.**
   - The authoring builder lets a graph bind a key to a parameter where the
     parameter is written, with its unit and scale. A binding refers to its
     node the same way an input does. Once ADR-0043 gives nodes one
     identity, that reference is an id, so merges rewrite neither inputs nor
     bindings. The browser's JSON decoder already builds nodes and bindings
     together this way.
   - Analyzing a graph together with its bindings yields one
     `BoundTemplate[K]`: the `AnalyzedGraph` and the `ControlBindingMap[K]`
     built against it. A table can no longer be paired with a different
     template. `set_template`, the voice pool constructor, mounts, hot-swaps
     and topology edits take a `BoundTemplate` instead of a template and a
     separate `ControlBindingBuilder`.
   - Bindings cross into the runtime as their own value, built against the
     analyzed graph. The analyzed graph carries no names and no binding;
     ADR-0043 decides what the authoring exchange type is.
   - In-repo templates (player instruments, CLAP) declare their bindings
     this way. `NoteTemplate`'s `pitch_node`, and every `node_index` in
     their bindings, go away.
   - Binding by position, `bind(key, node_index, param)`, stays for a raw
     `Array[DspNode]` that an external DSL hands over.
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
   - Inputs stay references in the authoring data; ADR-0043 makes them
     node ids. Compile still checks them and the parameter values. That
     check is essential, since the data is authored.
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

6. **Owners hold a `BoundTemplate`; hosts address controls by key.**
   - Every owner of a running template holds the `BoundTemplate` it runs
     (Decision 2): a bound graph, a hot-swap wrapper, a topology controller,
     or a voice pool. Its table maps each key to parameter targets, each with
     its unit and scale, and to gate targets.
   - `ParamTarget` and `GateTarget` become entries of that table, internal
     to it. The only check of a node and a parameter happens when the
     `BoundTemplate` is built.
   - A template change is a new `BoundTemplate`, so graph and table change
     together:
     - A hot-swap queues a `BoundTemplate`, and during a crossfade each
       graph uses its own table.
     - A topology edit yields a new `BoundTemplate`, whose bindings are
       remapped through the edit's index map.
     - A change whose `BoundTemplate` cannot be built is rejected before
       anything changes, as `set_template` already is.
     - There is nothing to issue or release, no generation to compare, and
       no `StaleTarget`.
   - Whether the bound graph, the hot-swap wrapper and the topology
     controller remain three owners is decided in step 5, from the code. They
     would differ only in whether a template change crossfades.
   - Hosts address controls by key. For scores and voices the key is a
     `Control`, a closed enum, so there is nothing to check. For the browser
     the key is a per-mount binding id from JavaScript; its range check, the
     existing `InvalidBindingIndex`, is the boundary check for untrusted
     input.
   - A key that the current template does not bind changes nothing. That is
     the instrument contract documented in
     [`mini-graph-authoring-boundary.md`](../mini-graph-authoring-boundary.md),
     not a rejected value. Editor bridges report unknown keys before playback.
   - Score values are projected into their domain (`write`). Host values are
     rejected when outside it, and applying them returns
     `GraphControlError?`, whose one case is a value outside its domain.
   - Removed, with no replacement:
     - `GraphControl` and every index-addressed control: `set_param(node,
       slot)`, `apply_control(s)`, `validate_controls`,
       `gate_on`/`gate_off(node)` and their `_bool` twins, on `Dsp`,
       `StereoDsp` and both hot-swap wrappers.
     - `apply_controls_to_all` and `GraphControllable`.
     - `ControlBindingMap::resolve_controls`.
     - `BoundVoicePool::note_on_graph_controls`.
     - The unbound `VoicePool::note_on` and `Dsp::start_note`, which no
       production code calls.
     - The public `AnalyzedGraph::param_target`.
   - `apply_controls_to_voices` becomes a voice-pool method that addresses
     that pool's voices by key, which is what the scheduler's retune needs.
   - The browser's `BoundDsp` becomes a bound graph over this table, and
     `GraphControlTarget` is removed. The browser's Wasm exports, which take
     an id and a value, are unchanged.

7. **A voice gates resolved targets, and CLAP is an ordinary bound
   instrument.**
   - A voice pool takes its envelopes' gate targets from its table when it
     sets the template, so gating a voice cannot fail.
   - `adsr_authoring_indices`, `gate_adsrs_at_bool` and its abort are
     removed.
   - Each voice mutator returns one `E?`, in place of a `_bool` / `_result`
     pair.
   - CLAP binds its four note controls as keys, and starts notes through
     `BoundVoicePool::note_on`. After Decision 9, that path allocates nothing
     per onset. `note_on_params4_id`, `VoiceParamTarget` and
     `param_target` on the pool are removed.

8. **Internal packages share types; only facades copy them.** Staging uses
   runtime's control error directly. Facade copies remain where ADR-0015
   requires them, and shrink as the error types do.

9. **A note-on allocates nothing per onset.** Each voice slot gets its
   followers when the template is set, sized by the number of bound keys.
   Onset values are read through `ControlValue` without boxing.

## Plan

Each step below is one PR, stacked after #345. Every step leaves the tree
building and the suite passing. The order matters in three places:

- Step 1 introduces named parameters and declared bindings together. Doing
  them separately would migrate every in-repo binding to `GraphParam` and
  then rewrite the same call sites as declarations.
- Step 2 moves the render loops onto `CompiledNode` while the authoring
  `DspNode` is still flat. This way, the process, feedback and reset code is
  rewritten once.
- Step 3 then retypes `DspNode`, which only compile, optimization,
  validation, topology edits and `replay` still read.

| Step | Change | Depends on | Evidence required |
|---|---|---|---|
| 1 | `GraphParam` replaces `GraphParamSlot`. The authoring builder declares bindings with the nodes, referring to them as inputs do. Analysis with bindings yields a `BoundTemplate`, which `set_template`, the voice pool constructor and mounts take. Player instruments and CLAP declare their bindings, which removes `pitch_node` and in-repo `node_index` bindings. The browser decoder and the documented parameter table are updated. `DspNode` storage is unchanged. | #345 | Full suite on all three targets, all six boundary checks, browser smoke, Player PCM fingerprint, CLAP smoke |
| 2 | `CompiledNode`, built from the flat `DspNode` at compile, merges `nodes`, `default_nodes` and `runtimes`. The runtime stops reading `DspNode`, and the debug validation mode is removed. | #345 | Graph benchmarks against the base (feedback, stereo, voices), graph PCM fingerprint, CLAP allocation audit |
| 3 | `DspNode` becomes a typed variant per kind. Optimizer, validation, compile diagnostics, topology edits and `replay` are rewritten over it, and the slot accessors are removed. | 2 | Graph PCM fingerprint; compile and topology-edit benchmarks against the base |
| 4 | Batches are checked, then applied; `ControlScratch` is removed. | 2 | Batch atomicity and gate-order tests already in the suite, browser smoke, CLAP allocation audit |
| 5 | Every owner holds a `BoundTemplate`: bound graph (`BoundDsp` generalized), hot-swap and topology controller as well as the voice pool. Hosts address by key; `GraphControlError?` has one case; the removals listed in Decision 6; staging's error copy removed; the technical reference and `docs/mini-graph-authoring-boundary.md` (which documents `resolve_controls`) updated. | 1, 4 | Browser ABI check, browser smoke, hot-swap and topology tests, CLAP smoke and allocation audit |
| 6 | Voices take gate targets from their table; voice mutators return `E?`; CLAP becomes a bound instrument, and `note_on_params4_id` and `VoiceParamTarget` are removed. | 5, 7 | CLAP allocation audit (zero, as now) and smoke, voice tests |
| 7 | Per-slot followers, and onset values without boxing. | #345 | Player allocation audits against the base; PCM unchanged |

Steps 2 and 7 depend on nothing after #345, and step 7 must land before
step 6. Steps 3 and 4 depend only on step 2. ADR-0043 sets the order in
which these steps and its own land.

## Consequences

- Every remaining check sits where data enters:
  - Mini source.
  - The authored graph, at compile.
  - A template's bindings, when its table is built: at `set_template`, a
    hot-swap, a topology edit or a mount.
  - A browser binding id against its mount's table.
  - A host value against its domain.

  Block processing, score writes and gating check nothing. Applying a host
  control checks only its value's domain.
- Templates declare their controls where they build their graph. Repository
  code names no node position, outside the tests of external-DSL lowering.
- Every step is a breaking API change. No deprecated aliases or shims are
  kept: each step migrates every caller in the repository.
- Step 2 is expected to recover #345's feedback-loop cost, because
  parameters and state then share one object. This is an inference until
  that step's benchmark shows it.

## Out of scope

- **Node identity, authored units, and mono and stereo node kinds.** These
  change public authoring contracts: ADR-0010's exchange type, the browser
  wire, and the node vocabulary. [ADR-0043](0043-one-node-identity-and-authored-units.md)
  decides them, and sets the order in which both ADRs' steps land, so that
  nothing is rewritten twice.
- **Domains at each layer.** Score controls (`Control::least`/`greatest`, in
  score units) and graph parameters (`ParamDomain`, in parameter units)
  differ in units and in what they can know; the cutoff limit depends on
  the sample rate. Each stays where it is.
- **DSP primitives.** `@dsp` primitives such as `Adsr::set_parameters` keep
  normalizing their own inputs. They are public and used outside graphs.
- **Facade copies required by ADR-0015.**
- **Separate `Dsp` and `StereoDsp`.** The output shape is essential: one
  buffer or two. After step 5, the methods both types share are thin
  forwards to the shared core, and there are fewer of them. A generic type
  over the shape would remove only those forwards.

## Alternatives considered

- **Keep the flat `DspNode` and add only named parameters.** This removes
  the magic slots, but keeps the per-kind field mapping, the `-1` inputs, and
  the split compiled arrays. Step 1 takes the named parameters as part of
  this ADR, not as its end state.
- **Make `DspNode` a public enum with public variants.** External editors
  could match on nodes directly. But under ADR-0015 the facade would have to
  own a full copy of every variant, and only `replay` in this repository
  reads nodes generically. Opaque nodes keep one definition.
- **Typed node references from the authoring builder.** A reference that
  holds an index breaks when `GraphBuilder` merges arrays and shifts
  indices. Declared bindings are remapped together with the nodes, so they
  need no reference at all.
- **Names carried by the analyzed graph.** A name would have to cross
  ADR-0010's boundary, either as a field on every `DspNode` or as a second
  input to `analyze`. The binding table already crosses as its own value.
- **Targets issued by an owner, re-resolved on template change and released
  by hosts.** Owners would track every target, hosts would need a release
  call, and a forgotten target would block a template change. Applying a
  target would still check that it came from the same owner. Declaring
  targets with the template, as `BoundDsp` and `ControlBindingBuilder`
  already do, needs none of this.
- **Map hot-swap targets through the index map on every apply.** It
  reports a lost node on every apply, after the swap, instead of once,
  before it.
- **Kind dispatch in the feedback loop, with an abort on a mismatched
  runtime.** Rejected in #345: it brings back the invariant step 2 removes
  from the types.
