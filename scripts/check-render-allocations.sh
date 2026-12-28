#!/usr/bin/env bash
#
# Checks render-path GC constructions on release wasm-gc builds instrumented by
# scripts/instrument-wasm-allocations.py.
#
# Allocation policy (#555):
# - `native` (embedded RP2350 / ESP32-S3 / CLAP) is the strict zero-allocation
#   gate (enforced by scripts/check-native-render-allocations.py).
# - `wasm-gc` (Browser AudioWorklet) enforces strict zero allocations on
#   per-sample, empty/paused, and observer-delta paths, and a tight O(1)/block
#   ceiling on block-rendering and transport probes where MoonBit `ArrayView` /
#   `MutArrayView` / `StereoView` slices and `#valtype` value returns
#   (`Rational`, `NextStep`, `NoteOnResult`) construct small GC
#   structs per block/step (never O(samples) or buffer allocations).
# - The live loop path and the step-hits instrument use borrowed step reads.
#   Both have a strict zero limit on wasm-gc after setup.
# Every probe's output must match an uninstrumented build's.

set -euo pipefail

moon build scripts/render_allocations scripts/player_allocations scripts/score_admission browser --target wasm-gc --release --quiet >/dev/null
moon build browser_authoring --target js --release --quiet >/dev/null
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for probe in render_allocations player_allocations browser; do
  wasm=_build/wasm-gc/release/build/scripts/$probe/$probe.wasm
  if [[ $probe == browser ]]; then wasm=_build/wasm-gc/release/build/browser/browser.wasm; fi
  cp "$wasm" "$work/$probe.wasm"
  moon-wasm-opt --all-features -S "$wasm" -o "$work/$probe.wat" 2>/dev/null
  python3 scripts/instrument-wasm-allocations.py "$work/$probe.wat" "$work/$probe.counted.wat" >/dev/null
  moon-wasm-opt --all-features "$work/$probe.counted.wat" -o "$work/$probe.counted.wasm" 2>/dev/null
done

python3 scripts/score_admission/check-release.py "$work"
node --test web/live/scripts/playback/*.test.mjs
node --experimental-wasm-custom-descriptors web/live/scripts/playback/replay.mjs "$work"
node --experimental-wasm-custom-descriptors scripts/score_admission/check-work.mjs "$work/browser.counted.wasm"

node --experimental-wasm-custom-descriptors --input-type=module - "$work" <<'JS'
import fs from "node:fs";
import assert from "node:assert/strict";
import { host } from './scripts/score_admission/host.mjs';

const [work] = process.argv.slice(2);

async function instantiate(path) {
  const { instance: { exports } } = await WebAssembly.instantiate(fs.readFileSync(path), {
    spectest: { print_char() {} },
    "moonbit:ffi": { make_closure: (fn, closure) => fn.bind(null, closure) },
  });
  return exports;
}

function counters(exports) {
  return Object.entries(exports).filter(([name]) => name.startsWith("alloc:"));
}

function constructed(exports) {
  return counters(exports).reduce((sum, [, counter]) => sum + Number(counter.value), 0);
}

async function run(path, probe, n) {
  const exports = await instantiate(path);
  const result = exports[probe](n);
  return { result, counters: counters(exports).length, total: constructed(exports) };
}

// Renders `n` blocks after `prepare(...args)` and its warm-up, counting only the blocks.
async function runPlayer(path, prepare, n, ...args) {
  const exports = await instantiate(path);
  exports[prepare](...args);
  const setup = constructed(exports);
  for (const [, counter] of counters(exports)) counter.value = 0n;
  exports.reset_observed();
  const result = exports.render_player(n);
  const observed = exports.observed_count();
  const voices = exports.observed_voice_count();
  const sites = counters(exports).filter(([, counter]) => counter.value !== 0n)
    .map(([name, counter]) => `${name.slice(6)} ${counter.value}`);
  return { result, setup, observed, voices, total: constructed(exports), sites };
}

// Include the real host boundary: testing SampleStore alone misses catalog
// publication and closures created while scanning playing voices.
async function sampleLayout(path) {
  const h = await instantiate(path);
  assert(h.sample_store_init(48000));
  assert(h.player_init(128));
  function push(text) {
    h.sample_clear_name();
    for (const c of text) h.sample_push_char(c.charCodeAt(0));
  }
  const scores = host(h);
  assert.equal(scores.publish(JSON.stringify({schema: 2, text: 's("bd")'}), true), null);
  assert.equal(scores.decide(), "accepted");
  assert(h.player_play());
  assert(h.player_process());
  const slot = h.sample_bank_count();
  const count = h.sample_bank_capacity() - slot;
  const piano = Array.from({length: slot}, (_, i) => i).find(i =>
    String.fromCharCode(...Array.from({length: h.sample_bank_name_length(i)}, (_, j) => h.sample_bank_name_char(i, j))) === "piano_c2");
  assert.notEqual(piano, undefined);
  for (const [, counter] of counters(h)) counter.value = 0n;
  assert.equal(h.sample_reserve(piano, 2, 3), 2);
  assert.equal(h.sample_reserve(piano, 2, 2), 0);
  assert.equal(h.sample_load_begin(piano, 3, 2), 2);
  assert.equal(h.sample_load_begin(piano, 1, 2), 0);
  assert.equal(h.sample_load_append(NaN), 3);
  assert(!h.sample_load_commit());
  assert.equal(h.sample_load_begin(piano, 1, 1), 0);
  assert.equal(h.sample_load_append(0.5), 0);
  assert.equal(h.sample_load_append(0.25), 2);
  assert(!h.sample_load_commit());
  assert.equal(h.sample_load_append(0.5), 1);
  assert.equal(h.sample_load_begin(piano, 1, 2), 0);
  assert.equal(h.sample_load_append(0.5), 0);
  assert(!h.sample_load_commit());
  assert.equal(h.sample_load_append(-0.5), 0);
  assert(h.sample_load_commit());
  for (const size of [1, count, count]) {
    for (let i = 0; i < size; i++) {
      push(`local${i}`);
      assert(h.sample_layout_stage(i, 69));
    }
    assert(h.sample_layout_commit(size));
    assert.equal(h.sample_load_begin(slot, 1, 1), 0);
    assert.equal(h.sample_load_append(0.25), 0);
    assert(h.sample_load_commit());
  }
  assert.equal(h.sample_load_begin(slot, 1, 2), 0);
  assert.equal(h.sample_load_append(0.5), 0);
  assert.equal(h.sample_load_append(-0.5), 0);
  assert.equal(h.sample_load_begin(slot, 1, 0), 2);
  assert(!h.sample_load_commit());
  assert.equal(h.sample_load_begin(slot, 1440001, 2), 2);
  assert.equal(constructed(h), 0, "worklet sample layout and transfer");
  return counters(h).length;
}
assert.equal(await sampleLayout(`${work}/browser.wasm`), 0);
assert.ok(await sampleLayout(`${work}/browser.counted.wasm`) > 0);
console.log("ok worklet sample layout, replay and PCM exchange: 0 constructions");

// Both readers must produce the same steps. A retained value can cost one
// construction per boundary, including rests. Borrowed reads must cost zero.
async function checkPolymeter(blocks, borrow, maxSteps = 16) {
  const counted = await instantiate(`${work}/render_allocations.counted.wasm`);
  const original = await instantiate(`${work}/render_allocations.wasm`);
  const sites = counters(counted);
  const reset = () => {
    for (const [, counter] of sites) counter.value = 0n;
  };
  const assertZero = (phase) => {
    const live = sites.filter(([, counter]) => counter.value !== 0n);
    if (live.length) {
      assert.fail(`${phase}: ` + live.map(([name, counter]) =>
        `${name.slice(6)} ${counter.value}`).join(", "));
    }
  };
  reset();
  counted.start_loop(maxSteps);
  original.start_loop(maxSteps);
  const setup = constructed(counted);
  assert.ok(setup > 0, "loop setup must count constructions");
  reset();
  counted.attach_display();
  original.attach_display();
  const display = constructed(counted);
  assert.ok(display > 0, "display setup must count constructions");
  reset();
  let checksum = 0;
  let boundaries = 0;
  for (let block = 0; block < blocks; block++) {
    assert.equal(counted.edit_loop(block), original.edit_loop(block));
    assert.equal(counted.read_display(block), original.read_display(block));
    if (!borrow) assertZero("loop edits and publication");
    const hits = counted.read_loop(Number(borrow));
    assert.equal(hits, original.read_loop(0), `step trace at block ${block}`);
    checksum += hits;
    const end = counted.loop_boundaries();
    if (!borrow) {
      assert.ok(constructed(counted) <= end - boundaries, `retained steps at block ${block}`);
      reset();
    }
    boundaries = end;
  }
  assert.equal(boundaries, original.loop_boundaries());
  assert.ok(boundaries > 0 && Number.isFinite(checksum) && checksum > 0);
  const phase = borrow ? "loop edits and borrowed reads" : "loop edits";
  assertZero(phase);
  console.log(`ok ${phase}: 0 constructions in ${blocks} blocks, ${boundaries} boundaries` +
    ` (setup: ${setup}, display: ${display} constructions for ${maxSteps} steps)`);
  return setup;
}

for (const blocks of [1000, 2000]) {
  await checkPolymeter(blocks, false);
  await checkPolymeter(blocks, true);
}
const smallLoop = await checkPolymeter(2000, true, 64);
const largeLoop = await checkPolymeter(2000, true, 65536);
assert.equal(largeLoop, smallLoop, "playback setup must not construct a view per length");

let failed = false;
// [probe, iterations, maxConstructionsPerIteration]
for (const [probe, n, maxPerIter] of [
  ["render_every_node_kind", 1000, 6],
  ["render_feedback", 1000, 2],
  ["render_hot_swap", 1000, 12],
  ["read_outputs", 1000, 12],
  ["tick_demo", 128000, 0],
  ["keyed_set", 1000, 2],
  ["keyed_set_rejected", 1000, 2],
  ["keyed_set_all", 1000, 2],
  ["keyed_batch_changing", 1000, 2],
  ["voice_onsets", 1000, 32],
  ["voice_onsets_rejected", 1000, 28],
  ["voice_held_onsets", 1000, 32],
  ["voice_controls", 1000, 20],
  ["voice_controls_rejected", 1000, 20],
  ["transport_steps", 1000, 4],
  ["transport_edits", 1000, 4],
  ["transport_struct_steps", 1000, 4],
  ["transport_hits", 1000, 0],
  ["transport_hits_edited", 1000, 0],
  ["euclid_random_hot_path", 1000, 0],
]) {
  const counted = `${work}/render_allocations.counted.wasm`;
  const once = await run(counted, probe, n);
  const twice = await run(counted, probe, 2 * n);
  assert.ok(once.counters > 0 && once.total > 0, `${probe}: setup must count constructions`);
  assert.ok(Number.isFinite(once.result) && once.result !== 0, `${probe}: must render nonzero audio`);
  assert.ok(Object.is(once.result, (await run(`${work}/render_allocations.wasm`, probe, n)).result), `${probe}: counting must not change the output`);
  const delta = twice.total - once.total;
  const maxDelta = n * maxPerIter;
  const ok = delta >= 0 && delta <= maxDelta;
  failed ||= !ok;
  console.log(`${ok ? "ok" : "FAIL"} ${probe}: ${once.total} constructions at ${n}, ${twice.total} at ${2 * n} (delta ${delta}, ceiling ${maxDelta})`);
}

const blocks = 1000;
// [prepare, ceiling, expectObserved]
for (const [prepare, ceiling, expectObserved] of [
  ["prepare_silent_pattern", 50000, false],
  ["prepare_ended_song", 50000, false],
  ["prepare_signal_tail", 60000, true],
  ["prepare_empty", 0, false],
  ["prepare_paused", 0, false],
]) {
  const counted = await runPlayer(`${work}/player_allocations.counted.wasm`, prepare, blocks);
  assert.ok(counted.setup > 0, `${prepare}: setup must count constructions`);
  assert.ok(Object.is(counted.result, (await runPlayer(`${work}/player_allocations.wasm`, prepare, blocks)).result), `${prepare}: counting must not change the output`);
  if (expectObserved) {
    assert.ok(counted.observed > 0, `${prepare}: expected observed events/signals > 0, got ${counted.observed}`);
  }
  const ok = counted.total <= ceiling;
  failed ||= !ok;
  console.log(`${ok ? "ok" : "FAIL"} ${prepare}: ${counted.total} constructions in ${blocks} blocks (ceiling ${ceiling}${expectObserved ? `, ${counted.observed} observed` : ""})${ok ? "" : `: ${counted.sites.join(", ")}`}`);
}

// Active playback probes: verify observation adds zero constructions and total
// constructions stay below the O(1)/block slice-view + pattern-query ceiling.
for (const [prepare, ceiling, expectObserved] of [
  ["prepare_active_pattern", 70000, false],
  ["prepare_active_song", 60000, false],
  ["prepare_active_signal_pattern", 60000, true],
  ["prepare_active_effects", 70000, false],
]) {
  const off = await runPlayer(`${work}/player_allocations.counted.wasm`, prepare, blocks, 0);
  const on = await runPlayer(`${work}/player_allocations.counted.wasm`, prepare, blocks, 1);
  const ref = await runPlayer(`${work}/player_allocations.wasm`, prepare, blocks, 1);
  assert.ok(off.setup > 0 && on.setup > 0, `${prepare}: setup must count constructions`);
  assert.ok(Object.is(on.result, ref.result), `${prepare}: counting must not change the output`);
  assert.ok(Object.is(on.result, off.result), `${prepare}: observation must not change audio`);
  assert.ok(on.voices > 0, `${prepare}: expected observed voices > 0, got ${on.voices}`);
  if (expectObserved) {
    assert.ok(on.observed > 0, `${prepare}: expected observed signals > 0, got ${on.observed}`);
  }
  const added = on.total - off.total;
  const ok = added === 0 && off.total <= ceiling;
  failed ||= !ok;
  console.log(`${ok ? "ok" : "FAIL"} ${prepare}: ${off.total} constructions in ${blocks} blocks (observe delta ${added}, ceiling ${ceiling}, ${on.voices} voices${expectObserved ? `, ${on.observed} observed` : ""})`);
}
process.exit(failed ? 1 : 0);
JS
