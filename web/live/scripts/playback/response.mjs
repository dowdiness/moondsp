import assert from 'node:assert/strict';
import { correlate, DecisionMismatch, timing } from './evidence.mjs';
import { DELIVER, PUBLISHED } from './record.mjs';

export function responseSchedule(orbit) {
  assert(orbit.includes('E4'));
  return {
    mode: 'response', engine: 'chromium', capture: 'recorded-interactions', frames: 128,
    trials: Array.from({ length: 30 }, (_, i) => i), limits: null,
    workload: { pattern: 'note("60").iter(3).ply(8)', orbit, order: ['full', 'single', 'single', 'full'] },
  };
}

// Each method sees both directions of exactly the same change. Counterbalance
// the first method across fresh processes, not by changing the music.
export function editsFor({ pattern, orbit, order }, trial) {
  const edits = [];
  for (const [material, text, from, replacement] of [
    ['pattern', pattern, pattern.indexOf('0'), '1'], ['orbit', orbit, orbit.indexOf('E4'), 'F'],
  ]) {
    const changed = text.slice(0, from) + replacement + text.slice(from + 1);
    for (let i = 0; i < 2 * order.length; i++) {
      const method = order[(i + 2 * (trial % 2)) % order.length];
      const target = i % 2 ? text : changed;
      const change = method === 'full' ? { from: 0, to: text.length, insert: target }
        : { from, to: from + 1, insert: target[from] };
      edits.push({ material, method, change, target });
    }
  }
  return edits;
}

export async function playInteractions(page, workload, trial) {
  await page.evaluate(async text => {
    const c = window.capture;
    c.events = [];
    c.mark = (kind, ...args) => {
      const index = c.events.length;
      c.events.push({ index, kind, us: Math.round(performance.now() * 1000), args });
      performance.mark(`playback:${index}`);
    };
    c.view.dispatch({ changes: { from: 0, to: c.view.state.doc.length, insert: text } });
    await c.editorDraft.whenCurrent(new AbortController().signal);
  }, workload.pattern);
  for (const id of [1, 2, 3]) {
    await page.locator('#start').click();
    await page.waitForFunction(id => window.capture.events.some(e => e.kind === 'receipt' && e.args[0] === id), id);
    await page.waitForTimeout(160);
  }
  return page.evaluate(async ({ edits, orbit }) => {
    const { view, playback, editorDraft, events, mark, onsets } = window.capture;
    const ctx = window.measuredContext;
    async function change(changes, target, outcome) {
      mark('edit');
      view.dispatch({ changes });
      mark('dispatched');
      const deadline = performance.now() + 10000;
      while (!editorDraft.channel.current || playback.view().draftStatus !== outcome || playback.automaticInFlight) {
        if (performance.now() > deadline) throw Error(`Unsettled edit: ${playback.view().draftStatus}`);
        await new Promise(resolve => setTimeout(resolve, 10));
      }
      if (editorDraft.state().text !== target || (outcome === 'accepted' && playback.view().currentSource !== target)) {
        throw Error('Wrong draft');
      }
      mark('settled', editorDraft.state().version);
    }
    for (const [i, edit] of edits.entries()) {
      if (edit.material === 'orbit' && edits[i - 1].material === 'pattern') {
        await change({ from: 0, to: view.state.doc.length, insert: orbit }, orbit, 'restart-required');
        await playback.restart();
      }
      await change(edit.change, edit.target, 'accepted');
    }
    await ctx.suspend();
    // A queued status can arrive after the page snapshot but before Tracing.end.
    delete window.capture.mark;
    const ring = onsets.statistics();
    const hits = Array.from({ length: Math.min(ring.written, onsets.capacity) }, (_, i) => {
      const offset = i * (onsets.fields + 1);
      return [Math.round(onsets.rows[offset] * ctx.sampleRate), onsets.rows[offset + 5]];
    });
    return { events, ring, hits, sampleRate: ctx.sampleRate, underruns: ctx.playbackStats?.underrunEvents ?? null };
  }, { edits: editsFor(workload, trial), orbit: workload.orbit });
}

// A missing sample occupies its planned rank. Only an independently proven
// excess can settle an incomplete roster. Never substitute the interval midpoint.
export function p95(intervals, limitUs) {
  const rank = intervals.length - Math.floor(intervals.length / 20);
  const present = intervals.filter(x => x !== null);
  const complete = rank > 0 && present.length === intervals.length;
  const bounds = complete ? [0, 1].map(i => present.map(x => x[i]).sort((a, b) => a - b)[rank - 1]) : null;
  if (limitUs === null) return { bounds, kind: 'inconclusive', reason: 'no target' };
  if (present.filter(([lo]) => lo > limitUs).length > intervals.length - rank) return { bounds, kind: 'fail' };
  return { bounds, kind: complete && bounds[1] <= limitUs ? 'pass' : 'inconclusive' };
}

export function responseVerdicts(trials) {
  const bad = trials.find(t => t.violation);
  const decisions = bad ? { kind: 'fail', witness: bad }
    : { kind: trials.every(t => t.samples) ? 'pass' : 'inconclusive' };
  const wrong = trials.find(t => t.musical?.violation);
  const musical = wrong ? { kind: 'fail', trial: wrong.trial, witness: wrong.musical }
    : { kind: trials.every(t => t.musical) ? 'pass' : 'inconclusive' };
  const direct = read => p95(trials.map(t => {
    const us = read(t);
    return us == null ? null : [us, us];
  }), null);
  const verdicts = { decisions, musical, readyUs: direct(t => t.start?.readyUs) };
  for (const action of ['start', 'resume']) {
    verdicts[action] = {
      receiptUs: direct(t => t[action]?.receiptUs),
      renderUs: p95(trials.map(t => t[action]?.renderUs ?? null), null),
      tracedRenderUs: direct(t => t.trace?.[`${action}Us`]),
    };
  }
  if (trials.every(t => t.samples)) {
    verdicts.edits = Object.fromEntries(['pattern', 'orbit'].map(material => {
      const groups = trials.map(t => t.samples.filter(s => s.material === material));
      return [material, pairedEdits(groups)];
    }));
  }
  return verdicts;
}

// The independent unit is a fresh browser, not each of its four repetitions.
function pairedEdits(groups) {
  function median(values) {
    const sorted = values.toSorted((a, b) => a - b);
    const mid = sorted.length / 2;
    return (sorted[Math.floor(mid)] + sorted[Math.ceil(mid) - 1]) / 2;
  }
  const rows = {};
  for (const key of ['dispatchUs', 'draftUs', 'debounceUs', 'queueUs', 'workerUs', 'receiptUs']) {
    const byMethod = method => groups.map(group => median(group.filter(s => s.method === method).map(s => s[key])));
    const full = byMethod('full'), single = byMethod('single');
    const differences = full.map((us, i) => us - single[i]);
    rows[key] = { full: median(full), single: median(single), fullMinusSingle: median(differences),
      fullSlower: differences.filter(d => d > 0).length };
  }
  for (const method of ['full', 'single']) {
    const rank = summarize => p95(groups.map(group => {
      const edits = group.filter(s => s.method === method);
      return [0, 1].map(i => summarize(edits.map(s => s.adoptionUs[i])));
    }), null);
    rows[method] = {
      medianAdoptionP95Us: rank(median),
      worstAdoptionP95Us: rank(values => Math.max(...values)),
    };
  }
  return rows;
}

export function renderBound(click, send, receipt, following, frames) {
  // Status is posted before output copy. Require evidence of a *later* block.
  const status = following.find(e => e.kind === 'status' && e.args[0] === 'Playing' &&
    Number.isSafeInteger(e.args[1]) && e.args[1] > receipt.args[3] + frames);
  return status ? [send.us - click.us, status.us - click.us] : null;
}

function traceRenders(timeline, events, audio, commands) {
  const { callbacks, ports } = timing(timeline, audio);
  const marks = new Map(timeline.marks);
  assert.equal(marks.size, events.length);
  assert.equal(timeline.marks.length, events.length);
  const at = e => marks.get(`playback:${e.index}`);
  assert(events.every((e, i) => Number.isFinite(at(e)) && (!i || at(events[i - 1]) <= at(e))));
  function after({ send, receipt }) {
    const matches = ports.filter(p => p.ts <= at(receipt) && p.ts + p.dur >= at(send));
    if (matches.length !== 1) return null;
    return callbacks.findIndex(c => c.ts >= matches[0].ts + matches[0].dur);
  }
  const [start, pause, resume, edit] = commands;
  function elapsed(command, next, block, end) {
    if (block === null || end === null || block < 0 || end <= block) return null;
    if ((end - block) * audio.frames !== next.receipt.args[3] - command.receipt.args[3]) return null;
    const b = callbacks[block];
    if (b.ts + b.dur < at(command.send) || b.ts > at(next.send)) return null;
    return b.ts + b.dur - at(command.click);
  }
  return { startUs: elapsed(start, pause, audio.changes[0].block, after(pause)),
    resumeUs: elapsed(resume, edit, after(resume), audio.changes[1].block) };
}

// Project the two transport receipts out of the score log only after checking
// them against the scheduled Pause and Resume. Neither has a publication.
function scoreHistory(logs) {
  const main = [0], transport = [];
  assert.equal(logs.main.length, 1 + logs.main[0] * 4);
  for (let p = 1; p < logs.main.length; p += 4) {
    const row = logs.main.slice(p, p + 4);
    if (row[0] === DELIVER && (row[2] === 2 || row[2] === 3)) transport.push(row);
    else { main.push(...row); main[0]++; }
  }
  assert.deepEqual(transport, [[DELIVER, 0, 2, 1], [DELIVER, 0, 3, 1]]);
  return correlate({ ...logs, main });
}

// At 120 BPM each cycle spans two seconds. Rotate the eight onsets on an
// independent 24-slot grid and check even versions replaced before a hit.
export function patternHits(rate, pitch, start, stop) {
  const frames = [];
  for (let c = Math.floor(start / (2 * rate)); c * 2 * rate < stop; c++) {
    for (let j = 0; j < 8; j++) {
      const slot = (3 * j - 8 * (c % 3) + 24) % 24;
      const frame = c * 2 * rate + slot * (rate / 12);
      if (frame >= start && frame < stop) frames.push(frame - start);
    }
  }
  return frames.sort((a, b) => a - b).map(offset => [offset, pitch]);
}

function musicalEffect({ ring, hits, sampleRate }, audio, requests, commands, edits) {
  if (!ring || !Array.isArray(hits) || ring.written !== hits.length || ring.overwritten !== 0 ||
    ring.busy !== 0 || ring.engineDropped !== 0 || sampleRate % 12 !== 0 ||
    !hits.every(h => Array.isArray(h) && Number.isSafeInteger(h[0]) && Number.isFinite(h[1]))) return null;
  if (hits[0]?.[0] !== audio.changes[0].frame || hits[0][1] !== 60) return { violation: 'opening onset' };
  const firstOnsetFrames = [];
  for (const [i, edit] of edits.entries()) {
    if (edit.material !== 'pattern') break;
    const { id, decision } = requests[i + 1];
    const next = requests[i + 2].decision;
    if (audio.gaps.some(g => g.block > decision.block && g.block <= next.block)) return null;
    const start = commands[id - 1].receipt.args[3];
    const expected = patternHits(sampleRate, i % 2 ? 60 : 61,
      start, start + (next.block - decision.block) * audio.frames);
    const actual = hits.filter(([f]) => f >= decision.frame && f < next.frame).map(([f, p]) => [f - decision.frame, p]);
    if (actual.length !== expected.length || actual.some(([f, p], j) => f !== expected[j][0] || p !== expected[j][1])) {
      return { violation: 'pattern onset', id, actual, expected };
    }
    firstOnsetFrames.push(actual[0]?.[0] ?? null);
  }
  return { firstOnsetFrames };
}

export function interactions(plan, capture) {
  const { events, timeline, logs, trial } = capture;
  const { requests, audio, edits } = scoreHistory(logs);
  const scheduled = editsFor(plan.workload, trial);
  assert.equal(edits, scheduled.length + 2);
  const worker = new Map();
  for (let p = 1; p < logs.compiler.length; p += 4) {
    if (logs.compiler[p] === PUBLISHED) worker.set(logs.compiler[p + 2], logs.compiler[p + 3]);
  }
  assert(Array.isArray(events) && events.every((e, i) => e?.index === i && Array.isArray(e.args) &&
    Number.isSafeInteger(e.us) && (!i || events[i - 1].us <= e.us)));
  const actions = events.filter(e => e.kind !== 'status');
  let cursor = 0;
  function take(kind) {
    const e = actions[cursor++];
    assert.equal(e?.kind, kind, `expected ${kind} at ${cursor}`);
    return e;
  }
  const commands = [];
  let score = 0;
  function command(operation, outcome = 'accepted') {
    const send = take('send'), receipt = take('receipt');
    const id = commands.length + 1;
    assert.deepEqual(send.args.slice(0, 2), [id, operation]);
    assert.equal(receipt.args[0], id);
    assert(Number.isSafeInteger(receipt.args[3]) && receipt.args[3] >= 0);
    if (receipt.args[1] !== outcome || receipt.args[2] !== (operation === 'pause' ? 'Paused' : 'Playing')) {
      throw new DecisionMismatch(`unexpected ${operation} receipt ${id}`);
    }
    if (operation === 'update' || operation === 'restart') {
      const r = requests[score++];
      assert.deepEqual([r?.run, r?.id, r?.restart, r?.delivery], [0, id, operation === 'restart', outcome]);
      assert(worker.has(id));
    }
    const entry = { send, receipt };
    commands.push(entry);
    return entry;
  }
  const start = take('click'), ready = take('ready');
  command('restart').click = start;
  const pause = take('click');
  command('pause').click = pause;
  const resume = take('click');
  command('play').click = resume;
  if (commands[1].receipt.args[3] !== commands[2].receipt.args[3]) throw new DecisionMismatch('clock advanced while paused');
  const samples = [];
  let lastVersion = commands[0].send.args[2];
  function edit(outcome) {
    const begin = take('edit'), dispatched = take('dispatched'), confirmed = take('confirmed'), timer = take('timer');
    const { send, receipt } = command('update', outcome);
    const version = take('settled').args[0];
    assert(Array.isArray(version) && version.length === 2 && version.every(Number.isSafeInteger));
    assert.notDeepEqual(version, lastVersion, 'unchanged draft');
    lastVersion = version;
    for (const v of [confirmed.args[0], timer.args[0], send.args[2]]) assert.deepEqual(v, version);
    return { dispatchUs: dispatched.us - begin.us, draftUs: confirmed.us - begin.us,
      debounceUs: timer.us - confirmed.us, queueUs: send.us - timer.us, workerUs: worker.get(send.args[0]),
      adoptionUs: [send.us - begin.us, receipt.us - begin.us], receiptUs: receipt.us - begin.us };
  }
  for (const [i, { material, method }] of scheduled.entries()) {
    if (material === 'orbit' && scheduled[i - 1].material === 'pattern') {
      edit('restart-required');
      assert.deepEqual(command('restart').send.args[2], lastVersion);
    }
    samples.push({ material, method, ...edit('accepted') });
  }
  assert.equal(cursor, actions.length);
  assert.equal(score, requests.length);
  function transport(index) {
    const { click, send, receipt } = commands[index];
    return { receiptUs: receipt.us - click.us, renderUs: renderBound(click, send, receipt,
      events.slice(receipt.index + 1, commands[index + 1].send.index), audio.frames) };
  }
  let trace;
  try {
    assert(Array.isArray(timeline?.marks) && timeline.marks.every(m => Array.isArray(m) && m.length === 2) &&
      Array.isArray(timeline.events) && timeline.events.every(e => typeof e?.name === 'string' &&
        Number.isInteger(e.pid) && Number.isInteger(e.tid)) && timeline.details === undefined);
    trace = traceRenders(timeline, events, audio, commands);
  } catch (e) {
    if (!(e instanceof assert.AssertionError)) throw e;
    trace = { missing: e.message };
  }
  return { trial, start: { ...transport(0), readyUs: ready.us - start.us }, resume: transport(2),
    samples, trace, musical: musicalEffect(capture, audio, requests, commands, scheduled),
    gaps: audio.gaps, underruns: capture.underruns };
}
