import assert from 'node:assert/strict';
import { EDIT, APPLIED, SUBMIT, COMPILE, PUBLISHED, PROBLEM, EXPIRED, SUPERSEDED, DELIVER, STOP } from './record.mjs';

export class DecisionMismatch extends Error {}

function rows(words, start, width, count) {
  assert.equal(words.length, start + width * count, 'incomplete or overflowing log');
  return Array.from({ length: count }, (_, i) => words.slice(start + i * width, start + (i + 1) * width));
}

export function blocks(words) {
  const [count, size, low, high, ports, jumps, decisions, frames] = words;
  assert(count > 0 && frames > 0 && size > 0, 'missing worklet footer');
  const changes = [], gaps = [];
  let previous = -1, previousFrame = 0;
  for (const [block, lo, hi, run, id, code] of rows(words, 8, 6, size)) {
    const frame = lo + hi * 2 ** 32;
    assert(Number.isSafeInteger(frame) && block > previous && block < count);
    if (previous < 0) assert.equal(block, 0, 'missing first callback');
    const expected = previousFrame + (block - previous) * frames;
    if (block && frame !== expected) gaps.push({ block, expected, frame });
    else if (block) assert(id, 'redundant sparse record');
    if (id) {
      assert(code >= 1 && code <= 6, 'invalid score decision');
      changes.push({ block, frame, run, id, code });
    } else assert(!code && !run);
    previous = block;
    previousFrame = frame;
  }
  assert.equal(previousFrame + (count - 1 - previous) * frames, low + high * 2 ** 32, 'last frame');
  assert.equal(gaps.length, jumps, 'lost frame discontinuity');
  assert.equal(changes.length, decisions, 'lost decision');
  return { count, frames, ports, gaps, changes, firstFrame: words[9] + words[10] * 2 ** 32 };
}

// Only causality within each writer is known. A UI receipt can precede the
// compiler's publication report, and a stopped run can lose its receipt.
export function correlate({ main, draft, compiler, worklet }) {
  const audio = blocks(worklet);
  const requests = new Map();
  let edits = 0, active = 0;
  function get(run, id) {
    const request = requests.get(`${run}:${id}`);
    assert(request, `unknown request ${run}:${id}`);
    return request;
  }
  for (const [event, run, id, value] of rows(main, 1, 4, main[0])) {
    if (event === EDIT) { assert.equal(id, ++edits); continue; }
    assert.equal(run, active, 'wrong run');
    if (event === STOP) {
      if (id) {
        const queued = get(run, id);
        assert(!queued.delivery);
        queued.compilation = 'cancelled';
      }
      active++;
      continue;
    }
    if (event === SUBMIT) {
      const key = `${run}:${id}`;
      assert(id && !requests.has(key) && value <= 1, 'duplicate or malformed submission');
      requests.set(key, { run, id, restart: !!value });
    } else {
      const r = get(run, id);
      assert(!r.delivery && (event === SUPERSEDED || event === DELIVER));
      r.delivery = event === SUPERSEDED ? 'superseded' : ['accepted', 'restart-required', 'rejected', 'problem'][value - 1];
      assert(r.delivery);
    }
  }
  assert.equal(draft[0], edits, 'unapplied edits');
  for (const [i, [event, , id]] of rows(draft, 1, 4, draft[0]).entries()) {
    assert.equal(event, APPLIED);
    assert.equal(id, i + 1, 'edit out of sequence');
  }
  let compiling;
  const published = [];
  for (const [event, run, id] of rows(compiler, 1, 4, compiler[0])) {
    const r = get(run, id);
    assert(!r.compilation && r.delivery !== 'superseded');
    if (event === EXPIRED) {
      assert(!compiling && run < active);
      r.compilation = 'expired';
    } else if (event === COMPILE) {
      assert(!compiling);
      compiling = r;
    } else {
      assert(compiling === r && (event === PUBLISHED || event === PROBLEM));
      compiling = undefined;
      r.compilation = event === PUBLISHED ? 'published' : 'problem';
      if (event === PUBLISHED) published.push(r);
    }
  }
  assert(!compiling, 'unfinished compilation');
  const decided = new Set();
  for (const { run, id } of audio.changes) {
    const request = get(run, id);
    if (decided.has(request)) throw new DecisionMismatch(`duplicate decision ${run}:${id}`);
    decided.add(request);
  }
  assert.equal(published.length, audio.changes.length, 'unsettled publication');
  for (const [i, decision] of audio.changes.entries()) {
    const r = get(decision.run, decision.id);
    assert(r === published[i], 'decision out of publication order');
    r.decision = decision;
  }
  for (const r of requests.values()) {
    if (r.delivery === 'superseded') continue;
    assert(r.compilation, 'missing compiler record');
    const expected = r.decision ? [null, 'accepted', 'restart-required', 'expired', 'rejected', 'rejected', 'rejected'][r.decision.code] : r.compilation;
    if (!r.delivery) assert(r.run < active, 'missing live receipt');
    else if (r.delivery !== expected) {
      throw new DecisionMismatch(`receipt ${r.run}:${r.id} reports ${r.delivery}, expected ${expected}`);
    }
  }
  return { edits, requests: [...requests.values()], audio };
}

export const processName = 'AudioWorkletProcessor::Process';
export const scriptName = `${processName} (author script execution)`;

export function timing({ events, lost }, audio) {
  assert.equal(lost, false, 'trace loss or missing completion');
  const sorted = events.slice().sort((a, b) => a.ts - b.ts);
  const outer = sorted.filter(e => e.name === processName);
  const inner = sorted.filter(e => e.name === scriptName);
  const calls = sorted.filter(e => e.name === 'process');
  const ports = sorted.filter(e => e.name.endsWith('.port.onmessage'));
  assert(outer.length && new Set(sorted.map(e => `${e.pid}:${e.tid}`)).size === 1, 'ambiguous worklet');
  assert.equal(outer.length, inner.length);
  assert.equal(outer.length, calls.length);
  if (audio) {
    assert.equal(outer.length, audio.count, 'missing callback');
    assert.equal(ports.length, audio.ports, 'missing port handler');
  }
  for (const e of sorted) assert(Number.isFinite(e.ts) && Number.isFinite(e.dur) && e.dur >= 0);
  function contains(a, b) { return a.ts <= b.ts && b.ts + b.dur <= a.ts + a.dur; }
  for (const [i, e] of outer.entries()) {
    assert(contains(e, inner[i]) && contains(inner[i], calls[i]), 'broken callback nesting');
    if (i) assert(outer[i - 1].ts + outer[i - 1].dur <= e.ts && outer[i - 1].ts < e.ts, 'duplicate callback');
  }
  const occupied = new Set(audio?.changes.map(d => d.block));
  const decisions = audio?.changes.map(({ block, run, id }, index) => {
    // The scheduler posts status every 32 callbacks. Compare the same phase.
    const left = block - 32, right = block + 32;
    const paired = index > 0 && left > audio.changes[0].block && right < outer.length &&
      !occupied.has(left) && !occupied.has(right);
    return { block, run, id, upperBoundUs: outer[block].dur, callbackCpuUs: outer[block].tdur ?? null,
      callbackDeltaUs: paired ? outer[block].dur - (outer[left].dur + outer[right].dur) / 2 : null };
  });
  return { callbacks: outer, ports, decisions };
}
