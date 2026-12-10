# ADR-0043: Patch-centered, human-readable public API

* **Status:** Accepted (Implemented in PRs #543, #544, #546, #547)

* **Date:** 2026-12-10

* **Related:** ADR-0010 (compiled template runtime boundary), ADR-0035 (note instruments are templates), ADR-0038 (one key drives several targets), ADR-0042 (Float DSP signals)

## Context

The `player` layer (`Score`, `Cue`, `Performance`, `Sounds`) and the `@moondsp/browser` package (`AudioPower`, `sound.play()`, `sound.update()`) already use musical, human-centered vocabulary. By contrast, the `graph`, `engine`, `voice`, and `dsp` layers still expose internal compiler and storage mechanics in their public names, creating four sources of friction:

1. **Fragmented graph types and ceremony:** `graph` and `engine` expose seven distinct graph types (`GraphDocument`, `AnalyzedGraph`, `BoundTemplate[K]`, `Dsp[K]`, `DspHotSwap[K]`, `DspTopologyController[K]`, and `MountedGraph[K]`). Even mounting a static graph with no controls requires chaining `GraphDocument::of` → `AnalyzedGraph::analyze` → `BoundTemplate::of(..., [])` → `engine.mount`.

2. **Vocabulary mismatch between MoonBit and TypeScript:** In `@moondsp/browser`, `Graph` denotes an immutable, reusable blueprint and `MountedGraph` is the running instance. In MoonBit, `GraphDocument` is the blueprint while `Dsp[K]` is the running instance—colliding conceptually with the `@dsp` primitive package.

3. **Mechanical naming and inconsistent conventions:** Names like `DspTopologyController`, `ControlTarget::Cell(least~, greatest~)`, and `Dsp::addressed_by` leak implementation metaphors. Control verbs diverge across types (`set` / `write` / `set_all` / `apply_voice_control` / `apply`), constructors mix `Type(...)`, `::of`, and `::new`, and hot-path updates return `Error?` where `None` means success.

4. **Discontinuity between builder and controls:** `GraphBuilder` cannot attach control bindings while building a signal graph, forcing callers back to manually string-wired `GraphDocument::of` declarations whenever runtime controls are needed.

## Decision

Redesign the public API across MoonBit and `@moondsp/browser` around **`Patch`** as the single shared mental model, while preserving zero-allocation audio-thread execution and the internal analysis boundary in `graph/internal/` (ADR-0010).

### 1. Consolidate the Patch family to three core types plus one live-editing type

* **`Patch[K]` (blueprint):** Consolidates `GraphDocument`, `AnalyzedGraph`, and `BoundTemplate[K]` into one reusable, immutable blueprint holding both node wiring and validated control bindings, with analyzed/optimized IR maintained internally. Uncontrolled patches have type `Patch[Unit]` and pass directly to `AudioPatch`, `PatchEngine::mount`, or `VoicePool`.

* **`AudioPatch[K]` (standalone runtime):** Replaces `Dsp[K]`. Owns compiled DSP state (oscillator phases, delay lines, buffers) and renders via `process(context)`.

* **`MountedPatch[K]` (engine-managed handle):** Replaces `MountedGraph[K]`. Created by `PatchEngine::mount(patch)` (formerly `GraphEngine`) and controlled via `play`, `pause`, `unmount`, `set`, and `apply`.

* **`LivePatch[K]` (advanced live editing & crossfading):** Consolidates `DspHotSwap[K]` and `DspTopologyController[K]` into one runtime supporting both crossfade replacement (`swap`) and live topology editing (`edit`).

`AnalyzedGraph` remains the canonical internal boundary inside `graph/internal/` and is removed from the public surface.

### 2. Standardize on MoonBit custom constructors (remove `::new` and `::of`)

Primary constructors use MoonBit custom constructors `fn Type::Type(...)` consistently across the API:

* `Patch(nodes)` / `Patch::build(f)`

* `AudioPatch(patch, context, channels?)`

* `PatchEngine(context, capacity?)`

* `LivePatch(patch, context, crossfade_samples?, channels?)`

* `ControlUpdate(capacity~)`

* `StartedNote()`

### 3. Variable-wired `Patch::build` with restrained operator overloading

Introduce `Patch::build` and a lightweight builder handle `Signal[K]` so callers can wire signals by variable reference and attach typed control bindings inline without manual string node IDs.

* **Operator overloading (strictly unambiguous semantics only):**

  * `Signal[K]` implements `Add` (`+` = mix), `Mul` (`*` = multiply / envelope modulation), `Neg` (`-` = phase invert), and `Sub` (`-` = difference). Serial processing uses method chaining or MoonBit's native `|>`; bitwise operators (`>>`, `|`) are not repurposed as wiring syntax. Constant scaling uses `.gain(level)` rather than mixed-type multiplication.

  * `AudioBuffer` and `BufferView` expose `#alias("_[_]")` and `#alias("_[_]=_")` (`buf[i]`, `buf[i] = sample`), matching `transport/Steps`.

  * `ControlMap` and `Patch` expose read-only `#alias("_[_]")`. `ControlUpdate` intentionally omits `[]=` because it is an ordered queue (e.g., gate `off` then `on`), not a last-write-wins map.

* **Inline control binding:** `Signal[K]` provides `.bind(key, param, unit?, scale?)` and `.bind_gate(key)`, working identically for `K = String` and `K = @control.Control`. The final `Signal[K]` returned by `Patch::build` becomes the output node automatically. Nodes targeted by live topology edits can be named explicitly via `.named("osc")`.

* **Decouple from tagless-final traits (`ArithSym` / `DspSym`):** `Signal[K]` does not implement the static tagless traits (`ArithSym::constant`, `DspSym`, etc.), which conflict with builder-scoped binding state. Helpers such as `.range(lo, hi)` and `.lin_map(...)` are provided directly as methods on `Signal[K]`. Tagless interpretation and `replay` remain decoupled in a dedicated secondary interpreter outside the primary `Patch` surface.

### 4. Humanize runtime controls, flat result status, and error hierarchy

* **`ControlUpdate[K]` (formerly `ControlBatch[K]`):** Provides `set(slot, value)` plus explicit `gate_on(slot)` and `gate_off(slot)` helpers to eliminate `1.0` / `0.0` magic numbers.

* **Flat, field-less `ControlStatus`:** Replaces `Error?` (where `None` meant success) and eliminates `GraphControlError` as a separate type by introducing a single flat, field-less enum:

  ```
  pub(all) enum ControlStatus {
    Applied
    UnknownKey
    UnknownSlot
    InvalidParamValue
    InvalidGateValue
    InvalidValue
    CapacityExceeded
  }
  
  ```

  Because every variant is field-less, `ControlStatus` is guaranteed allocation-free on both native and `wasm-gc` targets while reading naturally (`sound.apply(changes) is Applied`). Rich off-thread diagnostics remain in `last_rejection() -> PatchRejection[K]?`.

* **Unified authoring error (`PatchError`) vs. compile error (`PatchCompileError`):** Consolidate `GraphDocumentError` and `ControlBindingError` into a single `PatchError` raised by `Patch(...)`, `Patch::build(...)`, `with_controls(...)`, and `edit(...)`. Keep `PatchCompileError` separate for compile-time and sample-rate-dependent rejections (missing/multiple outputs, Nyquist violations, unsupported feedback cycles).

* **Progressive control surface:** Both `AudioPatch` and `MountedPatch` expose zero-allocation `apply(update)` (and `set_slot(slot, value)` on `AudioPatch`) alongside convenient single-value `set(key, value)` for setup and non-hot paths.

* **Remove storage/implementation jargon:** Rename `ControlTarget::Cell(least~, greatest~, initial~)` to `Value(min~, max~, default~)`, `CellRef` to `ValueRef`, `GraphParam::Amount` / `Number` to `NodeParam::Gain` / `Sample`, and `GraphTopologyEdit::{ Insert, Delete }` to `PatchEdit::{ Add, Remove }`.

### 5. Align `@moondsp/browser` (TypeScript) to the same `Patch` vocabulary

Rename the public TypeScript surface in `web/graph-engine.d.ts` to match MoonBit 1-to-1. Keep `web/audio-power.d.ts` (`AudioPower`, `PoweredAudio`, `AudioSetup`, `AudioEnd`) unchanged except for updating `AudioSetup.engine` to `PatchEngine`.

## Rename Mapping

### MoonBit (`graph/`, `engine/`, `voice/`, `moondsp.mbt`)

| Current | Proposed | Notes | 
| ----- | ----- | ----- | 
| `DspNode` | `Node` | Consistent labeled arguments with explicit units (`freq_hz~`, `cutoff_hz~`, `level~`) | 
| `GraphDocument` + `AnalyzedGraph` + `BoundTemplate[K]` | `Patch[K]` | `Patch(nodes)` / `Patch::build(...)`; `AnalyzedGraph` becomes internal | 
| `GraphBuilder` | `Signal[K]` | Used inside `Patch::build` with `+`, `*`, `.range(...)`, and `.bind(...)`; decoupled from `*Sym` traits | 
| `Dsp[K]` | `AudioPatch[K]` | `AudioPatch(patch, context, channels?)` | 
| `DspHotSwap[K]` + `DspTopologyController[K]` | `LivePatch[K]` | Unifies `swap(audio_patch)` and `edit(edits)` | 
| `GraphTopologyEdit` (`Insert`/`Replace`/`Delete`) | `PatchEdit` (`Add`/`Replace`/`Remove`) | Natural editing verbs | 
| `GraphEngine[K]` / `MountedGraph[K]` | `PatchEngine[K]` / `MountedPatch[K]` | `PatchEngine(context, capacity?)` | 
| `ControlBinding[K]` (`graph`/`gate`/`cell`) | `Binding[K]` (`param`/`gate`/`value`) | `ControlTarget::Cell(least~, greatest~)` → `Value(min~, max~)` | 
| `CellRef` | `ValueRef` | Aligns with `ControlTarget::Value` | 
| `ControlBatch[K]` (`push`) | `ControlUpdate[K]` (`set`, `gate_on`, `gate_off`) | `ControlUpdate(capacity~)` | 
| `Dsp::set` / `write` / `set_all` / `check_all` | `set` / `set_slot` / `apply` / `check` | Returns flat `ControlStatus` (`Applied`, `InvalidParamValue`, etc.) | 
| `Dsp::addressed_by` / `reset_runtime_state` / `is_voice_finished` | `rebind` / `reset` / `has_finished` | Drops redundant technical qualifiers | 
| `GraphParam` (`Amount` / `Number`) | `NodeParam` (`Gain` / `Sample`) | Clearer domain terms | 
| `GraphDocumentError` + `ControlBindingError` | `PatchError` | Unified authoring, editing, and binding error | 
| `GraphControlError?` | `ControlStatus` | Flat field-less enum; no separate `PatchControlError` type | 
| `GraphCompileError` / `GraphRejection[K]` | `PatchCompileError` / `PatchRejection[K]` | Unified `Patch` error family | 
| `VoicePool::apply_voice_control` / `apply_voice_controls` | `set` / `apply` | Removes redundant `voice_` prefix | 
| `VoicePool::note_on(c, NoteStart)` / `kill` / `kill_all` | `start_note(c, into=started)` / `stop_now` / `silence_all` | `NoteStart` → `StartedNote()` | 
| `VoiceParam::Send` / `DelaySend` | `ReverbSend` / `DelaySend` | Explicit reverb destination | 

### TypeScript (`@moondsp/browser`: `web/graph-engine.d.ts`)

| Current | Proposed | 
| ----- | ----- | 
| `Graph(params, build)` / `Graph<Name, Gate>` | `Patch(params, build)` / `Patch<Name, Gate>` | 
| `GraphBuilder<Name>` | `PatchBuilder<Name>` | 
| `GraphSignal<Kind>` | `Signal<Kind>` | 
| `GraphUpdate<Name, Gate>` | `PatchUpdate<Name, Gate>` | 
| `GraphEngine` / `GraphEngine(options)` | `PatchEngine` / `PatchEngine(options)` | 
| `MountedGraph<Name, Gate>` | `MountedPatch<Name, Gate>` | 
| `GraphEngineOptions` / `GraphEngineWaitOptions` | `PatchEngineOptions` / `PatchEngineWaitOptions` | 
| `GraphEngineError` / `GraphEngineErrorCode` | `PatchEngineError` / `PatchEngineErrorCode` (`'INVALID_GRAPH'` → `'INVALID_PATCH'`) | 

## API Examples

### MoonBit (`Patch::build` + `PatchEngine` + `ControlUpdate`)

```
let context = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
let engine = PatchEngine(context)

let synth : Patch[String] = Patch::build(p => {
  let osc = p.saw(220.0).bind("freq", Frequency)
  let env = p.adsr(attack=0.01, decay=0.1, sustain=0.7, release=0.2)
    .bind_gate("gate")

  (osc * env)
    .lowpass(cutoff_hz=1200.0, q=1.0).bind("cutoff", Cutoff)
    .gain(0.2).bind("level", Gain)
})

let sound = engine.mount(synth)
let cutoff = synth.slot("cutoff").unwrap()
let gate = synth.slot("gate").unwrap()

let changes = ControlUpdate(capacity=4)
changes.set(cutoff, 3500.0)
changes.gate_on(gate)
assert_true(sound.apply(changes) is Applied)

sound.play()
let output = context.make_buffer()
engine.process(output)

```

### TypeScript (`@moondsp/browser`)

```
import { PatchEngine, Patch } from "@moondsp/browser";

const synth = Patch({ freq: 220, cutoff: 1200, level: 0.2 }, p => {
  const osc = p.oscillator("saw", p.param("freq"));
  const env = p.adsr({ attack: 0.01, decay: 0.1, sustain: 0.7, release: 0.2 });
  return {
    output: p.gain(
      p.biquad(p.mul(osc, env), "lowpass", p.param("cutoff"), 1.0),
      p.param("level"),
    ),
    gates: { gate: env },
  };
});

const engine = await PatchEngine({ context });
const sound = await engine.mount(synth);
await sound.play();
await sound.update({
  params: { cutoff: 3500 },
  gates: [{ target: "gate", action: "on" }],
});

```

## Invariants

* **Zero audio-thread allocations:** `AudioPatch::process`, `AudioPatch::apply`, `AudioPatch::set_slot`, `MountedPatch::apply`, `VoicePool::start_note`, `VoicePool::apply`, and `LivePatch::process` must remain allocation-free on both native and `wasm-gc` targets. Using a flat, field-less `ControlStatus` guarantees unboxed status returns.

* **Internal analysis boundary preserved (ADR-0010):** Declaration-order-independent node ordering, dead-node elimination, and binding validation remain enforced inside `graph/internal/` across `Patch` construction and edits; no public API accepts a position-addressed `Array[Node]`.

* **Drafts remain representable:** Editable patches without an output node remain valid `Patch` values; executability checks continue to occur at compile time (`AudioPatch`, `PatchEngine::mount`, `LivePatch`).

* **Multi-target scaled bindings preserved (ADR-0038):** Binding one control key to multiple `Signal[K]` nodes with distinct `scale` values (for detune or FM) remains supported via repeated `.bind(...)` calls.

## Considered Options

* **Keep a `Graph` root (`Graph`, `AudioGraph`, `LiveGraph`):** Smaller diff against existing code, but retains a data-structure feel that sits awkwardly beside the musical `Score` / `Cue` / `Performance` vocabulary in `player`.

* **Split `Patch` (unkeyed wiring) and `WiredPatch[K]` (bound blueprint):** Avoids `Patch[Unit]` in signatures for uncontrolled patches, but adds a fourth core type and breaks the 1-to-1 correspondence with TypeScript's `Patch<Name, Gate>`.

* **Nested `ControlStatus::Rejected(PatchControlError)`:** Risks heap boxing on `wasm-gc` and forces nested pattern matches at call sites; a flat, field-less `ControlStatus` is simpler and guaranteed allocation-free.

* **Implement `ArithSym` / `DspSym` on `Signal[K]`:** Static trait methods like `ArithSym::constant(Double) -> Self` cannot carry builder-scoped binding state cleanly; keeping `Signal[K]` decoupled from tagless traits avoids awkward global state.

* **Bitwise operator wiring (`>>`, `|`):** Introduces precedence surprises and cryptic syntax; method chaining and MoonBit's native `|>` are clearer and more idiomatic.

## Consequences and Migration Plan

This is a breaking change for both the MoonBit public API and `@moondsp/browser`. Rather than retaining long-lived compatibility aliases, migration proceeds in three phases:

1. **Phase 1 (Core builder & indexing operators):** Implement `Patch[K]`, `Signal[K]`, `Patch::build`, `PatchError`, flat `ControlStatus`, and `AudioBuffer` indexing operators in `dsp/` and `graph/`; isolate tagless `replay` outside `Signal[K]`.

2. **Phase 2 (MoonBit core migration):** Migrate `graph/`, `engine/`, `voice/`, and `moondsp.mbt` to the new names; update `player/`, `sounds/`, `examples/`, tests, docs, and `scripts/check-public-boundary.sh` (`DspNode` → `Node`).

3. **Phase 3 (TypeScript & browser package migration):** Update `web/graph-engine.{js,d.ts}`, `web/audio-power.{js,d.ts}`, `packages/browser/`, `examples/basic-synth/`, `playwright-tests/`, and `scripts/check-browser-abi.sh` if any browser exports change.

### Verification

Run the full boundary and allocation suite after each phase:

* `NEW_MOON_MOD=0 moon check --target all --deny-warn`

* `NEW_MOON_MOD=0 moon test`

* `NEW_MOON_MOD=0 moon info && NEW_MOON_MOD=0 moon fmt` (inspect `.mbti` diffs)

* `scripts/check-public-boundary.sh`, `scripts/check-architecture-boundaries.sh`, and `scripts/check-browser-abi.sh`

* `python3 scripts/check-native-render-allocations.py` and `scripts/check-render-allocations.sh`