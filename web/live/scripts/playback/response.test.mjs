import assert from 'node:assert/strict';
import test from 'node:test';
import { editsFor, p95, patternHits, renderBound, responseSchedule } from './response.mjs';
import { evaluate, planFor, planId } from './qualification.mjs';
import { processName, scriptName } from './evidence.mjs';
import { APPLIED, Blocks, COMPILE, DELIVER, EDIT, PUBLISHED, SUBMIT, record } from './record.mjs';

test('interval p95 encloses every realization, and missing data cannot earn a pass', () => {
  let seed = 570;
  const next = n => (seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0) % n;
  for (let i = 0; i < 1000; i++) {
    const samples = Array.from({ length: 1 + next(120) }, () => next(20000) + 1000);
    const ranges = samples.map(x => [x - next(1000), x + next(1000)]);
    const actual = samples.sort((a, b) => a - b)[Math.ceil(samples.length * 95 / 100) - 1];
    const { bounds: [lo, hi], kind } = p95(ranges, null);
    assert.equal(kind, 'inconclusive');
    assert(lo <= actual && actual <= hi);
    assert.equal(p95(ranges, hi).kind, 'pass');
    assert.equal(p95(ranges.reverse(), lo - 1).kind, 'fail');
    if (lo < hi) assert.equal(p95(ranges, lo).kind, 'inconclusive');
    ranges[next(ranges.length)] = null;
    assert.notEqual(p95(ranges, hi).kind, 'pass');
  }
  assert.equal(p95([null, [51, 52]], 50).kind, 'fail');
  assert.equal(p95([null, ...Array(19).fill([50, 50])], 50).kind, 'inconclusive');
});

test('only a later playing block bounds output copy, independent of clock origin', () => {
  for (const origin of [0, 2 ** 40]) {
    const status = (state, frame) => ({ kind: 'status', args: [state, frame], us: origin + frame });
    const bound = following => renderBound({ us: origin }, { us: origin + 2 },
      { args: [3, 'accepted', 'Playing', 4096], us: origin + 100 }, following, 128);
    assert.equal(bound([status('Playing', 4224), status('Paused', 4352)]), null);
    assert.deepEqual(bound([status('Playing', 4352)]), [2, 4352]);
  }
});

const design = responseSchedule('song(note("E4"))');
test('paired edits change one character in both directions with both methods', () => {
  const cases = [0, 1].map(i => editsFor(design.workload, i));
  for (const [i, e] of cases[0].entries()) {
    assert.equal(cases[1][i].target, e.target);
    assert.notEqual(cases[1][i].method, e.method);
  }
  for (const edits of cases) {
    const source = { ...design.workload };
    for (const { material, method, change, target } of edits) {
      const text = source[material];
      assert.equal(change.to - change.from, method === 'single' ? 1 : text.length);
      assert.equal(text.slice(0, change.from) + change.insert + text.slice(change.to), target);
      assert.equal([...text].filter((c, i) => c !== target[i]).length, 1);
      source[material] = target;
    }
  }
  assert.deepEqual(patternHits(48000, 61, 96000, 100000), []);
  assert.deepEqual(patternHits(48000, 61, 100000, 112001), [[0, 61], [12000, 61]]);
});

// One paused block, no new onset on resume. Receipts precede callback ends.
function fixture(plan) {
  const main = new Uint32Array(512), draft = new Uint32Array(512), compiler = new Uint32Array(512);
  const worklet = new Uint32Array(8 + 19 * 6), audio = new Blocks(worklet);
  const events = [], trace = [], marks = [];
  let us = 0, id = 0, revision = 0;
  function mark(kind, ...args) {
    const index = events.length;
    marks.push([`playback:${index}`, ++us]);
    events.push({ index, kind, args, us });
  }
  function block() {
    for (const name of [processName, scriptName, 'process']) trace.push({ name, pid: 1, tid: 2, ts: us, dur: 3 });
    audio.end(audio.count * 128, 128);
    us += 4;
  }
  function change() {
    record(main, EDIT, 0, ++revision);
    record(draft, APPLIED, 0, revision);
  }
  function send(op, code = 1) {
    const transport = op === 'play' || op === 'pause';
    mark('send', ++id, op, transport ? null : [1, revision]);
    if (transport) {
      audio.ports++;
      trace.push({ name: 'node.port.onmessage', pid: 1, tid: 2, ts: us, dur: 1 });
    } else {
      record(main, SUBMIT, 0, id, +(op === 'restart'));
      record(compiler, COMPILE, 0, id);
      record(compiler, PUBLISHED, 0, id, 17);
      audio.decision(id, code, 0);
    }
    record(main, DELIVER, 0, id, code);
    mark('receipt', id, code === 1 ? 'accepted' : 'restart-required', op === 'pause' ? 'Paused' : 'Playing',
      op === 'restart' ? 0 : transport ? 256 : (audio.count - (id > 13 ? 12 : 1)) * 128);
    block();
    if (id === 1 || id === 3) { block(); mark('status', 'Playing', id === 1 ? 256 : 512); }
  }
  change(); mark('click'); mark('ready'); send('restart');
  mark('click'); send('pause'); mark('click'); send('play');
  for (let i = 0; i < 17; i++) {
    change(); mark('edit'); mark('dispatched'); mark('confirmed', [1, revision]); mark('timer', [1, revision]);
    send('update', i === 8 ? 2 : 1); mark('settled', [1, revision]);
    if (i === 8) send('restart');
  }
  audio.finish(128);
  const words = a => [...a.slice(0, 1 + 4 * a[0])];
  const { engine, mode, version, args, sampleRate } = plan;
  return { trial: 0, campaign: planId(plan), engine, mode, version, args, sampleRate, events,
    timeline: { events: trace, marks, lost: false }, hits: [[0, 60]],
    ring: { written: 1, overwritten: 0, busy: 0, engineDropped: 0 },
    logs: { main: words(main), compiler: words(compiler), draft: words(draft), worklet: [...worklet] } };
}

test('a trace cannot fill a missing receipt, and a missing trace cannot erase a confirmed edit', () => {
  const plan = planFor('159', [], 48000, 'fixture', design);
  const c = fixture(plan);
  const result = () => evaluate(plan, trial => trial === 0 ? c : null);
  const good = result().trials[0];
  assert.equal(good.samples.length, 16);
  assert.equal(good.samples[0].workerUs, 17);
  assert(good.trace.startUs > good.start.receiptUs && good.trace.resumeUs > good.resume.receiptUs);
  assert.deepEqual(good.musical.firstOnsetFrames, Array(8).fill(null));
  c.timeline.lost = true;
  assert.deepEqual(result().trials[0].samples, good.samples);
  assert.match(result().trials[0].trace.missing, /trace loss/);
  c.hits[0][1]++;
  assert.equal(result().verdicts.musical.kind, 'fail');
  c.ring.busy++;
  assert.equal(result().verdicts.musical.kind, 'inconclusive');
  c.timeline.lost = false;
  c.events.find(e => e.kind === 'timer').args[0] = [2, 99];
  assert.equal(result().trials[0].samples, undefined);
  c.events = fixture(plan).events.filter(e => e.kind !== 'receipt');
  assert.equal(result().trials[0].samples, undefined);
});

test('edit comparisons pair within processes before ranking and require the whole roster', () => {
  const plan = planFor('159', [], 44100, 'fixture', design);
  const read = trial => {
    const c = fixture(plan);
    c.trial = trial;
    const edits = editsFor(plan.workload, trial);
    // Delay only one full edit. The slowest process must not set p95.
    const id = 4 + edits.findIndex(e => e.method === 'full');
    const start = c.events.findIndex(e => e.kind === 'send' && e.args[0] === id);
    for (const e of c.events.slice(start)) e.us += trial;
    for (let p = 1; p < c.logs.compiler.length; p += 4) {
      const id = c.logs.compiler[p + 2];
      if (c.logs.compiler[p] !== PUBLISHED || id < 4 || id > 11) continue;
      const full = edits[id - 4].method === 'full';
      c.logs.compiler[p + 3] = (full ? [10, 30, 110] : [20, 100, 0])[trial % 3];
    }
    return c;
  };
  const { edits } = evaluate(plan, read).verdicts;
  assert.deepEqual(edits.pattern.workerUs, { full: 30, single: 20, fullMinusSingle: -10, fullSlower: 10 });
  assert.deepEqual(edits.pattern.full.medianAdoptionP95Us.bounds, [4, 5]);
  assert.deepEqual(edits.pattern.full.worstAdoptionP95Us.bounds, [32, 33]);
  assert.deepEqual(edits.pattern.single.worstAdoptionP95Us.bounds, [4, 5]);
  assert.equal(evaluate(plan, n => n === 2 ? null : read(n)).verdicts.edits, undefined);
});
