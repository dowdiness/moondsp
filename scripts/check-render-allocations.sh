#!/usr/bin/env bash
#
# Fails when rendering allocates, on release wasm-gc builds instrumented by
# scripts/instrument-wasm-allocations.py. Each probe in
# scripts/render_allocations runs for N and 2N iterations, and both runs must
# make the same number of GC constructions. Each zero-allocation case in
# scripts/player_allocations prepares a Player and warms it up, and then
# rendering N blocks must make no construction at all. Active playback cases
# verify that onset/signal observation adds zero constructions and that total
# pattern-query constructions stay within their regression ceiling. Every
# probe's output must match an uninstrumented build's.

set -euo pipefail

NEW_MOON_MOD=0 moon build --target wasm-gc --release --quiet >/dev/null
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for probe in render_allocations player_allocations; do
  wasm=_build/wasm-gc/release/build/scripts/$probe/$probe.wasm
  cp "$wasm" "$work/$probe.wasm"
  moon-wasm-opt --all-features -S "$wasm" -o "$work/$probe.wat" 2>/dev/null
  python3 scripts/instrument-wasm-allocations.py "$work/$probe.wat" "$work/$probe.counted.wat" >/dev/null
  moon-wasm-opt --all-features "$work/$probe.counted.wat" -o "$work/$probe.counted.wasm" 2>/dev/null
done

node --experimental-wasm-custom-descriptors --input-type=module - "$work" <<'JS'
import fs from "node:fs";
import assert from "node:assert/strict";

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
  const sites = counters(exports).filter(([, counter]) => counter.value !== 0n)
    .map(([name, counter]) => `${name.slice(6)} ${counter.value}`);
  return { result, setup, observed, total: constructed(exports), sites };
}

let failed = false;
for (const [probe, n] of [
  ["render_every_node_kind", 1000],
  ["render_feedback", 1000],
  ["render_hot_swap", 1000],
  ["read_outputs", 1000],
  ["tick_demo", 128000],
  ["keyed_set", 1000],
  ["keyed_set_rejected", 1000],
  ["keyed_set_all", 1000],
  ["keyed_batch_changing", 1000],
  ["voice_onsets", 1000],
  ["voice_onsets_rejected", 1000],
  ["voice_held_onsets", 1000],
  ["voice_controls", 1000],
  ["voice_controls_rejected", 1000],
  ["transport_steps", 1000],
  ["transport_edits", 1000],
  ["transport_struct_steps", 1000],
  ["transport_hits", 1000],
  ["transport_hits_edited", 1000],
]) {
  const counted = `${work}/render_allocations.counted.wasm`;
  const once = await run(counted, probe, n);
  const twice = await run(counted, probe, 2 * n);
  assert.ok(once.counters > 0 && once.total > 0, `${probe}: setup must count constructions`);
  assert.ok(Number.isFinite(once.result) && once.result !== 0, `${probe}: must render nonzero audio`);
  assert.ok(Object.is(once.result, (await run(`${work}/render_allocations.wasm`, probe, n)).result), `${probe}: counting must not change the output`);
  const ok = once.total === twice.total;
  failed ||= !ok;
  console.log(`${ok ? "ok" : "FAIL"} ${probe}: ${once.total} constructions at ${n}, ${twice.total} at ${2 * n}`);
}

const blocks = 1000;
for (const [prepare, expectObserved] of [
  ["prepare_silent_pattern", false],
  ["prepare_ended_song", false],
  ["prepare_signal_tail", true],
  ["prepare_empty", false],
  ["prepare_paused", false],
]) {
  const counted = await runPlayer(`${work}/player_allocations.counted.wasm`, prepare, blocks);
  assert.ok(counted.setup > 0, `${prepare}: setup must count constructions`);
  assert.ok(Object.is(counted.result, (await runPlayer(`${work}/player_allocations.wasm`, prepare, blocks)).result), `${prepare}: counting must not change the output`);
  if (expectObserved) {
    assert.ok(counted.observed > 0, `${prepare}: expected observed events/signals > 0, got ${counted.observed}`);
  }
  const ok = counted.total === 0;
  failed ||= !ok;
  console.log(`${ok ? "ok" : "FAIL"} ${prepare}: ${counted.total} constructions in ${blocks} blocks${expectObserved ? ` (${counted.observed} observed)` : ""}${ok ? "" : `: ${counted.sites.join(", ")}`}`);
}

// Active playback probes: verify observation adds zero constructions and total
// pattern-query constructions stay below the post-#489/#491 regression ceiling.
for (const [prepare, ceiling, expectObserved] of [
  ["prepare_active_pattern", 200000, false],
  ["prepare_active_song", 80000, false],
  ["prepare_active_signal_pattern", 180000, true],
]) {
  const off = await runPlayer(`${work}/player_allocations.counted.wasm`, prepare, blocks, 0);
  const on = await runPlayer(`${work}/player_allocations.counted.wasm`, prepare, blocks, 1);
  const ref = await runPlayer(`${work}/player_allocations.wasm`, prepare, blocks, 1);
  assert.ok(off.setup > 0 && on.setup > 0, `${prepare}: setup must count constructions`);
  assert.ok(Object.is(on.result, ref.result), `${prepare}: counting must not change the output`);
  assert.ok(Object.is(on.result, off.result), `${prepare}: observation must not change audio`);
  if (expectObserved) {
    assert.ok(on.observed > 0, `${prepare}: expected observed signals > 0, got ${on.observed}`);
  }
  const added = on.total - off.total;
  const ok = added === 0 && off.total <= ceiling;
  failed ||= !ok;
  console.log(`${ok ? "ok" : "FAIL"} ${prepare}: ${off.total} constructions in ${blocks} blocks (observe delta ${added}, ceiling ${ceiling}${expectObserved ? `, ${on.observed} observed` : ""})`);
}
process.exit(failed ? 1 : 0);
JS
