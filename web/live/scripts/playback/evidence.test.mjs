import assert from 'node:assert/strict';
import test from 'node:test';
import { blocks, correlate, timing, processName, scriptName } from './evidence.mjs';
import { firstUse, firstUses, headroom, overlaps, trials } from './pilot.mjs';
import { serviceWindows, sessionBlocks, workload } from './sustained.mjs';
import { reconcile } from './stress.mjs';
import { Blocks, record, EDIT, APPLIED, SUBMIT, COMPILE, PUBLISHED, PROBLEM, EXPIRED, SUPERSEDED, DELIVER, STOP } from './record.mjs';

test('steady and transition tails exclude initial work and gaps between decisions', () => {
  const start = 8, end = start + workload.skip + workload.steady;
  const callbacks = Array.from({ length: end + 2000 }, () => ({ dur: 9000 }));
  const requests = [], changes = [];
  function decision(block, restart, code, dur) {
    callbacks[block].dur = dur;
    changes.push({ block, code });
    requests.push({ run: 0, id: changes.length, restart, delivery: code === 2 ? 'restart-required' : 'accepted', decision: changes.at(-1) });
  }
  decision(start, true, 1, 8000);
  for (let i = 0; i < workload.steady; i++) callbacks[end - 1 - i].dur = i + 1;
  for (let i = 0; i < workload.repetitions; i++) {
    decision(end + i * 6, false, 1, 123);
    decision(end + i * 6 + 2, false, 2, 234);
    decision(end + i * 6 + 4, true, 1, 345);
  }
  const measure = () => serviceWindows(sessionBlocks({ audio: { frames: 128, changes }, requests }), callbacks, 32000);
  const windows = measure();
  assert.equal(windows.steady.p99Us, 9900);
  assert.equal(windows.steady.p999Us, 9990);
  assert.equal(windows.steady.above100, 6000);
  assert.deepEqual([windows.replace.maxUs, windows.restartRequired.maxUs, windows.restart.maxUs], [123, 234, 345]);
  assert.equal(windows.replace.p999Us, null);
  requests[2].delivery = 'accepted';
  assert.throws(measure);
});

test('pilot randomization preserves every matched control exactly once', () => {
  for (const engine of ['chromium', 'firefox', 'webkit']) {
    const matrix = seed => trials(engine, 'E4', 'E4 E4', seed).map(t => `${t.name}:${t.recorded}:${t.traced}`);
    const first = matrix(570);
    assert.deepEqual(first, matrix(570));
    assert.notDeepEqual(first, matrix(571));
    assert.deepEqual(first.toSorted(), matrix(571).toSorted());
    assert.equal(first.length, engine === 'chromium' ? 32 : 16);
    assert.equal(new Set(first).size, first.length);
  }
});

test('each first-use round has the same controls, with varying order', () => {
  const rounds = firstUses(610, 30);
  assert.deepEqual(rounds, firstUses(610, 30));
  const names = ['effect', 'instrument', 'rest', 'sample', 'signal', 'tone'];
  for (let i = 0; i < 30; i++) {
    assert.deepEqual(rounds.filter(t => t.round === i).map(t => t.name).sort(), names);
  }
  assert.deepEqual([...new Set(rounds.filter((_, i) => i % 6 === 0).map(t => t.name))].sort(), names);
});

test('onsets join by rendered time even across a frame jump and a sub-block dispatch', () => {
  const audio = { firstFrame: 256, frames: 128, changes: [{ block: 2 }], gaps: [{ block: 346, frame: 50048 }] };
  const calls = Array.from({ length: 600 }, (_, i) => ({ dur: i + 1 }));
  const observed = { onsets: [512, 50116, 72166], signals: 0 };
  const measure = (name, obs) => firstUse(name, audio, calls, obs, 44100);
  const { target, repeat } = measure('tone', observed);
  assert.deepEqual(target, { block: 346, frame: 50116, elapsedUs: 347, cpuUs: null });
  assert.equal(repeat.block, 518);
  assert.throws(() => measure('signal', observed), /follower/);
  assert.throws(() => measure('rest', observed), /misplaced/);
  assert.throws(() => measure('tone', { onsets: [512, 50115] }), /misplaced/);
  const pending = { loading: ['piano_c4'] };
  const ready = { loading: [], failed: [], overLimit: [], time: 1 };
  const sample = status => measure('sample', { ...observed, bank: [pending, status] });
  assert.deepEqual(sample(ready).target, target);
  assert.throws(() => sample({ ...ready, time: 1.5 }), /not ready/);
  assert.throws(() => sample({ ...ready, failed: [{ name: 'piano_c4' }] }), /not ready/);
});

test('headroom separates startup, transition and adjacent overruns without guessing release decisions', () => {
  const callbacks = [4001, 4002, 2400, 3200, 4000, 4003, 4004, 4005, 4006].map(dur => ({ dur }));
  const audio = { changes: [{ block: 1 }, { block: 7 }] };
  const { groups, overruns, longestOverrun } = headroom(callbacks, audio, 32000);
  assert.equal(longestOverrun, 4);
  assert.deepEqual(overruns.map(e => e.streak), [1, 2, 1, 2, 3, 4]);
  assert.deepEqual(groups.playing, { count: 6, maxUs: 4006, above60: 5, above80: 4, above100: 3, longestOverrun: 2 });
  assert.equal(groups.start.maxUs, 4002);
  assert.equal(groups.transition.maxUs, 4005);
  assert.equal(groups.beforeStart.maxUs, 4001);
  assert.deepEqual(overruns.map(e => e.block), [0, 1, 5, 6, 7, 8]);
  assert.equal(overruns[0].cpuUs, null);
  const release = headroom(callbacks, null, 32000);
  assert.deepEqual(Object.keys(release.groups), ['unmapped']);
  assert.equal(release.groups.unmapped.longestOverrun, 4);
});

test('diagnostics only count overlapping intervals on the worklet thread', () => {
  const callback = { pid: 1, tid: 2, ts: 100, dur: 30 };
  const lazy = { ...callback, name: 'wasm.CompileLazy' };
  assert.deepEqual(overlaps([callback], [lazy, { ...lazy, tid: 3 }, { ...lazy, pid: 3 },
    { ...lazy, ts: 70 }, { ...lazy, ts: 130 }, { ...lazy, name: 'MinorGC', ts: 71 }]),
  [{ block: 0, counts: { 'wasm.CompileLazy': 1, MinorGC: 1 } }]);
  assert.throws(() => overlaps([callback], [{ ...lazy, dur: undefined }]));
});

function finish(log) {
  assert.equal(log.words[0], 0);
  log.finish(128);
  return Array.from(log.words.slice(0, 8 + 6 * log.size));
}

test('sparse logs recover dense decisions and discontinuities across 32-bit frame rollover', () => {
  for (let seed = 1; seed <= 100; seed++) {
    const log = new Blocks(new Uint32Array(8 + 6 * 512));
    const changes = [], gaps = [];
    let frame = 2 ** 32 - seed * 128, state = seed;
    for (let block = 0; block < 512; block++) {
      state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
      if (block && state % 13 === 0) {
        gaps.push({ block, expected: frame, frame: frame + 384 });
        frame += 384;
      }
      if (state % 7 === 0) {
        const id = block + 1, code = 1 + state % 6;
        log.decision(id, code, seed);
        changes.push({ block, frame, id, code, run: seed });
      }
      log.end(frame, 128);
      frame += 128;
    }
    const result = blocks(finish(log));
    assert.deepEqual(result.changes, changes);
    assert.deepEqual(result.gaps, gaps);
    assert.equal(log.size, new Set([0, ...changes.map(c => c.block), ...gaps.map(g => g.block)]).size);
  }
});

test('a full log loses evidence, never blocks rendering or overwrites a decision', () => {
  const log = new Blocks(new Uint32Array(14));
  log.decision(1, 1, 0);
  log.end(3456, 128);
  log.decision(2, 2, 0);
  log.end(3584, 128);
  assert.equal(log.words[12], 1);
  assert.throws(() => blocks(finish(log)), /overflow/);
});

function events(...rows) {
  const words = new Uint32Array(1 + 4 * rows.length);
  for (const row of rows) record(words, ...row);
  return [...words];
}

test('burst histories agree with an independent one-writer, latest-wins mailbox', () => {
  for (let width = 1; width <= 64; width++) {
    const main = [], compiler = [], log = new Blocks(new Uint32Array(128));
    const actions = [['restart', 'good', 'accepted'], ['update', 'bad', 'problem']];
    let id = 0, frame = 0, accepted = 0;
    for (const [method, text] of actions) {
      let busy, next;
      for (let i = 0; i < width; i++) {
        main.push([SUBMIT, 0, ++id, +(method === 'restart')]);
        if (!busy) busy = id;
        else {
          if (next) main.push([SUPERSEDED, 0, next]);
          next = id;
        }
      }
      for (const request of [busy, next].filter(Boolean)) {
        compiler.push([COMPILE, 0, request]);
        if (text === 'good') {
          compiler.push([PUBLISHED, 0, request]);
          log.decision(request, 1, 0);
          log.end(frame, 128);
          frame += 128;
          accepted++;
          main.push([DELIVER, 0, request, 1]);
        } else {
          compiler.push([PROBLEM, 0, request]);
          main.push([DELIVER, 0, request, 4]);
        }
      }
    }
    const logs = { main: events(...main), compiler: events(...compiler), draft: events(), worklet: finish(log) };
    const check = () => reconcile(logs, { width, rounds: 1, actions });
    const result = check();
    assert.deepEqual([result.accepted, result.problems, result.superseded], [accepted, accepted, id - 2 * accepted]);
    logs.main[4] = 0;
    assert.throws(check, /false !== true/);
    logs.main[4] = 1;
    logs.worklet[12] = id;
    assert.throws(check, /publication order/);
  }
});

function history() {
  const log = new Blocks(new Uint32Array(64));
  log.decision(1, 1, 0);
  log.end(384, 128);
  log.decision(4, 3, 0);
  log.end(512, 128);
  log.decision(1, 2, 1);
  log.end(896, 128);
  return {
    main: events([EDIT, 0, 1], [EDIT, 0, 2], [SUBMIT, 0, 1, 1], [SUBMIT, 0, 2], [SUPERSEDED, 0, 2],
      [SUBMIT, 0, 3], [DELIVER, 0, 3, 4], [SUBMIT, 0, 4], [SUBMIT, 0, 5], [SUBMIT, 0, 6], [STOP, 0, 6],
      [SUBMIT, 1, 1], [DELIVER, 1, 1, 2]),
    draft: events([APPLIED, 0, 1], [APPLIED, 0, 2]),
    compiler: events([COMPILE, 0, 1], [PUBLISHED, 0, 1], [COMPILE, 0, 3], [PROBLEM, 0, 3],
      [COMPILE, 0, 4], [PUBLISHED, 0, 4], [EXPIRED, 0, 5], [COMPILE, 1, 1], [PUBLISHED, 1, 1]),
    worklet: finish(log),
  };
}

test('run fencing distinguishes an undelivered acceptance, expiry, refusal and supersession', () => {
  const { requests } = correlate(history());
  assert.deepEqual(requests.map(r => [r.compilation, r.decision?.code, r.delivery]), [
    ['published', 1, undefined], [undefined, undefined, 'superseded'], ['problem', undefined, 'problem'],
    ['published', 3, undefined], ['expired', undefined, undefined], ['cancelled', undefined, undefined],
    ['published', 2, 'restart-required'],
  ]);
  for (const corrupt of [h => h.main.pop(), h => h.draft[7] = 1, h => h.compiler.pop(),
    h => h.worklet[12]++, h => h.worklet[5]++, h => h.worklet[6]++, h => h.worklet[2]++,
    h => h.main[h.main.length - 1] = 1, h => h.worklet[23] = 0]) {
    const data = history();
    corrupt(data);
    assert.throws(() => correlate(data));
  }
});

test('trace order is irrelevant; missing, duplicate or ambiguous intervals cannot give an upper bound', () => {
  const audio = { count: 100, ports: 1, changes: [{ block: 1 }, { block: 48 }] };
  const event = (name, ts, dur) => ({ name, pid: 2, tid: 7, ts, dur });
  const trace = [event('processor.port.onmessage', 0, 4)];
  for (let i = 0; i < audio.count; i++) {
    const ts = (i + 1) * 100;
    trace.push(event(processName, ts, i === 48 ? 80 : 30), event(scriptName, ts + 1, 20), event('process', ts + 2, 10));
  }
  const measure = events => timing({ events, lost: false }, audio);
  const result = measure(trace);
  assert.deepEqual(measure(trace.toReversed()), result);
  assert.equal(result.decisions[1].upperBoundUs, 80);
  assert.equal(result.decisions[1].callbackDeltaUs, 50);
  assert.equal(result.decisions[0].callbackDeltaUs, null);
  assert.throws(() => timing({ events: trace, lost: true }, audio));
  for (const corrupt of [t => t.shift(), t => t.pop(), t => t[1] = t[4], t => t[2].tid++,
    t => t[3].dur = 35, t => t.splice(1, 3), t => t[2].dur = null]) {
    const broken = structuredClone(trace);
    corrupt(broken);
    assert.throws(() => measure(broken));
  }
});
