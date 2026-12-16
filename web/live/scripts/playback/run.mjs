// npm --prefix web/live run measure:playback -- chromium 48000
import assert from 'node:assert/strict';
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { build, preview } from 'vite';
import { chromium, firefox, webkit } from '@playwright/test';
import { probes, installWorklet } from './instrument.mjs';
import { DELIVER } from './record.mjs';
import { correlate, timing, processName, scriptName } from './evidence.mjs';
import { isolated } from './isolated.mjs';
import { trials, checkTrial, headroom, overlaps, firstUses, firstUse } from './pilot.mjs';
import { workload, playSession } from './sustained.mjs';
import { playInteractions, responseSchedule } from './response.mjs';
import { buildDigest, planFor, planId, report } from './qualification.mjs';
import { stress, stressModes } from './stress.mjs';

const [engine = 'chromium', rate = '48000', mode = 'check', seed = '570', rounds = '1'] = process.argv.slice(2);
const pressure = stressModes.includes(mode);
const diagnose = mode === 'diagnose' || mode === 'memory';
const onsetStudy = mode === 'first-use';
const response = mode === 'response';
assert((['check', 'pilot'].includes(mode) || ((pressure || diagnose || onsetStudy || response || mode === 'sustained') && engine === 'chromium')) && (+seed >>> 0) === +seed);
assert(onsetStudy ? Number.isSafeInteger(+rounds) && +rounds > 0 : rounds === '1');
assert(['chromium', 'firefox', 'webkit'].includes(engine) && Number.isSafeInteger(+rate) && +rate > 0);
const root = '../../.amp/in/orb-backup';
mkdirSync(root, { recursive: true });
const dir = mkdtempSync(`${root}/playback-`);
const orbit = 'bpm(120);\n' + readFileSync('../../examples/light-orbit.mini', 'utf8');
const { pattern } = workload;
const virtual = process.env.MOONDSP_VIRTUAL_AUDIO === '1' && engine === 'chromium';

async function trace(page) {
  const cdp = await page.context().newCDPSession(page);
  const events = [];
  const details = [];
  const marks = [];
  cdp.on('Tracing.dataCollected', ({ value }) => {
    for (const { name, args, pid, tid, ts, dur, tdur } of value) {
      if (response && name.startsWith('playback:')) marks.push([name, ts]);
      if (diagnose && ['wasm.CompileLazy', 'MinorGC', 'MajorGC'].includes(name)) {
        details.push({ name, pid, tid, ts, dur, tdur });
        continue;
      }
      let label = name;
      if (name === 'FunctionCall' && args.data?.url?.endsWith('/scheduler-processor.js')) {
        label = args.data.functionName;
        if (label !== 'process' && !label?.endsWith('.port.onmessage')) continue;
      } else if (name !== processName && name !== scriptName) continue;
      events.push({ name: label, pid, tid, ts, dur, tdur });
    }
  });
  const categories = '-*,disabled-by-default-audio-worklet,devtools.timeline,audio' + (diagnose ? ',v8,v8.wasm' : '');
  await cdp.send('Tracing.start', { categories: categories + (response ? ',blink.user_timing' : ''), options: 'record-until-full' });
  return async () => {
    const done = new Promise(resolve => cdp.once('Tracing.tracingComplete', resolve));
    await cdp.send('Tracing.end');
    return { events, lost: (await done).dataLossOccurred, details: diagnose ? details : undefined,
      marks: response ? marks : undefined };
  };
}

async function openPage(page, url, recorded) {
  await page.addInitScript(recorded => {
    window.AudioContext = class extends AudioContext {
      constructor(options) { super(options); window.measuredContext = this; }
    };
    if (recorded) {
      const log = () => new Uint32Array(new SharedArrayBuffer(256 * 1024));
      window.capture = { edits: 0, main: log(), draft: log(), compiler: log(), worklet: log() };
    }
  }, recorded);
  await page.goto(`${url}?sampleRate=${rate}`);
  await page.locator('#start:enabled').waitFor();
}

async function capture(page, url, recorded, traced, text, pilot) {
  await openPage(page, url, recorded);
  const editor = page.locator('.cm-content');
  async function edit(source) {
    await editor.focus();
    await editor.press('ControlOrMeta+a');
    assert(await page.evaluate(t => document.execCommand('insertText', false, t), source));
  }
  await edit(text);
  if (onsetStudy) await page.evaluate(() => { window.capture.bank = []; });
  await page.waitForTimeout(350);
  const stop = traced ? await trace(page) : null;
  const start = performance.now();
  await page.locator('#start').click();
  await page.locator('#status').getByText('Playing', { exact: true }).waitFor({ timeout: 10000 });
  const startToPlayingMs = performance.now() - start;
  if (onsetStudy) {
    await page.waitForTimeout(1800);
  } else if (pilot) {
    await page.waitForTimeout(500);
    if (pilot.edit) await edit(pilot.edit);
    if (pilot.restart) await page.locator('#restart').click();
    await page.waitForTimeout(1000);
  } else {
    for (let i = 0; i < 4; i++) {
      await edit(i % 2 ? text : text.replace('E4', 'F4'));
      await page.waitForTimeout(500);
      // The behavioral check expects a receipt for every edit. Don't let
      // debounce merge adjacent edits or suspend with a publication pending.
      if (recorded) await page.waitForFunction(({ deliver, id }) => {
        const { main } = window.capture;
        const last = 4 * Atomics.load(main, 0);
        return main[last - 3] === deliver && main[last - 1] === id;
      }, { deliver: DELIVER, id: i + 2 }, { timeout: 5000 });
    }
  }
  const stats = await page.evaluate(async () => {
    const ctx = window.measuredContext;
    await ctx.suspend();
    return { sampleRate: ctx.sampleRate, underruns: ctx.playbackStats?.underrunEvents ?? null };
  });
  assert.equal(stats.sampleRate, +rate);
  stats.startToPlayingMs = startToPlayingMs;
  const timeline = stop && await stop();
  if (!recorded) return { stats, timeline };
  stats.warmupMs = await page.evaluate(() => window.capture.warmupMs);
  assert(Number.isFinite(stats.warmupMs) && stats.warmupMs >= 0);
  const observations = onsetStudy ? await page.evaluate(() => {
    const { onsets, signals, bank } = window.capture;
    const { written, overwritten, busy, engineDropped } = onsets.statistics();
    if (overwritten || busy || engineDropped || written > onsets.capacity) throw Error('Incomplete onset history');
    return { bank, signals: signals.statistics().written, onsets: Array.from({ length: written },
      (_, i) => Math.round(onsets.rows[i * (onsets.fields + 1)] * window.measuredContext.sampleRate)) };
  }) : undefined;
  return { stats, timeline, observations, logs: await finish(page) };
}

async function finish(page) {
  await page.evaluate(() => window.capture.node.port.postMessage('finish-capture'));
  await page.waitForFunction(() => Atomics.load(window.capture.worklet, 0) !== 0, null, { timeout: 3000 });
  return page.evaluate(() => {
    const { main, compiler, draft, worklet } = window.capture;
    const events = a => Array.from(a.slice(0, 1 + 4 * Atomics.load(a, 0)));
    return { main: events(main), compiler: events(compiler), draft: events(draft),
      worklet: Array.from(worklet.slice(0, 8 + 6 * worklet[1])) };
  });
}

// Force races by controlling the graph clock, never by delaying a timed trial.
async function lifecycle(page, url) {
  await openPage(page, url, true);
  await page.locator('.cm-content').click();
  const expired = await page.evaluate(async () => {
    const delivered = [];
    const open = async () => {
      const result = await window.capture.engine.openSession(event => {
        if (event.kind === 'receipt') delivered.push(event.receipt.id.value);
        if (event.kind === 'problem') delivered.push(event.id);
      });
      if (result.kind !== 'opened') throw Error(result.kind);
      return result.session;
    };
    const until = async ready => {
      const end = performance.now() + 5000;
      while (!ready()) {
        if (performance.now() > end) throw Error(`Lifecycle stalled after ${delivered}`);
        await new Promise(resolve => setTimeout(resolve, 5));
      }
    };
    const input = text => ({ wire: JSON.stringify({ schema: 2, text }) });
    const first = await open();
    const { header } = window.capture;
    first.restart({ value: 1 }, input('note("60")'));
    first.update({ value: 2 }, input('note("61")'));
    first.update({ value: 3 }, input('note('));
    await until(() => delivered.includes(1) && delivered.includes(3));
    await window.measuredContext.suspend();
    first.update({ value: 4 }, input('note("62")'));
    await until(() => Atomics.load(header, 0) < 0);
    const base = header[1];
    await first.close();
    const next = await open();
    await until(() => Atomics.load(header, 0) > 0);
    const result = [header[8], header[9], base > 0 && header[1] === base];
    next.restart({ value: 5 }, input('note("64")'));
    await until(() => delivered.includes(5));
    await next.close();
    return result;
  });
  assert.deepEqual(expired, [4, 3, true]);
  const logs = await finish(page);
  const { requests } = correlate(logs);
  assert.deepEqual(requests.map(r => [r.run, r.id, r.delivery, r.decision?.code]), [
    [0, 1, 'accepted', 1], [0, 2, 'superseded', undefined], [0, 3, 'problem', undefined],
    [0, 4, undefined, 3], [1, 5, 'accepted', 1],
  ]);
  return { logs, expired, requests };
}

// Resolve the actual worklet entry, not the editor bundle. score-arena.js
// also exports the worker's writer, which must be unreachable from here.
async function checkWorklet(outDir) {
  const result = await build({ configFile: false, publicDir: false, logLevel: 'error',
    build: { write: false, minify: false, rolldownOptions: { input: join(outDir, 'scheduler-processor.js') } } });
  assert.equal(result.output.length, 1);
  const [chunk] = result.output;
  assert.deepEqual(chunk.imports, []);
  assert.deepEqual(chunk.dynamicImports, []);
  assert.match(chunk.code, /player_connect_scores/);
  assert.doesNotMatch(chunk.code, /warm_up|connect_publisher|JSON\.parse|player_(?:update|restart)_input/);
  assert.deepEqual([...new Set(chunk.code.match(/\bplayer-[a-z-]+/g))].sort(),
    ['player-pause', 'player-play', 'player-receipt', 'player-status']);
  assert(readFileSync(join(outDir, 'moonbit_dsp.wasm')).equals(
    readFileSync('../../_build/wasm-gc/release/build/browser/browser.wasm')));
}

async function serve(recorded) {
  const outDir = join(dir, recorded ? 'recorded' : 'release');
  const plugins = () => recorded ? [probes(pressure ? 'pressure' : mode)] : [];
  await build({ logLevel: 'error', plugins: plugins(), worker: { plugins }, build: { outDir } });
  if (!recorded) await checkWorklet(outDir);
  if (recorded) {
    installWorklet(outDir, pressure);
    copyFileSync('src/generated/authoring.js', join(outDir, 'authoring.js'));
    writeFileSync(join(outDir, 'isolated.html'), '<!doctype html>');
  }
  return preview({ build: { outDir }, preview: { host: '127.0.0.1', port: 0 } });
}

const args = virtual ? ['--disable-audio-output'] : [];
function launch() {
  return { chromium, firefox, webkit }[engine].launch({ args });
}

async function campaignRun() {
  const server = await serve(true);
  try {
    const build = buildDigest(join(dir, 'recorded'));
    const first = await launch();
    const plan = planFor(first.version(), args, +rate, build, response ? responseSchedule(orbit) : undefined);
    const campaign = planId(plan);
    writeFileSync(join(dir, 'plan.json'), JSON.stringify(plan, null, 2), { flag: 'wx' });
    for (const trial of plan.trials) {
      const browser = trial === 0 ? first : await launch();
      try {
        const page = await browser.newPage();
        await openPage(page, server.resolvedUrls.local[0], true);
        await page.locator('.cm-content').click();
        const stop = await trace(page);
        const stats = response ? await playInteractions(page, plan.workload, trial) : await page.evaluate(playSession, workload);
        const timeline = await stop();
        const logs = await finish(page);
        const capture = { campaign, mode, engine, version: browser.version(), args, trial, ...stats, logs, timeline };
        writeFileSync(join(dir, `session-${trial}.json`), JSON.stringify(capture), { flag: 'wx' });
        console.log('Captured trial', trial);
      } finally { await browser.close(); }
    }
  } finally {
    await server.close();
  }
  const result = report(dir);
  writeFileSync(join(dir, 'summary.json'), JSON.stringify(result, null, 2));
  console.log(result.verdicts);
}

async function pilot() {
  const summary = [];
  const servers = new Map();
  try {
    for (const recorded of [false, true]) servers.set(recorded, await serve(recorded));
    const schedule = onsetStudy ? firstUses(+seed, +rounds) :
      trials(engine, pattern, orbit, +seed).filter(c => !diagnose || (c.recorded && c.traced));
    if (diagnose) schedule.push({ name: 'rest', text: 'note("~ 60")', recorded: true, traced: true });
    writeFileSync(join(dir, 'schedule.json'), JSON.stringify({ mode, engine, rate: +rate, virtual, seed: +seed, schedule }));
    for (const [order, c] of schedule.entries()) {
      const { recorded, traced, name, text } = c;
      const trial = onsetStudy ? `${name}-${c.round}` : `${name}-${recorded ? 'recorded' : 'release'}-${traced ? 'trace' : 'plain'}`;
      console.log(order, trial);
      const browser = await launch();
      try {
        const page = await browser.newPage();
        const result = await capture(page, servers.get(recorded).resolvedUrls.local[0], recorded, traced, text, c);
        const metadata = { mode, engine, version: browser.version(), virtual, order, trial };
        writeFileSync(join(dir, `${trial}.json`), JSON.stringify({ ...metadata, ...result }));
        const history = recorded ? correlate(result.logs) : null;
        if (recorded) checkTrial(c, history);
        const times = traced ? timing(result.timeline, history?.audio) : null;
        summary.push({ ...metadata, ...result.stats, decisions: history?.audio.changes ?? null,
          jumps: history?.audio.gaps ?? null,
          onset: onsetStudy ? firstUse(name, history.audio, times.callbacks, result.observations, +rate) : undefined,
          timings: times && !diagnose ? headroom(times.callbacks, history?.audio, +rate) : null,
          diagnostics: diagnose ? overlaps(times.callbacks, result.timeline.details) : undefined });
      } finally { await browser.close(); }
    }
    writeFileSync(join(dir, 'summary.json'), JSON.stringify({ seed: +seed, summary }, null, 2));
  } finally { for (const server of servers.values()) await server.close(); }
}

async function check(browser) {
  const metadata = { engine, version: browser.version(), virtual };
  const summary = [];
  for (const recorded of [false, true]) {
    const server = await serve(recorded);
    try {
      for (const traced of engine === 'chromium' ? [false, true] : [false]) {
        for (const [name, text] of Object.entries({ pattern, orbit })) {
          const trial = `${name}-${recorded ? 'recorded' : 'release'}-${traced ? 'trace' : 'plain'}`;
          const page = await browser.newPage();
          const result = await capture(page, server.resolvedUrls.local[0], recorded, traced, text);
          await page.close();
          writeFileSync(join(dir, `${trial}.json`), JSON.stringify({ ...metadata, trial, ...result }));
          const history = recorded ? correlate(result.logs) : null;
          if (recorded) {
            assert.equal(history.audio.frames, 128);
            assert.equal(history.edits, 5);
            assert.equal(history.requests.length, 5);
            assert(history.requests.every((r, i) => r.delivery === 'accepted' && r.restart === (i === 0)));
          }
          const times = traced ? timing(result.timeline, history?.audio) : null;
          const durations = times?.callbacks.slice(1).map(e => e.dur).sort((a, b) => a - b);
          const row = { trial, ...result.stats, callbacks: history?.audio.count ?? times?.callbacks.length ?? null,
            jumps: history?.audio.gaps.length ?? null, firstCallbackUs: times?.callbacks[0].dur ?? null,
            subsequentMedianUs: durations?.[Math.floor(durations.length / 2)] ?? null,
            portHandlerUs: times?.ports.map(e => e.dur) ?? null, decisions: times?.decisions ?? null };
          summary.push(row);
          console.log(JSON.stringify(row));
        }
      }
      if (recorded) {
        const session = await browser.newPage();
        const history = await lifecycle(session, server.resolvedUrls.local[0]);
        await session.close();
        writeFileSync(join(dir, 'lifecycle.json'), JSON.stringify({ ...metadata, rate: +rate, ...history }));
        const page = await browser.newPage();
        await page.goto(server.resolvedUrls.local[0] + 'isolated.html');
        const control = await page.evaluate(isolated, { sampleRate: +rate, inputs: { pattern, orbit } });
        await page.close();
        writeFileSync(join(dir, 'summary.json'), JSON.stringify({ ...metadata, summary, isolated: control }, null, 2));
      }
    } finally { await server.close(); }
  }
}

console.log(`Evidence: ${dir}`);
if (pressure) {
  const server = await serve(true);
  try {
    await stress({ mode, rate: +rate, dir, orbit, virtual, launch, openPage, trace, finish, url: server.resolvedUrls.local[0] });
  } finally { await server.close(); }
} else if (mode === 'sustained' || response) await campaignRun();
else if (mode !== 'check') await pilot();
else {
  const browser = await launch();
  try { await check(browser); } finally { await browser.close(); }
}
