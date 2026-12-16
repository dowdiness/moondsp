import assert from 'node:assert/strict';
import { DecisionMismatch } from './evidence.mjs';

// Leave initial graph, sample load and first dispatch outside the steady window.
export const workload = {
  skip: 512, steady: 10000, repetitions: 300,
  pattern: 'note("C4 E4 A4 F4").fast(2)',
  changed: 'note("C4 F4 A4 F4").fast(2)',
  song: 'song(section("a",4,note("C4")),part("p","a"))',
};

// Runs in the page. Submit the next request only after delivery. This exercises
// the session and compiler worker, not editor debounce or compilation overload.
export async function playSession({ skip, steady, repetitions, pattern, changed, song }) {
  const done = Promise.withResolvers();
  const timer = setTimeout(() => done.reject(Error('Playback stalled')), 90000);
  let id = 0;
  const input = text => ({ wire: JSON.stringify({ schema: 2, text }) });
  const actions = [['update', input(changed)], ['update', input(song)], ['restart', input(pattern)]];
  function next() {
    if (id === repetitions * actions.length + 1) return done.resolve();
    const [command, score] = actions[(id - 1) % actions.length];
    session[command]({ value: ++id }, score);
  }
  const opened = await window.capture.engine.openSession(event => {
    if (event.kind === 'status') {
      if (id === 1 && event.samplePosition >= (skip + steady) * 128) next();
    } else if (event.kind === 'receipt') {
      if (event.receipt.id.value !== id || event.receipt.state !== 'Playing' || event.receipt.rejectedCount) {
        done.resolve({ expected: id, receipt: event.receipt });
      } else if (id !== 1) next();
    } else if (event.kind !== 'samples') done.reject(Error(JSON.stringify(event)));
  });
  if (opened.kind !== 'opened') throw Error(opened.kind);
  const { session } = opened;
  session.restart({ value: ++id }, input(pattern));
  const unexpectedReceipt = await done.promise;
  clearTimeout(timer);
  const ctx = window.measuredContext;
  await ctx.suspend();
  return { sampleRate: ctx.sampleRate, underruns: ctx.playbackStats?.underrunEvents ?? null, unexpectedReceipt };
}

export const limits = { p99Percent: 60, steadyP999Percent: 80 };

export function sessionBlocks({ audio, requests }) {
  const { skip, steady, repetitions } = workload;
  assert.equal(audio.frames, 128);
  const groups = { start: [], replace: [], restartRequired: [], restart: [] };
  let previous = -1;
  for (const [i, r] of requests.entries()) {
    const kind = i === 0 ? 'start' : ['replace', 'restartRequired', 'restart'][(i - 1) % 3];
    assert.equal(r.run, 0, 'unexpected session change');
    assert.equal(r.id, i + 1);
    assert.equal(r.restart, kind === 'restart' || kind === 'start');
    assert(r.delivery, 'missing live outcome');
    if (r.delivery !== (kind === 'restartRequired' ? 'restart-required' : 'accepted')) {
      throw new DecisionMismatch(`${kind} request ${r.id}: ${r.delivery}`);
    }
    assert(r.decision.block > previous, 'out-of-order decision');
    previous = r.decision.block;
    groups[kind].push(previous);
  }
  assert.equal(requests.length, 1 + repetitions * 3, 'incomplete request sequence');
  const start = groups.start[0];
  assert(groups.replace[0] >= start + skip + steady, 'short steady window');
  return { ...groups, steady: Array.from({ length: steady }, (_, i) => start + skip + i) };
}

export function serviceWindows(groups, callbacks, rate) {
  return Object.fromEntries(Object.entries(groups).map(([name, blocks]) => {
    const durations = blocks.map(b => callbacks[b].dur).sort((a, b) => a - b);
    const quantile = p => durations[Math.ceil(p * blocks.length) - 1];
    const above = percent => durations.filter(us => us * rate > 128 * 10_000 * percent).length;
    return [name, { count: blocks.length, maxUs: durations.at(-1),
      p99Us: blocks.length >= 100 ? quantile(0.99) : null,
      p999Us: blocks.length >= 1000 ? quantile(0.999) : null,
      above60: above(limits.p99Percent), above80: above(limits.steadyP999Percent), above100: above(100) }];
  }));
}
