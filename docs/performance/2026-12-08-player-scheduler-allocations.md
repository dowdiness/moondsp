# Player, scheduler, and pattern render-path wasm-gc allocations (#428, #371)

Audited 2026-12-08 against `origin/main` at [`26f2b57`](https://github.com/dowdiness/moondsp/commit/26f2b57) (post-PR #489 [`7c7fcc0`](https://github.com/dowdiness/moondsp/commit/7c7fcc0) and PR #491 [`37531fb`](https://github.com/dowdiness/moondsp/commit/37531fb)), MoonBit `moonc 0.10.21`, release `wasm-gc` instrumented by `scripts/instrument-wasm-allocations.py`.

## Background

Issue #428 and Issue #371 tracked per-block and per-onset Wasm GC object constructions on the Player's render path above the zero-allocation graph, voice, and transport layers. On `main` at `189ea162` (after #371 step 1 removed the 31-construction idle/ended floor), the browser player audits over 3,000 blocks (after 375 warm-up blocks) reported:

| Audit workload (3,000 blocks) | Baseline (`189ea162`) |
|---|---:|
| `audit-player-source-allocations.mjs`: `tracked_pattern` / `text_pattern` | 869,520 (~289.8 / block) |
| `audit-player-source-allocations.mjs`: `tracked_song` / `text_song` | 249,255 (~83.1 / block) |
| `audit-player-signal-allocations.mjs`: `pattern` draft | 636,558 (~212.2 / block) |
| `audit-player-signal-allocations.mjs`: `sine` draft | 280,839 (~93.6 / block) |

## What was eliminated

1. **Scheduler, playback, and voice runtime (PR #489, `7c7fcc0`):**
   - Reused a mutable `NoteOnControls` struct on `PatternScheduler` instead of allocating per onset.
   - Removed per-onset `Onset` wrapper structs by passing `(sourced, whole)` directly to `start_note` and storing carried onsets in reusable parallel arrays (`carried_sourced`, `carried_whole`).
   - Reused `PatternScheduler.query_events` and replaced `sort_by` (closure + array) with a stable, allocation-free in-place insertion sort.
   - Pooled `ActiveNote` records in `ActiveNotes` via a high-water-mark pool and swap-remove without shrinking, eliminating per-onset `ActiveNote` allocations after warm-up.
   - Replaced per-call scope-matching closures in `apply_pattern_voice_effect` / `apply_song_voice_effect` with a monomorphized `VoiceScope` trait.
   - Added `Rational::compare_fraction`, `settle_entries_fraction`, `PlaybackRun::query_onsets_into`, and `PlaybackPattern::query_for_entry_into` to skip `Rational`/`TimeSpan` construction on non-overlapping blocks, eliminate intermediate entry/segment arrays, and skip `Controls`/`EventWithOrigin`/placed-`Event` construction for sustaining fragments with no onset in the block.
   - Shared constant zero/one/identity `Placement` and empty `ControlBus` table singletons.
2. **Pattern combinator scratch-buffer reuse (PR #491, `37531fb`):**
   - Added re-entrant `Pat::query_into(arc, out)` across `Pat::pure`, `Pat::fast`/`slow`, `TimeMap::query_into`, `sequence`, `sequence_weighted`, `stack`, `Pat::filter_map*`, `Pat::degrade_by`, `every`, `Pat::map_payload*`, `merge_control_kernel`, `merge_at_onset_kernel`, `bind_control_kernel`, `gate`, and `PatternDoc` lowering, eliminating intermediate `Array[Event[A]]` allocations across combinator trees.
3. **Final audit and `BusSignal::eval` / hot-path closure fixes (this change):**
   - Verified `player/sounds.mbt`'s `route` already uses direct `match sound` indexing (zero allocations; no `Array::search`).
   - Restored zero-allocation `BusSignal::eval` (which had regressed in PR #488 when checked `Int64` arithmetic returned boxed `Int64?`, `(Int64, Int64)?`, and `(UInt64, UInt64)` tuples on `wasm-gc`) by introducing scalar overflow predicates (`add_i64_overflows`, `sub_i64_overflows`, `mul_i64_overflows`), `eval_mapped_signal`, and scalar 128-bit product comparison in `TimeMap::slot_at`.
   - Removed per-block and per-event `.bind`/`.map` closures and `Int64?` boxes in `Placement::checked_then`/`checked_span`/`checked_local_span`/`checked_offset`/`checked_time_map`, `TimeMap::query_into`/`checked_coefficients`/`checked_map_span`/`checked_inverse_affine`, `Pat::pure`, `every_known`, `on_playback_clock`, `Controls::checked_on_playback_clock`, `merge_at_onset_kernel`, and `SongMaterial::checked_cycle_at`/`local_time`.
   - Shared `empty_control_map` and `empty_controls` singletons so plain notes and drum hits without controls construct no `ControlMap` or `Controls` struct per onset, and added a fast path in `ControlMap::merge` and `project_controls`.

## Per-layer attribution of remaining constructions

Static inspection of debug `wasm-gc` WAT (`moon build --target wasm-gc --debug --output-wat browser`) and the CI release `wasm-gc` probes in `scripts/check-render-allocations.sh` attribute every render-path layer as follows:

| Layer / Path | Per-block / per-onset constructions | Status & reason |
|---|---:|---|
| DSP, graph, voice pool, transport (`scripts/render_allocations`) | **0** | Verified equal at N and 2N in CI. |
| Player silent / ended / empty / paused (`scripts/player_allocations`) | **0** | Verified 0 constructions in 1,000 blocks in CI. |
| Active voice following `Mapped` control bus (`prepare_signal_tail`, `BusSignal::eval` in `update_follows` + `observe_followed`) | **0** | Verified 0 constructions in 1,000 blocks with `observe_signals` enabled in CI. |
| Onset & signal observation overhead (`observe=1` vs `observe=0`) | **0** | Verified 0 added constructions on active pattern, song, and signal probes in CI. |
| `PlaybackRun::query_onsets_into` & `OccurrenceEntry::query_sourced_into` (per overlapping block) | 3+ small structs | Constructs `@time.Rational` endpoints and `TimeSpan` for the block query arc (plus section-local mapped `TimeSpan` for songs) so `Pat::query_into` can accept its public `TimeSpan` parameter. |
| `Pat::query_into` (`Pat::pure`, `TimeMap::query_into`, combinators) | Per overlapping cycle/slot/event | Immutable `@time.Rational`, `TimeSpan`, and `Event[ScopedValue[...]]` value structs constructed during pattern evaluation (including sustaining fragments before `query_for_entry_into`'s `onsets_only` filter skips them). Keeping `Rational`/`TimeSpan`/`Event` as immutable value types preserves the public `Pat` algebra; eliminating these would require a mutable struct-of-arrays / scalar out-parameter query engine across `pattern/`. |
| Per-onset dispatch (`PlaybackPattern::query_for_entry_into`, `Controls::lowered`, `Controls::reader`) | Per sounding onset | Constructs `PlaybackSourcedEvent` (and `Event[ScoreEvent]` / `EventWithOrigin` when tracked). Notes with control-bus bindings additionally project a `ControlMap` at onset, construct a `Controls` struct, and create a bus reader closure in `Controls::reader` once at note-on so all subsequent blocks read the bus with 0 constructions. |

## Live Node 26 CI measurements (`scripts/check-render-allocations.sh`)

Measured on GitHub Actions `ubuntu-latest` with Node 26 (`--experimental-wasm-custom-descriptors`), MoonBit `moonc 0.10.21`, release `wasm-gc`, over 1,000 blocks after warm-up (CI run [`47996334453`](https://github.com/dowdiness/moondsp/actions/runs/47996334453)):

| Probe (`scripts/player_allocations`, 1,000 blocks) | Constructions | Per block | Observe delta | CI ceiling | Notes |
|---|---:|---:|---:|---:|---|
| `prepare_silent_pattern` | 0 | 0.0 | — | 0 | Playing `s("~")` |
| `prepare_ended_song` | 0 | 0.0 | — | 0 | Ended finite song after tails |
| `prepare_signal_tail` | 0 | 0.0 | — | 0 | Active 10s release tail following `lpf(saw.range(200,4000).slow(4)).pan(tri)`; 2,000 signals observed |
| `prepare_empty` | 0 | 0.0 | — | 0 | Empty player |
| `prepare_paused` | 0 | 0.0 | — | 0 | Paused player |
| `prepare_active_pattern` | 116,136 | 116.1 | 0 | 125,000 | Down ~60% from ~289.8 / block (`189ea162`) |
| `prepare_active_song` | 59,664 | 59.7 | 0 | 65,000 | Active `Playing` blocks (down from ~140 / active block in 2026-12-03 audit) |
| `prepare_active_signal_pattern` | 70,297 | 70.3 | 0 | 78,000 | Down ~67% from ~212.2 / block (`189ea162`); 3,400 signals observed |

## CI coverage and reproduction

CI (`MoonBit Tests` → `test (wasm-gc)`, Node 26) runs `scripts/check-render-allocations.sh` on every push and PR, enforcing all zero-construction probes, `observe delta 0`, and the regression ceilings above.

To reproduce locally with Node 22+ (supporting `--experimental-wasm-custom-descriptors`) and `moon-wasm-opt`:

```bash
NEW_MOON_MOD=0 scripts/check-render-allocations.sh
```

For full browser-host 3,000-block audits (including tracked Draft-prepared inputs and per-site breakdowns with `AUDIT_SITES=1`):

```bash
NEW_MOON_MOD=0 moon build --target wasm-gc --release browser
NEW_MOON_MOD=0 moon build --target js --release authoring
moon-wasm-opt --all-features -S _build/wasm-gc/release/build/browser/browser.wasm -o /tmp/browser.wat
python3 scripts/instrument-wasm-allocations.py /tmp/browser.wat /tmp/browser.counted.wat
moon-wasm-opt --all-features /tmp/browser.counted.wat -o /tmp/browser.counted.wasm
AUDIT_SITES=1 node --experimental-wasm-custom-descriptors scripts/audit-player-source-allocations.mjs \
  /tmp/browser.counted.wasm _build/wasm-gc/release/build/browser/browser.wasm \
  _build/js/release/build/authoring/authoring.js
node --experimental-wasm-custom-descriptors scripts/audit-player-signal-allocations.mjs \
  /tmp/browser.counted.wasm _build/wasm-gc/release/build/browser/browser.wasm \
  _build/js/release/build/authoring/authoring.js
```

## Limits

- The live counts above are from `scripts/player_allocations` over 1,000 blocks (untracked text input for `prepare_active_pattern` / `prepare_active_song`, and continuous-signal `PatternDoc` input for `prepare_active_signal_pattern` / `prepare_signal_tail`); tracked Draft-prepared inputs also construct one `EventWithOrigin` per firing onset.
- No wall-clock CPU timing was measured; Wasm GC counters count executed `struct.new*` / `array.new*` instructions, not heap bytes or GC pause time.
