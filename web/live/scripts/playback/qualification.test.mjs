import assert from 'node:assert/strict';
import test from 'node:test';
import { processName, scriptName } from './evidence.mjs';
import { Blocks, record, SUBMIT, COMPILE, PUBLISHED, DELIVER } from './record.mjs';
import { evaluate, planFor, planId } from './qualification.mjs';
import { playSession, serviceWindows } from './sustained.mjs';

const plan = planFor('159', ['--disable-audio-output'], 48000, 'fixture');

// Generate the four writer histories independently of the window classifier.
function capture() {
  const main = new Uint32Array(1 + 901 * 8), compiler = new Uint32Array(main.length);
  const audio = new Blocks(new Uint32Array(8 + 901 * 6));
  const events = [];
  function block(dur) {
    const ts = audio.count * 10000;
    for (const name of [processName, scriptName, 'process']) events.push({ name, pid: 1, tid: 2, ts, dur });
    audio.end(audio.count * 128, 128);
  }
  function send(restart, code, dur) {
    const id = audio.decisions + 1;
    record(main, SUBMIT, 0, id, +restart);
    record(compiler, COMPILE, 0, id);
    record(compiler, PUBLISHED, 0, id);
    audio.decision(id, code, 0);
    block(dur);
    record(main, DELIVER, 0, id, code);
  }
  send(true, 1, 5000);
  while (audio.count < 512) block(4000);
  for (let i = 0; i < 10000; i++) block(i < 10 ? 2200 : i < 100 ? 1700 : 1600);
  for (let i = 0; i < 300; i++) {
    send(false, 1, i < 3 ? 1700 : 1600);
    send(false, 2, 1100);
    send(true, 1, 900);
    block(4000);
  }
  audio.finish(128);
  const { engine, version, mode, sampleRate, args } = plan;
  return { trial: 0, campaign: planId(plan), engine, version, mode, sampleRate, args,
    logs: { main: [...main], compiler: [...compiler], worklet: [...audio.words], draft: [0] },
    timeline: { events, lost: false } };
}

test('one slow trial fails even when the pooled p99 passes and other trials are missing', () => {
  const good = capture();
  const all = evaluate(plan, trial => ({ ...good, trial }));
  assert(Object.values(all.verdicts).every(v => v.kind === 'pass' && v.evidence.length === 10));
  assert.equal(all.trials[0].underruns, null);
  assert.equal(all.trials[0].timings.overruns[0].cpuUs, null);
  const slow = capture();
  for (const block of [512 + 10, 10512 + 3 * 4]) slow.timeline.events[3 * block].dur = 2200;
  const partial = evaluate(plan, i => i === 0 ? slow : null).verdicts;
  assert.equal(partial.replace.kind, 'fail');
  assert.equal(partial.replace.witness.above60, 4);
  assert.equal(partial.steady.witness.above80, 11);
  assert.equal(partial.restart.kind, 'inconclusive');
  // The nine fast trials have no transition exceeding the threshold.
  for (let i = 0; i < 3; i++) {
    const offset = 3 * (10512 + 4 * i);
    for (const e of good.timeline.events.slice(offset, offset + 3)) e.dur = 900;
  }
  const full = evaluate(plan, trial => trial === 0 ? slow : { ...good, trial }).verdicts;
  assert.deepEqual(full.replace, partial.replace);
  assert.deepEqual(full.steady, partial.steady);
  assert.equal(full.restart.kind, 'pass');
  const reversed = new Map(plan.trials.map(i => [i, i ? { ...good, trial: i } : slow]).reverse());
  assert.deepEqual(evaluate(plan, i => reversed.get(i)).verdicts, full);
});

test('no trial can borrow a different ID, campaign, rate, build or diagnostic trace', () => {
  const good = capture();
  const other = planFor(plan.version, plan.args, plan.sampleRate, plan.build);
  const wrong = [null, good, { ...good, trial: 2, campaign: planId(other) },
    { ...good, trial: 3, sampleRate: 44100 }, { ...good, trial: 4, mode: 'memory' },
    { ...good, trial: 5, timeline: { ...good.timeline, details: [] } },
    { ...good, trial: 6, campaign: planId({ ...plan, build: 'different' }) },
    { ...good, trial: 7, args: [] }, { ...good, trial: 8, version: '160' },
    { ...good, trial: 9, logs: { ...good.logs, main: good.logs.main.slice(0, -1) } }];
  const results = evaluate(plan, i => wrong[i]).verdicts;
  assert(Object.values(results).every(v => v.kind === 'inconclusive' && v.missing.length === 10));
  assert.throws(() => evaluate({ ...plan, trials: [] }, () => good), /unexpected trials/);
  assert.throws(() => evaluate({ ...plan, limits: {} }, () => good), /unexpected limits/);
});

test('a lost trace leaves the decision evidence intact, including confirmed violations', () => {
  const c = capture();
  c.timeline.lost = true;
  const result = evaluate(plan, trial => ({ ...c, trial })).verdicts;
  assert.equal(result.decisions.kind, 'pass');
  assert.equal(result.steady.kind, 'inconclusive');
  c.logs.main[8] = 2;
  const check = () => evaluate(plan, i => i ? null : c).verdicts.decisions;
  assert.match(check().witness.reason, /receipt/);
  c.logs.main[8] = 1;
  c.logs.worklet[18] = 1;
  assert.match(check().witness.reason, /duplicate decision/);
});

test('an early rejected receipt survives suspension even without the rest of the trial', async () => {
  const c = capture();
  const receipt = { id: { value: 1 }, state: 'Empty', rejectedCount: 1 };
  let suspended = false;
  globalThis.window = {
    measuredContext: { sampleRate: 48000, suspend() { suspended = true; } },
    capture: { engine: { openSession: send => ({ kind: 'opened', session: {
      restart() { send({ kind: 'receipt', receipt }); },
    } }) } },
  };
  try {
    Object.assign(c, await playSession(plan.workload));
  } finally {
    delete globalThis.window;
  }
  assert(suspended);
  const audio = new Blocks(new Uint32Array(14));
  audio.decision(1, 4, 0);
  audio.end(0, 128);
  audio.finish(128);
  c.logs.worklet = [...audio.words];
  for (const key of ['main', 'compiler']) c.logs[key] = [2, ...c.logs[key].slice(1, 9)];
  c.logs.main[8] = 3;
  const { decisions, steady } = evaluate(plan, i => i ? null : c).verdicts;
  assert.match(decisions.witness.reason, /request 1.*Empty/);
  assert.equal(steady.kind, 'inconclusive');
});

test('integer exceedance counts agree with an independent nearest-rank oracle', () => {
  const exact = serviceWindows({ steady: [0, 1, 2, 3] },
    [2400, 2400.001, 3200, 3200.001].map(dur => ({ dur })), 32000).steady;
  assert.deepEqual([exact.above60, exact.above80], [3, 1]);
  let seed = 570;
  const next = () => seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
  for (const rate of [44100, 48000]) {
    for (let i = 0; i < 100; i++) {
      const n = 1000 + next() % 2000;
      const times = Array.from({ length: n }, () => next() % 1000);
      for (const [rank, fraction] of [[99, 0.6], [99.9, 0.8]]) {
        const boundary = 128e6 / rate * fraction;
        const excess = n - Math.ceil(n * rank / 100) + i % 3 - 1;
        const input = times.map((t, k) => k < excess ? Math.ceil(boundary) + 0.25 : t);
        const sorted = input.toSorted((a, b) => a - b);
        const indices = input.map((_, j) => j).reverse();
        const { steady } = serviceWindows({ steady: indices }, input.map(dur => ({ dur })), rate);
        const above = rank === 99 ? steady.above60 : steady.above80;
        assert.equal(above * (rank === 99 ? 100 : 1000) <= n, sorted[Math.ceil(n * rank / 100) - 1] <= boundary);
      }
    }
  }
});
