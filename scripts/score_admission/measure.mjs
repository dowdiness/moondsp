import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';

import { corpus } from './corpus.mjs';
import { host } from './host.mjs';

const cases = [
  ['orbit', 'bpm(120);\n' + readFileSync('examples/light-orbit.mini', 'utf8'), true],
  ...corpus,
  ...readdirSync('examples').filter(name => name.endsWith('.mini')).sort()
    .map(name => [name, readFileSync(`examples/${name}`, 'utf8'), true]),
];
const build = '_build/wasm-gc/release/build/dowdiness/';
const moduleAt = path => new WebAssembly.Module(readFileSync(build + path));
const browser = moduleAt('moondsp-browser/moondsp-browser.wasm');
const probe = moduleAt('moondsp/scripts/score_admission/score_admission.wasm');
const times = [];
const imports = {
  benchmark: { mark() { times.push(performance.now()); } },
  spectest: { print_char(c) { process.stderr.write(String.fromCodePoint(c)); } },
  'moonbit:ffi': { make_closure: (f, c) => f.bind(null, c) },
};
const p = new WebAssembly.Instance(probe, imports).exports;
function measureBranchIds() {
  const widths = [1, 64, 256, 1024];
  for (let trial = 1; trial <= 9; trial++) {
    for (const width of widths) {
      const id = 'a'.repeat(width);
      const text = `let ${id}=note("60");let x=${id}${'.jux(rev())'.repeat(10)};note("60")`.padEnd(2220);
      times.length = 0;
      for (const c of text) p.push(c.codePointAt(0));
      assert.ok(p.measure());
      console.log(JSON.stringify({ width, trial, compile: times[2] - times[1] }));
    }
    widths.reverse();
  }
}

function measureCase([name, text, accepted]) {
  const b = new WebAssembly.Instance(browser, imports).exports;
  assert.ok(b.sample_store_init(48000) && b.player_init(128));
  const player = host(b);
  for (let trial = 1; trial <= 3; trial++) {
    times.length = 0;
    // The 8,193-character case is refused before it is compiled.
    if (text.length <= 8192) {
      for (const c of text) p.push(c.codePointAt(0));
      assert.equal(!!p.measure(), accepted);
    }
    const stages = times.slice(1).map((end, i) => end - times[i]);
    const before = performance.now();
    const compiled = player.compile(text);
    const pushed = performance.now();
    const taken = compiled.outcome === 'accepted' && player.take(true).outcome === 'accepted';
    const done = performance.now();
    assert.equal(taken, accepted);
    let render = null;
    if (accepted) {
      for (let i = 0; i < 64; i++) assert.ok(b.player_process());
      const start = performance.now();
      for (let i = 0; i < 375; i++) assert.ok(b.player_process());
      render = (performance.now() - start) / 375;
    }
    const reason = compiled.message;
    if (!accepted) assert.match(reason, /over the limit|exceeds 8192/);
    console.log(JSON.stringify({ name, trial, chars: text.length, accepted, reason,
      stages, compile: pushed - before, restart: done - pushed, render }));
  }
}

// Saturate the standard bank in one block, then refuse an edit while it rings.
function measureCapacity() {
  const b = new WebAssembly.Instance(browser, imports).exports;
  assert.ok(b.sample_store_init(48000) && b.player_init(128));
  const player = host(b);
  b.player_onset_enable(1);
  b.player_signal_enable(1);
  const layers = [];
  for (const drum of ['bd', 'sd', 'hh', 'oh', 'cp']) layers.push(...Array(8).fill(`s("${drum}")`));
  layers.push(...Array(16).fill('s("piano_c4")'), ...Array(24).fill('note("60")'));
  for (const voice of ['bass', 'pad', 'pluck', 'sawtooth']) layers.push(...Array(12).fill(`note("60").s("${voice}")`));
  const source = `bpm(1000);stack(${layers.join(',')})`;
  for (let trial = 1; trial <= 25; trial++) {
    const start = performance.now();
    assert.equal(player.compile(source).outcome, 'accepted');
    assert.equal(player.take(true).outcome, 'accepted');
    const accepted = performance.now();
    assert.ok(b.player_process());
    const rendered = performance.now();
    assert.equal(b.player_onset_count(), 128);
    b.player_onset_clear();
    const edit = performance.now();
    assert.equal(player.compile('note("60").fast(100000)').outcome, 'problem');
    const refused = performance.now();
    assert.ok(b.player_process());
    const done = performance.now();
    assert.equal(b.player_sample_position(), 256);
    console.log(JSON.stringify({trial, restart: accepted-start, first: rendered-accepted,
      reject: refused-edit, continued: done-refused}));
  }
}

if (process.argv.includes('--capacity')) measureCapacity();
else if (process.argv.includes('--branch-ids')) measureBranchIds();
else cases.forEach(measureCase);
