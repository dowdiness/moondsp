#!/usr/bin/env bash
#
# Fails when rendering allocates: each probe in scripts/render_allocations
# runs for N and 2N iterations on a release wasm-gc build instrumented by
# scripts/instrument-wasm-allocations.py, and both runs must make the same
# number of GC constructions.

set -euo pipefail

NEW_MOON_MOD=0 moon build --target wasm-gc --release --quiet >/dev/null
wasm=_build/wasm-gc/release/build/scripts/render_allocations/render_allocations.wasm
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
moon-wasm-opt --all-features -S "$wasm" -o "$work/probe.wat" 2>/dev/null
python3 scripts/instrument-wasm-allocations.py "$work/probe.wat" "$work/counted.wat" >/dev/null
moon-wasm-opt --all-features "$work/counted.wat" -o "$work/counted.wasm" 2>/dev/null

node --experimental-wasm-custom-descriptors --input-type=module - "$work/counted.wasm" "$wasm" <<'JS'
import fs from "node:fs";
import assert from "node:assert/strict";

const [counted, reference] = process.argv.slice(2);

async function run(path, probe, n) {
  const { instance: { exports } } = await WebAssembly.instantiate(fs.readFileSync(path), {
    spectest: { print_char() {} },
    "moonbit:ffi": { make_closure: (fn, closure) => fn.bind(null, closure) },
  });
  const result = exports[probe](n);
  const counters = Object.entries(exports).filter(([name]) => name.startsWith("alloc:"));
  const total = counters.reduce((sum, [, counter]) => sum + Number(counter.value), 0);
  return { result, counters: counters.length, total };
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
]) {
  const once = await run(counted, probe, n);
  const twice = await run(counted, probe, 2 * n);
  assert.ok(once.counters > 0 && once.total > 0, `${probe}: setup must count constructions`);
  assert.ok(Number.isFinite(once.result) && once.result !== 0, `${probe}: must render nonzero audio`);
  assert.ok(Object.is(once.result, (await run(reference, probe, n)).result), `${probe}: counting must not change the output`);
  const ok = once.total === twice.total;
  failed ||= !ok;
  console.log(`${ok ? "ok" : "FAIL"} ${probe}: ${once.total} constructions at ${n}, ${twice.total} at ${2 * n}`);
}
process.exit(failed ? 1 : 0);
JS
