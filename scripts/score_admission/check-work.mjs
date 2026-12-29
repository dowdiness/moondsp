// Structural control only. Never time the build with the extra Wasm imports.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { tourScore } from './corpus.mjs';
import { host } from './host.mjs';
import { transitions } from './transitions.mjs';

const wasm = '_build/wasm-gc/release/build/browser/browser.wasm';

function instrument(root) {
  for (const name of ['moon.mod', 'moon.pkg', 'moondsp.mbt', 'browser', 'browser_authoring', 'internal', 'control', 'dsp',
    'engine', 'rhythm', 'graph', 'identity', 'instrument', 'mini', 'pattern', 'pitch', 'player', 'random', 'scheduler', 'score', 'song',
    'sound_bank', 'sounds', 'time', 'transport', 'trig', 'voice', 'harmony', 'codec', 'render', 'step_score']) {
    cpSync(name, join(root, name), { recursive: true });
  }
  symlinkSync(resolve('.mooncakes'), join(root, '.mooncakes'), 'dir');
  function hook(file, anchor, code) {
    const path = join(root, file + '.mbt');
    const source = readFileSync(path, 'utf8');
    assert.equal(source.split(anchor).length, 2, `expected one ${anchor} in ${file}`);
    writeFileSync(path, source.replace(anchor, () => code));
  }
  const core = 'internal/score_program/internal/core/';
  writeFileSync(join(root, core + 'probe.mbt'), `
fn query(a : Int, b : Int, c : Int, d : Int, e : Int) -> Unit = "work" "query"
fn limits(a : Int, b : Int, c : Int, d : Int, e : Int, f : Int) -> Unit = "work" "limits"
pub fn report_limits(p : Program) -> Unit {
  let w = p.image
  let i = p.prefix + 6
  limits(w[i], w[i+1], w[i+2], w[i+3], w[i+4], w[i+5])
}
let comparisons : Ref[Int] = Ref(0)
`);
  hook(core + 'arena', '  a.grant = index + 1', `  let mut count = 0
  let mut words = 0
  for i in 0..<SLOTS {
    if a.live[i] {
      count += 1
      words += image_words(a.slots[i])
    }
  }
  census(count, words, a.live[index])
  a.grant = index + 1`);
  hook(core + 'arena', 'const SLOTS = 131', `const SLOTS = 131
fn census(count : Int, words : Int, collision : Bool) -> Unit = "work" "census"`);
  hook(core + 'placement', 'q.lap = c.lap', `q.lap = c.lap
    query(q.calls, q.passes, q.emitted, q.used, q.deepest)`);
  // Provider search comparisons count as reads. Event slot searches do not.
  hook(core + 'score_time', 'while lo < hi {', 'while lo < hi { comparisons.val += 1');
  hook(core + 'score_bus', 'let i = enter_slot(t, w, p, self.before)', `comparisons.val = 0
    let i = enter_slot(t, w, p, self.before)
    self.visits += comparisons.val`);
  hook('internal/score_program/read/read', '  onset_work,', '  onset_work, visits, report_limits,');
  // VoicePool is push-only and retains no follower references by construction.
  writeFileSync(join(root, 'scheduler/probe.mbt'), `
fn reserve(i : Int, work : Int64) -> Unit = "work" "reserve"
fn selected() -> Unit = "work" "selected"
fn installed(restart : Bool) -> Unit = "work" "installed"
fn followers(i : Int, reads : Int) -> Unit = "work" "followers"
fn dispatch_attempt() -> Unit = "work" "dispatch"
fn begin_block(carry : Int) -> Unit = "work" "begin"
fn end_block(fresh : Int, carry : Int, reads : Int) -> Unit = "work" "end"
`);
  hook('scheduler/compiled', `let mut sum = @read.onset_work(program).to_int64()
  for pool in self.pools {`, `@read.report_limits(program)
  let mut sum = @read.onset_work(program).to_int64()
  for i, pool in self.pools {
    reserve(i, @read.reserved_work(pool.reservation))`);
  hook('scheduler/stream', '@session.select_grant(self.arena)', '@session.select_grant(self.arena)\n  selected()');
  hook('scheduler/stream', 's.compiled.install(self.stop, catalog)', 'installed(restart)\n  s.compiled.install(self.stop, catalog)');
  const render = 'scheduler/compiled_render';
  hook(render, 'let row = c.rows[index]', 'dispatch_attempt()\n  let row = c.rows[index]');
  hook(render, 'if update_controls {', `begin_block(c.carried)
  if update_controls {`);
  hook(render, `for pool in c.pools {
      self.push_pool_follows(pool)
    }`, `for i, pool in c.pools {
      let before = @read.visits(c.bus)
      self.push_pool_follows(pool)
      followers(i, @read.visits(c.bus) - before)
    }`);
  hook(render, 'self.start_carried()', `let onset_start = @read.visits(c.bus)
  self.start_carried()`);
  hook(render, 'self.retire_idle_rows()', `end_block(count, c.carried, @read.visits(c.bus) - onset_start)
  self.retire_idle_rows()`);
  execFileSync('moon', ['build', 'browser', '--target', 'wasm-gc', '--release', '--deny-warn'],
    { cwd: root, stdio: 'inherit' });
  return new WebAssembly.Module(readFileSync(join(root, wasm)));
}

// Candidate, accepted selection and sounding music can all differ. In
// particular Ended can hold a new selection while the old carry drains.
let candidate, selection, active, block;
let carry = 0, windows = 0, mixed = 0, peakDispatch = 0;
const saturated = [];
const cuts = [];
const sum = values => values.reduce((a, b) => a + b, 0);
// Push-only VoicePool holds no follower references, so no reverseReset probe is needed.
let peakImages = 0, peakBytes = 0;
const work = {
  census(count, words, collision) {
    assert(!collision && count <= 130 && words <= count * 24576);
    peakImages = Math.max(peakImages, count);
    peakBytes = Math.max(peakBytes, words * 4);
  },

  limits(calls, passes, emitted, events, reads, depth) {
    candidate = { calls, passes, emitted, events, reads, depth, pools: [] };
  },
  reserve(i, cost) {
    assert.equal(i, candidate.pools.length);
    candidate.pools.push(Number(cost));
  },
  selected() {
    selection = candidate;
    assert(selection.reads + sum(selection.pools) <= 8192);
  },
  installed(restart) {
    if (restart) carry = 0;
    active = selection;
  },
  begin(pending) {
    assert(!block && active);
    assert.equal(pending, carry);
    block = { calls: 0, passes: 0, emitted: 0, events: 0, depth: 0, dispatched: 0, pools: [] };
  },
  query(calls, passes, emitted, events, depth) {
    block.calls += calls;
    block.passes += passes;
    block.emitted += emitted;
    block.events += events;
    block.depth = Math.max(block.depth, depth);
  },
  followers(i, reads) {
    assert.equal(i, block.pools.length);
    assert(reads >= 0 && reads <= active.pools[i], `pool ${i}: ${reads} > ${active.pools[i]}`);
    block.pools.push(reads);
  },
  dispatch() { block.dispatched++; },
  end(fresh, pending, reads) {
    block.reads = reads;
    for (const key of ['calls', 'passes', 'emitted', 'events', 'depth', 'reads']) {
      assert(block[key] >= 0 && block[key] <= active[key], `${key}: ${block[key]} > ${active[key]}`);
    }
    assert.equal(block.pools.length, active.pools.length);
    assert(fresh <= block.events && pending <= fresh && fresh <= 256);
    assert.equal(block.dispatched, carry + fresh - pending);
    assert(block.dispatched <= 512 && reads + sum(block.pools) <= 8192);
    if (active.reads === 8120 && sum(active.pools) > 0) {
      saturated.push(sum(block.pools));
    }
    if (carry && fresh > pending) mixed++;
    if (fresh === 128) {
      assert.equal(active.events, 256);
      assert.equal(block.events, 128);
    }
    peakDispatch = Math.max(peakDispatch, block.dispatched);
    windows++;
    carry = pending;
    block = undefined;
  },
};

function instantiate(module, work) {
  return new WebAssembly.Instance(module, { work, spectest: { print_char: assert.fail },
    'moonbit:ffi': { make_closure: (fn, closure) => fn.bind(null, closure) } }).exports;
}

function checkRetention(module) {
  let images = 0, size;
  const h = instantiate(module, { ...work, census(count, words, collision) {
    assert(!collision && count === 1 && words > 0);
    size ??= words;
    assert.equal(words, size);
    images++;
  } });
  assert(h.sample_store_init(48000) && h.player_init(128));
  const scores = host(h);
  for (let i = 0; i <= 8 * 131; i++) {
    const text = tourScore(i);
    assert.equal(scores.publish(JSON.stringify({ schema: 2, text }), true), null);
    assert.equal(scores.decide(), 'accepted');
    assert.equal(images, i + 1);
    assert.equal(h.player_base(), i % 131 + 1);
    assert(h.player_process());
  }
  console.log(`ok ${images} restarts: one live image of ${size * 4} bytes at each grant`);
}

function run(module, counted = false) {
  const h = instantiate(module, work);
  const counters = Object.entries(h).filter(([name]) => name.startsWith('alloc:'));
  assert.equal(counters.length > 0, counted);
  const pcm = [];
  transitions({ ...h, player_process() {
    const ok = h.player_process();
    pcm.push(h.player_sample_position(), h.player_bpm(), h.player_state());
    for (let i = 0; i < 128; i++) pcm.push(h.player_left_sample(i), h.player_right_sample(i));
    return ok;
  } }, (label, action) => {
    candidate = undefined;
    for (const [, c] of counters) c.value = 0n;
    const result = action();
    assert.deepEqual(counters.filter(([, c]) => c.value).map(([name]) => name), [], label);
    if (candidate?.reads >= 8120) cuts.push([candidate.reads + sum(candidate.pools), result]);
    return result;
  });
  return pcm;
}

mkdirSync('.amp/in/orb-backup', { recursive: true });
const root = mkdtempSync('.amp/in/orb-backup/score-work-');
try {
  const expected = run(new WebAssembly.Module(readFileSync(wasm)));
  assert.deepEqual(run(new WebAssembly.Module(readFileSync(process.argv[2])), true), expected);
  console.log('ok shared player: zero allocations on decisions, pause, play and replay; carry survives slot reuse');
  const measured = instrument(root);
  assert.deepEqual(run(measured), expected);
  assert(!block && mixed === 7 && peakDispatch === 128);
  assert.deepEqual(saturated, [71, 72], 'old followers consume the full reserved remainder');
  assert.deepEqual(cuts, [[8193, 'evaluation-limit'], [8122, 'accepted'],
    [8191, 'accepted'], [8120, 'accepted'], [8192, 'accepted'],
    [8120, 'accepted'], [8193, 'evaluation-limit'], [8120, 'accepted']]);
  console.log(`ok ${windows} measured windows, ${mixed} with carry + fresh dispatch, reservations 8191/8192/8193`);
  assert(peakImages > 1 && peakBytes > 0);
  console.log(`ok live image peaks: ${peakImages} slots, ${peakBytes} bytes`);
  checkRetention(measured);
} finally { rmSync(root, { recursive: true }); }
