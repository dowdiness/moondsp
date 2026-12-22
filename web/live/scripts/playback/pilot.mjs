import assert from 'node:assert/strict';

export function trials(engine, pattern, orbit, seed) {
  const fan = n => `bpm(1000);let a=note("60").pan(tri).release(2);stack(${Array(n).fill('a').join(',')})`;
  // Static pan has 0 follower reads, so staticFan(74) compiles alone (8140 <= 8192)
  // but exceeds READ_LIMIT on LiveReplace while fan(73) voices still hold 72 follower reads.
  const staticFan = n => `bpm(1000);let a=note("60").pan(0.25).release(2);stack(${Array(n).fill('a').join(',')})`;
  const cases = [
    { name: 'baseline', text: pattern },
    { name: 'republish', text: pattern, edit: pattern + ' ' },
    { name: 'replace', text: pattern, edit: pattern.replace('E4', 'F4') },
    { name: 'restart', text: pattern, restart: true },
    { name: 'drums', text: pattern, edit: `stack(${pattern},s("bd*8"))` },
    { name: 'orbit', text: orbit, edit: orbit.replace('E4', 'F4') },
    { name: 'fan', text: fan(73) },
    { name: 'refusal', text: fan(73), edit: staticFan(74), refusal: true },
  ];
  const matrix = [];
  for (const recorded of [false, true]) {
    for (const traced of engine === 'chromium' ? [false, true] : [false]) {
      for (const c of cases) matrix.push({ ...c, recorded, traced });
    }
  }
  return shuffle(matrix, seed);
}

function shuffle(matrix, seed) {
  for (let i = matrix.length - 1; i > 0; i--) {
    seed = (Math.imul(1664525, seed) + 1013904223) >>> 0;
    const j = Math.floor(seed / 2 ** 32 * (i + 1));
    [matrix[i], matrix[j]] = [matrix[j], matrix[i]];
  }
  return matrix;
}

export function firstUses(seed, rounds) {
  const cases = { rest: '', tone: '', instrument: '.s("bass")', sample: '.s("piano_c4")',
    signal: '.pan(tri)', effect: '.room(0.5)' };
  return Array.from({ length: rounds }, (_, round) => shuffle(Object.entries(cases).map(([name, suffix]) => {
    const target = `note("~ ~ 64 64")${suffix}`;
    const text = name === 'rest' ? target : `stack(note("64 ~ ~ ~"),${target})`;
    return { name, text, round, recorded: true, traced: true };
  }), seed + Math.imul(round, 0x9e3779b9))).flat();
}

// The player advances by rendered blocks, not gaps in AudioContext time.
// Confirm the predicted dispatch against the existing onset ring after suspension.
export function firstUse(name, audio, callbacks, observations, rate) {
  const { onsets, bank, signals } = observations;
  const start = audio.changes[0].block;
  const offsets = name === 'rest' ? [rate, 1.5 * rate] : [0, rate, 1.5 * rate];
  const events = offsets.map((offset, i) => {
    const block = start + Math.floor(offset / audio.frames);
    const anchor = audio.gaps.findLast(g => g.block <= block) ?? { block: 0, frame: audio.firstFrame };
    const frame = anchor.frame + (block - anchor.block) * audio.frames + offset % audio.frames;
    assert.equal(onsets[i], frame, `missing or misplaced onset ${i}`);
    const { dur, tdur } = callbacks[block];
    return { block, frame, elapsedUs: dur, cpuUs: tdur ?? null };
  });
  const [target, repeat] = events.slice(-2);
  if (name === 'sample') {
    const pending = bank.findIndex(s => s.loading.includes('piano_c4'));
    assert(pending >= 0, 'no piano load');
    const ready = bank.slice(pending + 1).find(s => !s.loading.includes('piano_c4'));
    assert(ready && ready.time * rate < target.frame &&
      ![...ready.failed, ...ready.overLimit].some(s => s.name === 'piano_c4'), 'piano not ready before onset');
  }
  if (name === 'signal') assert(signals > 0, 'no follower observations');
  return { startUs: callbacks[start].dur, target, repeat };
}

export function checkTrial({ edit, restart, refusal }, { edits, requests, audio }) {
  assert.equal(audio.frames, 128);
  assert.equal(edits, edit ? 2 : 1);
  assert.deepEqual(requests.map(r => [r.restart, r.decision?.code, r.delivery]), [
    [true, 1, 'accepted'],
    ...(edit || restart ? [[!!restart, refusal ? 6 : 1, refusal ? 'rejected' : 'accepted']] : []),
  ]);
}

export function headroom(callbacks, audio, sampleRate) {
  const quantumUs = (audio?.frames ?? 128) * 1e6 / sampleRate;
  const decisions = new Map(audio?.changes.map((d, i) => [d.block, i ? 'transition' : 'start']));
  const groups = {};
  const overruns = [];
  let longestOverrun = 0, phaseStreak = 0;
  for (const [block, { dur, tdur }] of callbacks.entries()) {
    const phase = !audio ? 'unmapped' : decisions.get(block) ??
      (block < audio.changes[0].block ? 'beforeStart' : 'playing');
    const group = groups[phase] ??= { count: 0, maxUs: 0, above60: 0, above80: 0, above100: 0, longestOverrun: 0 };
    group.count++;
    group.maxUs = Math.max(group.maxUs, dur);
    if (dur > quantumUs * 0.6) group.above60++;
    if (dur > quantumUs * 0.8) group.above80++;
    if (dur > quantumUs) {
      group.above100++;
      const prev = overruns.at(-1);
      const streak = prev?.block === block - 1 ? prev.streak + 1 : 1;
      longestOverrun = Math.max(longestOverrun, streak);
      phaseStreak = streak > 1 && prev.phase === phase ? phaseStreak + 1 : 1;
      group.longestOverrun = Math.max(group.longestOverrun, phaseStreak);
      overruns.push({ block, phase, streak, elapsedUs: dur, cpuUs: tdur ?? null });
    }
  }
  return { quantumUs, groups, overruns, longestOverrun };
}

export function overlaps(callbacks, details) {
  const { pid, tid } = callbacks[0];
  const worklet = details.filter(e => e.pid === pid && e.tid === tid);
  for (const e of worklet) assert(Number.isFinite(e.ts) && Number.isFinite(e.dur) && e.dur >= 0);
  const matches = [];
  for (const [block, { ts, dur }] of callbacks.entries()) {
    const counts = {};
    for (const e of worklet) {
      if (e.ts < ts + dur && ts < e.ts + e.dur) counts[e.name] = (counts[e.name] ?? 0) + 1;
    }
    if (Object.keys(counts).length) matches.push({ block, counts });
  }
  return matches;
}
