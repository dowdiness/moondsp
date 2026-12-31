// The work of each block stays within what was counted when its score was taken, also while
// notes of earlier scores ring out. It is counted in a copy of the sources with probes in it.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { transitions } from './transitions.mjs';

const wasm = '_build/wasm-gc/release/build/dowdiness/moondsp-browser/moondsp-browser.wasm';

function instrument(root) {
  for (const name of ['moon.mod', 'moon.pkg', 'moondsp.mbt', 'browser', 'internal', 'control', 'dsp',
    'engine', 'rhythm', 'graph', 'identity', 'instrument', 'mini', 'pattern', 'pitch', 'player', 'random', 'scheduler', 'score', 'song', 'timeline',
    'meter', 'palette', 'presets', 'sound_bank', 'time', 'transport', 'trig', 'voice', 'harmony', 'codec', 'render', 'sample_files', 'step_score']) {
    cpSync(name, join(root, name), { recursive: true });
  }
  symlinkSync(resolve('.mooncakes'), join(root, '.mooncakes'), 'dir');
  writeFileSync(join(root, 'moon.work'), 'members = [ ".", "./browser" ]\n');
  function hook(file, anchor, code) {
    const path = join(root, file + '.mbt');
    const source = readFileSync(path, 'utf8');
    assert.equal(source.split(anchor).length, 2, `expected one ${anchor} in ${file}`);
    writeFileSync(path, source.replace(anchor, () => code));
  }
  const core = 'internal/score_program/internal/core/';
  writeFileSync(join(root, core + 'probe.mbt'), `
fn count_query(a : Int, b : Int, c : Int, d : Int, e : Int) -> Unit = "work" "query"
fn limits(a : Int, b : Int, c : Int, d : Int, e : Int, f : Int) -> Unit = "work" "limits"
pub fn report_limits(p : Program) -> Unit {
  let w = p.image
  let m = MeasuredRow(p.playable_words)
  limits(m.node_visits(w), m.note_visits(w), m.notes_made(w), m.notes(w), m.onset_reads(w), m.depth(w))
}
let comparisons : Ref[Int] = Ref(0)
`);
  hook(core + 'part_cursor', 'query.lap = cursor.lap', `query.lap = cursor.lap
    count_query(query.node_visits, query.note_visits, query.notes_made, query.note_count, query.deepest_visit)`);
  // Looking for the step of a control counts as reads, looking for that of a note does not.
  hook(core + 'score_time', 'while lo < hi {', 'while lo < hi { comparisons.val += 1');
  hook(core + 'control_reader', 'let step = step_at(time, image, ends, count, self.side)', `comparisons.val = 0
        let step = step_at(time, image, ends, count, self.side)
        self.visits += comparisons.val`);
  hook('internal/score_program/read/read', '  onset_reads,', '  onset_reads, control_visits, report_limits,');
  // VoicePool is push-only and retains no follower references by construction.
  writeFileSync(join(root, 'scheduler/probe.mbt'), `
fn reserve(i : Int, work : Int64) -> Unit = "work" "reserve"
fn installed(restart : Bool) -> Unit = "work" "installed"
fn followers(i : Int, reads : Int) -> Unit = "work" "followers"
fn dispatch_attempt() -> Unit = "work" "dispatch"
fn begin_block(carry : Int) -> Unit = "work" "begin"
fn end_block(fresh : Int, carry : Int, reads : Int) -> Unit = "work" "end"
`);
  hook('scheduler/compiled', `let mut sum = @read.onset_reads(program).to_int64()
  for pool in self.pools {`, `@read.report_limits(program)
  let mut sum = @read.onset_reads(program).to_int64()
  for i, pool in self.pools {
    reserve(i, @read.reserved_reads(pool.reservation))`);
  hook('scheduler/exchange', '  exchange.install(entries)\n', '  exchange.install(entries)\n  installed(false)\n');
  hook('scheduler/transport_facade', '  @session.restart(self.source)\n', `  @session.restart(self.source)
  let program = @session.program(self.source)
  @read.report_limits(program)
  for i, pool in owner.compiled.pools {
    reserve(i, pool.notes.length().to_int64() * @read.most_follower_reads(program, i).to_int64())
  }
  installed(true)
`);
  const render = 'scheduler/compiled_render';
  hook(render, 'let row = c.rows[index]', 'dispatch_attempt()\n  let row = c.rows[index]');
  hook(render, 'if update_controls {', `begin_block(c.carried)
  if update_controls {`);
  hook(render, `for pool in c.pools {
      self.push_pool_follows(pool)
    }`, `for i, pool in c.pools {
      let before = @read.control_visits(c.control_reader)
      self.push_pool_follows(pool)
      followers(i, @read.control_visits(c.control_reader) - before)
    }`);
  hook(render, 'self.start_carried()', `let onset_start = @read.control_visits(c.control_reader)
  self.start_carried()`);
  hook(render, 'self.retire_idle_rows()', `end_block(count, c.carried, @read.control_visits(c.control_reader) - onset_start)
  self.retire_idle_rows()`);
  execFileSync('moon', ['build', 'browser', '--target', 'wasm-gc', '--release', '--deny-warn'],
    { cwd: root, stdio: 'inherit' });
  return new WebAssembly.Module(readFileSync(join(root, wasm)));
}

// What was counted for the score that was asked for last, and for the one that plays.
let candidate, active, block;
let carry = 0, windows = 0, mixed = 0, peakDispatch = 0;
const saturated = [];
const cuts = [];
const sum = values => values.reduce((a, b) => a + b, 0);
const work = {
  limits(calls, passes, emitted, events, reads, depth) {
    candidate = { calls, passes, emitted, events, reads, depth, pools: [] };
  },
  reserve(i, cost) {
    assert.equal(i, candidate.pools.length);
    candidate.pools.push(Number(cost));
  },
  installed(restart) {
    if (restart) carry = 0;
    active = candidate;
    assert(active.reads + sum(active.pools) <= 8192);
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

function run(module) {
  const h = new WebAssembly.Instance(module, { work, spectest: { print_char: assert.fail },
    'moonbit:ffi': { make_closure: (fn, closure) => fn.bind(null, closure) } }).exports;
  const pcm = [];
  transitions({ ...h, player_process() {
    const ok = h.player_process();
    pcm.push(h.player_sample_position(), h.player_bpm(), h.player_state());
    for (let i = 0; i < 128; i++) pcm.push(h.player_left_sample(i), h.player_right_sample(i));
    return ok;
  }, score_take(...args) {
    candidate = undefined;
    const answer = h.score_take(...args);
    if (candidate?.reads >= 8120) cuts.push([candidate.reads + sum(candidate.pools), answer === 0]);
    return answer;
  } });
  return pcm;
}

mkdirSync('.amp/in/orb-backup', { recursive: true });
const root = mkdtempSync('.amp/in/orb-backup/score-work-');
try {
  execFileSync('moon', ['build', 'browser', '--target', 'wasm-gc', '--release'], { stdio: 'inherit' });
  const expected = run(new WebAssembly.Module(readFileSync(wasm)));
  assert.equal(windows, 0, 'the program that ships has no probes');
  assert.deepEqual(run(instrument(root)), expected);
  assert(!block);
  assert(mixed === 4 && peakDispatch === 128);
  assert.deepEqual(saturated, [71, 72], 'old followers consume the full reserved remainder');
  assert.deepEqual(cuts, [[8193, false], [8122, true], [8191, true], [8120, true], [8192, true],
    [8120, true], [8193, false], [8120, true]]);
  console.log(`ok ${windows} measured windows, ${mixed} with carry + fresh dispatch, reservations 8191/8192/8193`);
} finally { rmSync(root, { recursive: true }); }
