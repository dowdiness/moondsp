# ADR-0044: Semantic, self-explanatory API across Patch, Voice, and Transport

* **Status:** Proposed (Slice 1 implemented and verified)
* **Date:** 2026-12-10
* **Related:** ADR-0043 (patch-centered human API), ADR-0035 (note instruments are templates), ADR-0038 (one key drives several targets), Issue #529 (shared `Bpm` leaf)

## Context

ADR-0043 consolidated the core graph runtime around `Patch`, `AudioPatch`, `LivePatch`, `PatchEngine`, and `ControlStatus`. Across the surrounding packages (`graph`, `identity`, `player`, `sounds`, `voice`, `transport`), three classes of naming and structural friction remain:

1. **Residual pre-Patch vocabulary and split gain terminology:** `identity::GraphNodeId`, `player::NoteTemplate` (producing `template.template` at call sites), `SetupError::InvalidInstrumentGraph` / `InvalidSamplerGraph`, and `Node::envelope_gain(..., amount~)` vs. `Signal::envelope_gain(..., level~)` vs. `NoteVoice.amount` break the unified `Patch` mental model.
2. **Hidden assumptions and boilerplate in signal authoring:** `Signal::range(lo, hi)` assumes bipolar `[-1, 1]` input without stating so, leaving unipolar `[0, 1]` envelopes (e.g., kick pitch sweeps in `sounds/sounds.mbt`) to hand-wire `gain + constant` and explain the intent in comments.
3. **C-style hot-path protocols where `None` means success or state is split across calls:** `VoicePool` operations (`start_note` → `note_on`, `note_off`, `stop_now` → `silence_voice`, `set`, `apply`) return `VoiceControlError?` where `None` signals success, contradicting `ControlStatus::Applied`. In `transport`, `StepCursor` / `Sequencer` split onset retrieval across `next_onset() -> T?` and `onset_offset() -> Int32`, relying on implicit call order, while `begin_block` returns `BlockRefusal?`.

## Decision

Continue ADR-0043 in three independent, zero-shim PR slices that prioritize natural domain language, explicit semantic chunks, and zero-allocation audio-thread invariants.

### Slice 1: `graph`, `identity`, `player`, `sounds` — Unified Patch vocabulary & fluent signal authoring

* **Fluent, self-explanatory `Signal` methods (`graph/patch.mbt`):**
  * Replace `Signal::range(lo, hi)` with `Signal::scale_bipolar(from~, to~)` and add `Signal::scale_unit(from~, to~)` for `[0, 1]` envelope outputs.
  * Replace `Signal::lin_map(in_lo~, in_hi~, out_lo~, out_hi~)` with `Signal::remap(from_min~, from_max~, to_min~, to_max~)`.
  * Replace `Signal::envelope_gain(envelope~, level~)` with `Signal::shaped_by(envelope, level? = 1.0)` so amplitude shaping reads naturally (`body.shaped_by(amp_envelope)` / `shimmer.shaped_by(amp_envelope, level=0.8)`).
  * Standardize `Node::envelope_gain` to use `level~` instead of `amount~`.
  * Add `PatchBuilder::sine_from`, `saw_from`, `square_from`, and `triangle_from` shorthands alongside `oscillator_from`.
* **Remove residual `Graph` / `Template` / `amount` names:**
  * `identity::GraphNodeId` → `identity::PatchNodeId`
  * `player::NoteTemplate { template, voices }` → `player::VoicePatch { patch, voices }`
  * `player::NoteVoice::template()` → `player::NoteVoice::to_patch()`
  * `player::NoteVoice.amount` & `SamplerVoice.amount` → `level`
  * `player::SetupError::InvalidInstrumentGraph` / `InvalidSamplerGraph` → `InvalidInstrumentPatch` / `InvalidSamplerPatch`
  * Add `player::bind_voice_frame(patch)` so `Patch::build` voices attach voice-frame bindings inline.
* **Author `sounds/sounds.mbt` directly with `Patch::build`:**
  * Replace string-wired `Patch([...])` drum definitions with `Patch::build`, `scale_unit`, `sine_from`, `shaped_by`, and inline `.bind_gate(Gate)`.

### Slice 2: `voice` — Flat `VoiceStatus` enum & clear MIDI-aligned stopping verbs

* **Replace `VoiceControlError?` (`None` = success) with flat field-less `VoiceStatus`:**
  ```moonbit
  pub(all) enum VoiceStatus {
    Applied
    InvalidVoiceHandle
    PatchRejected
    InvalidHeldValue
  }
  pub fn VoiceStatus::is_applied(self : VoiceStatus) -> Bool
  ```
  Matches `graph::ControlStatus` 1-to-1 while preserving zero allocations on native and `wasm-gc`. Off-thread diagnostics remain on `VoicePool::last_rejection() -> VoiceRejection?`.
* **MIDI-aligned note lifecycle verbs:**
  * Keep `note_off(handle)` and `note_off_all()` for envelope release.
  * Rename `stop_now(handle)` → `silence_voice(handle)` to pair symmetrically with `silence_all()`.

### Slice 3: `transport` — `#valtype` onset chunks & shared timing leaf

* **Retain zero-allocation `next_onset() -> T?` + `onset_offset() -> Int32` (`transport/sequencer.mbt`):**
  MoonBit forbids `#valtype` on structs with generic type-parameter fields (`Error [4173]: Value type is not allowed for type with type parameter as field`). A boxed `StepOnset[T]?` would allocate on every onset in the audio hot path, so `next_onset() -> T?` paired with `onset_offset() -> Int32` is intentionally retained to preserve zero-allocation rendering.
* **Replace `BlockRefusal?` with flat `BlockStatus` and `ClockExhausted?` with flat `ClockStatus` (`Completed`, `Exhausted`):**
  ```moonbit
  pub(all) enum BlockStatus {
    Ready
    OnsetsUnread
    ClockExhausted
  }
  ```
* **Unify `SampleRate` / `Tempo` without breaking package boundaries (Slice 3b, coordinated with Issue #529):**
  `transport` intentionally depends only on `time` (enforced by `scripts/check-architecture-boundaries.sh`). Move shared `SampleRate` and `Tempo` (`Bpm`) into `time` or a dedicated zero-dependency leaf package so `dsp` and `transport` share one type without introducing a `transport -> dsp` edge.

## Verification

Every slice must pass:
* `moon info`
* `moon check --target all --deny-warn`
* `moon test`
* `scripts/check-architecture-boundaries.sh`
* `python3 scripts/check-native-render-allocations.py` and `scripts/check-render-allocations.sh` (for Slice 2 and Slice 3 hot-path changes)
