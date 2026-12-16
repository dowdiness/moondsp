import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { corpus } from '../../../../scripts/score_admission/corpus.mjs';
import { correlate, timing } from './evidence.mjs';
import { overlaps, trials } from './pilot.mjs';
import { workload } from './sustained.mjs';
import { retention } from './retention.mjs';

export const stressModes = ['edits', 'compile', 'adopt', 'pressure', 'memory', 'retention'];

function replace(text) {
  const { view } = window.capture;
  view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: text } });
}

async function edits(page) {
  await page.evaluate(replace, workload.pattern);
  await page.locator('#start').click();
  async function settle(status, text) {
    await page.waitForFunction(({ status, text }) => {
      const { editorDraft, playback, box } = window.capture;
      return editorDraft.channel.current && editorDraft.state().text === text &&
        playback.view().draftStatus === status && !playback.pending.size && !playback.debounce &&
        !playback.automaticInFlight && !playback.latestUnsent && !box.busy && !box.next;
    }, { status, text });
    const { currentSource, acceptedVersion, draftVersion } = await page.evaluate(() => window.capture.playback.view());
    if (status === 'accepted') {
      assert.equal(currentSource, text);
      assert.deepEqual(acceptedVersion, draftVersion);
    } else assert.notDeepEqual(acceptedVersion, draftVersion);
    return { currentSource, acceptedVersion };
  }
  await settle('accepted', workload.pattern);
  const schedule = await page.evaluate(async () => {
    const { view } = window.capture;
    const start = performance.now();
    let worstDelay = 0;
    for (let i = 0; i < 3000; i++) {
      const interval = i % 30 === 0 ? 320 : 16;
      const due = performance.now() + interval;
      await new Promise(resolve => setTimeout(resolve, interval));
      worstDelay = Math.max(worstDelay, performance.now() - due);
      const insert = i % 19 === 0 ? 'note(' : `note("${60 + i % 12}")`;
      view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert } });
    }
    return { worstDelay, elapsed: performance.now() - start };
  });
  const accepted = await settle('accepted', 'note("71")');
  for (const [status, text] of [['invalid', 'note('], ['restart-required', workload.song]]) {
    await page.evaluate(replace, text);
    assert.deepEqual(await settle(status, text), accepted);
  }
  return schedule;
}

async function overload(page) {
  const result = await page.evaluate(() => {
    const { view, editorDraft } = window.capture;
    for (let i = 0; i < 66; i++) {
      view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: `note("${i}")` } });
    }
    return { depth: window.capture.depth, stopped: editorDraft.channel.stopped,
      failure: editorDraft.failure?.message, current: editorDraft.channel.current };
  });
  assert.equal(result.depth, 64);
  assert(result.stopped && !result.current);
  assert.match(result.failure, /Reload to resynchronize/);
  await page.reload();
  await page.waitForFunction(() => window.capture.editorDraft?.channel.current);
  const units = await page.evaluate(() => {
    const { editorDraft } = window.capture;
    const insert = inserted => editorDraft.edit([{ from: 0, to: 0, inserted }]);
    insert(' '); // Occupy the worker. The next edit fills the queue by size alone.
    insert(' '.repeat(1048575));
    if (editorDraft.channel.stopped) throw Error('Refused the exact unit limit');
    insert(' ');
    return { peak: window.capture.units, failure: editorDraft.failure?.message };
  });
  assert.equal(units.peak, 1048576);
  assert.equal(units.failure, result.failure);
  await page.reload();
  await page.locator('#start:enabled').waitFor();
  await page.evaluate(replace, workload.pattern);
  await page.locator('#start').click();
  await page.waitForFunction(text => window.capture.playback.view().currentSource === text, workload.pattern);
  return { ...result, units: units.peak };
}

// A batch starts only after both compiler release and the last delivery.
// Synchronous sends within it cannot interleave with a compiler message.
async function session({ actions, rounds, width, checkpoints }) {
  const c = window.capture;
  const done = Promise.withResolvers();
  const timer = setTimeout(() => done.reject(Error(`Stalled at ${id}`)), 180000);
  let id = 0, remaining = 0;
  const inputs = actions.map(([method, text]) => [method, { wire: JSON.stringify({ schema: 2, text }) }]);
  async function submit() {
    if (c.box.busy) return setTimeout(submit, 1);
    if (checkpoints && id % 300 === 1) {
      try { await window.checkpoint(id); } catch (error) { return done.reject(error); }
    }
    if (id === rounds * inputs.length * width + Number(!!checkpoints)) return done.resolve();
    const [method, input] = inputs[(id / width) % inputs.length];
    remaining = width;
    for (let i = 0; i < width; i++) opened.session[method]({ value: ++id }, input);
  }
  const opened = await c.engine.openSession(event => {
    if (event.kind === 'status' || event.kind === 'samples') return;
    if (event.kind === 'receipt') {
      if (event.receipt.rejectedCount || event.receipt.state !== 'Playing') return done.reject(Error(JSON.stringify(event)));
    } else if (!['problem', 'superseded'].includes(event.kind)) return done.reject(Error(JSON.stringify(event)));
    if (--remaining === 0) queueMicrotask(submit);
  });
  if (opened.kind !== 'opened') throw Error(opened.kind);
  submit();
  await done.promise;
  clearTimeout(timer);
}

function schedule(mode, orbit) {
  const { pattern, changed } = workload;
  const fan = trials('chromium', pattern, orbit, 570).find(t => t.name === 'fan').text;
  const start = ['restart', pattern, 'accepted'];
  if (mode === 'compile') return { rounds: 100, width: 1, actions: [['restart', orbit, 'accepted'],
    ...corpus.map(([, text, ok]) => ['restart', text, ok ? 'accepted' : 'problem'])] };
  if (mode === 'pressure') return { rounds: 30, width: 100, actions: [start, ['update', changed, 'accepted']] };
  return { rounds: 600, width: 1, actions: [start, ['update', changed, 'accepted'],
    ['update', 'note("C4").pan(tri).release(2)', 'accepted'], ['update', pattern, 'accepted'],
    ['restart', fan, 'accepted']] };
}

export function reconcile(logs, plan) {
  const { edits, requests, audio } = correlate(logs);
  if (plan) {
    const { actions, width, rounds, checkpoints } = plan;
    assert.equal(requests.length, actions.length * width * rounds + Number(!!checkpoints));
    for (const [i, r] of requests.entries()) {
      const [method, , expected] = actions[Math.floor(i / width) % actions.length];
      assert.equal(r.id, i + 1);
      assert.equal(r.restart, method === 'restart');
      assert.equal(r.delivery, i % width === 0 || i % width === width - 1 ? expected : 'superseded', `request ${r.id}`);
    }
  } else {
    assert.equal(edits, 3003);
    assert(requests.length > 2 && requests.length < edits, 'expected live changes and coalescing');
    assert(requests[0].restart && requests.slice(1).every(r => !r.restart));
    assert.equal(requests.at(-1).delivery, 'restart-required');
    assert(requests.slice(0, -1).every(r => r.delivery === 'accepted'));
  }
  const count = code => audio.changes.filter(d => d.code === code).length;
  return { edits, submitted: requests.length, superseded: requests.filter(r => r.delivery === 'superseded').length,
    compiled: requests.filter(r => r.compilation).length, problems: requests.filter(r => r.compilation === 'problem').length,
    published: audio.changes.length, accepted: count(1), restartRequired: count(2), blocks: audio.count, jumps: audio.gaps.length };
}

// PID is resolved from the completed worklet trace, not guessed from the
// order of renderer processes. Sampling and forced GC are page-isolate only.
async function memory(page, trace, plan) {
  const cdp = await page.context().newCDPSession(page);
  const browser = await page.context().browser().newBrowserCDPSession();
  const checkpoints = [];
  let start, before;
  await page.exposeFunction('checkpoint', async id => {
    if (start) {
      const left = start + 4000 - performance.now();
      assert(left >= 0, 'missed matched memory window');
      await page.waitForTimeout(left);
    }
    await page.waitForTimeout(1000);
    await cdp.send('HeapProfiler.collectGarbage');
    const heap = await cdp.send('Runtime.getHeapUsage');
    const { processInfo } = await browser.send('SystemInfo.getProcessInfo');
    const rss = {};
    for (const p of processInfo.filter(p => p.type === 'renderer')) {
      try {
        const status = readFileSync(`/proc/${p.id}/status`, 'utf8');
        rss[p.id] = Number(status.match(/VmRSS:\s+(\d+)/)[1]);
      } catch (e) { if (e.code !== 'ENOENT') throw e; }
    }
    checkpoints.push({ id, heap, rss });
    if (id === 1) await cdp.send('HeapProfiler.startSampling', { samplingInterval: 8192,
      includeObjectsCollectedByMajorGC: true, includeObjectsCollectedByMinorGC: true });
    start = performance.now();
    before ??= start;
  });
  const stop = await trace(page);
  await page.evaluate(session, plan);
  if (!plan.rounds) for (let i = 0; i < 3; i++) await page.evaluate(() => window.checkpoint(0));
  const { profile } = await cdp.send('HeapProfiler.stopSampling');
  const duration = performance.now() - before;
  const bytes = profile.samples.reduce((sum, s) => sum + s.size, 0);
  return { stop, checkpoints, duration, bytes };
}

function memoryReport({ checkpoints, duration, bytes }, timeline, audio) {
  const { callbacks } = timing(timeline, audio);
  const matches = overlaps(callbacks, timeline.details).filter(m => m.counts.MinorGC || m.counts.MajorGC);
  const pid = callbacks[0].pid;
  const samples = checkpoints.map(({ id, heap, rss }) => ({ id, ...heap, rssKiB: rss[pid] ?? null }));
  assert.equal(samples.length, 4);
  return { duration, bytes, samples, gcOverlap: matches };
}

export async function stress(options) {
  if (options.mode === 'retention') return retention(options, schedule('memory', options.orbit).actions);
  if (options.mode !== 'memory') return trial(options, options.mode);
  for (const name of ['control1', 'active1', 'active2', 'control2']) await trial(options, name);
}

async function trial({ mode, rate, dir, orbit, virtual, launch, openPage, trace, finish, url }, name) {
  const browser = await launch();
  try {
    const page = await browser.newPage();
    page.on('pageerror', e => console.error(e));
    await openPage(page, url, true);
    await page.locator('.cm-content').click();
    const plan = mode === 'edits' ? null : schedule(mode, orbit);
    let diagnose, stats;
    if (mode === 'memory') {
      plan.rounds = name.startsWith('control') ? 0 : 180;
      plan.checkpoints = true;
      diagnose = await memory(page, trace, plan);
    } else stats = plan ? await page.evaluate(session, plan) : await edits(page);
    await page.waitForFunction(() => !window.capture.box.busy && !window.capture.box.next && Atomics.load(window.capture.header, 0) > 0);
    const peaks = await page.evaluate(async () => {
      const ctx = window.measuredContext;
      await ctx.suspend();
      const { depth, units, pending, queued, header } = window.capture;
      return { depth, units, pending, queued, sampleRate: ctx.sampleRate, sharedBytes: header.byteLength,
        underruns: ctx.playbackStats?.underrunEvents ?? null };
    });
    assert.equal(peaks.sampleRate, rate);
    const timeline = diagnose && await diagnose.stop();
    const logs = await finish(page);
    writeFileSync(join(dir, `${name}-history.json`), JSON.stringify({ plan, logs }));
    const summary = { mode, virtual, version: browser.version(), ...stats, ...peaks, ...reconcile(logs, plan) };
    [summary.loadingBlocks, summary.concurrent] = await page.evaluate(() => [...window.capture.loads]);
    assert(peaks.depth <= 64 && peaks.units <= 1048576);
    if (mode === 'edits') assert.equal(peaks.pending, 1);
    if (mode === 'adopt') assert(summary.concurrent > 0, 'no overlap with sample ingestion');
    if (diagnose) summary.memory = memoryReport(diagnose, timeline, correlate(logs).audio);
    if (mode === 'pressure') {
      assert(peaks.queued);
      const fresh = await browser.newPage();
      await openPage(fresh, url, true);
      summary.overload = await overload(fresh);
    }
    console.log(summary);
    writeFileSync(join(dir, `${name}.json`), JSON.stringify(summary, null, 2));
  } finally { await browser.close(); }
}
