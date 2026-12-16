import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { arch, cpus, platform, release } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { isDeepStrictEqual } from 'node:util';
import { correlate, DecisionMismatch, timing } from './evidence.mjs';
import { headroom } from './pilot.mjs';
import { interactions, responseSchedule, responseVerdicts } from './response.mjs';
import { limits, workload, sessionBlocks, serviceWindows } from './sustained.mjs';

const digest = data => createHash('sha256').update(data).digest('hex');
export const planId = plan => digest(JSON.stringify(plan));

export function buildDigest(dir) {
  const files = readdirSync(dir, { recursive: true }).sort().filter(path => statSync(join(dir, path)).isFile());
  return digest(JSON.stringify(files.map(path => [path, digest(readFileSync(join(dir, path)))])));
}

const schedule = {
  mode: 'sustained', engine: 'chromium', capture: 'recorded-callback-trace', frames: 128,
  trials: Array.from({ length: 10 }, (_, i) => i), workload,
  limits,
};

export function planFor(version, args, sampleRate, build, design = schedule) {
  return { ...structuredClone(design), id: randomUUID(), version, args, sampleRate, build,
    host: { platform: platform(), release: release(), arch: arch(), cpu: cpus()[0].model },
    output: args.includes('--disable-audio-output') ? 'virtual' : 'browser-default' };
}

const claims = ['decisions', 'steady', 'replace', 'restartRequired', 'restart'];

function decide(trials) {
  return Object.fromEntries(claims.map(phase => {
    const missing = [], evidence = [];
    for (const row of trials) {
      const { trial, windows } = row;
      if (phase === 'decisions') {
        if (row.violation) return [phase, { kind: 'fail', witness: { trial, reason: row.violation } }];
        if (row.decisions) evidence.push({ trial, decisions: row.decisions });
        else missing.push({ trial, reason: row.reason });
        continue;
      }
      if (!windows) {
        missing.push({ trial, reason: row.reason });
        continue;
      }
      const { count, above60, above80 } = windows[phase];
      const sample = { trial, count, above60, above80 };
      if (above60 * 100 > count || (phase === 'steady' && above80 * 1000 > count)) {
        return [phase, { kind: 'fail', witness: sample }];
      }
      evidence.push(sample);
    }
    return [phase, missing.length ? { kind: 'inconclusive', missing } : { kind: 'pass', evidence }];
  }));
}

function observe(plan, trial, capture) {
  const row = { trial };
  const missing = reason => ({ ...row, reason });
  if (!capture) return missing('absent or truncated capture');
  if (capture.trial !== trial) return missing('wrong trial ID');
  const { logs, timeline } = capture;
  if (capture.campaign !== planId(plan) || ['mode', 'engine', 'version', 'args', 'sampleRate'].some(
    key => !isDeepStrictEqual(capture[key], plan[key])) || timeline?.details !== undefined) return missing('wrong campaign or profile');
  if (!['main', 'draft', 'compiler', 'worklet'].every(key => Array.isArray(logs?.[key]) &&
    logs[key].every(word => (word >>> 0) === word))) return missing('invalid capture words');
  if (logs.worklet[7] !== plan.frames) return missing('wrong or missing block size');
  let history, groups, callbacks;
  try {
    if (plan.mode === 'response') return interactions(plan, capture);
    history = correlate(logs);
    if (history.edits) return missing('unexpected editor activity');
    if (capture.unexpectedReceipt !== undefined) {
      const { expected, receipt } = capture.unexpectedReceipt ?? {};
      assert(expected === history.requests.at(-1)?.id && Number.isInteger(receipt?.id?.value) &&
        typeof receipt.state === 'string' && Number.isInteger(receipt.rejectedCount), 'invalid receipt evidence');
      assert(receipt.id.value !== expected || receipt.state !== 'Playing' || receipt.rejectedCount > 0,
        'inconsistent receipt evidence');
      throw new DecisionMismatch(`request ${expected}: ${JSON.stringify(receipt)}`);
    }
    groups = sessionBlocks(history);
    row.decisions = history.audio.changes.length;
    row.underruns = capture.underruns ?? null;
    row.gaps = history.audio.gaps;
    if (!Array.isArray(timeline?.events) || !timeline.events.every(e => typeof e?.name === 'string' &&
      Number.isInteger(e.pid) && Number.isInteger(e.tid))) return missing('invalid trace');
    ({ callbacks } = timing(timeline, history.audio));
  } catch (error) {
    if (error instanceof DecisionMismatch) return { trial, violation: error.message, reason: 'invalid musical outcome' };
    if (!(error instanceof assert.AssertionError)) throw error;
    return missing(error.message);
  }
  return { ...row, windows: serviceWindows(groups, callbacks, plan.sampleRate),
    timings: headroom(callbacks, history.audio, plan.sampleRate) };
}

export function evaluate(plan, read) {
  const response = plan.mode === 'response';
  const design = response ? responseSchedule(plan.workload.orbit) : schedule;
  for (const [key, value] of Object.entries(design)) assert.deepEqual(plan[key], value, `unexpected ${key}`);
  assert(Number.isSafeInteger(plan.sampleRate) && plan.sampleRate > 0);
  const trials = plan.trials.map(trial => observe(plan, trial, read(trial)));
  return { plan, trials, verdicts: response ? responseVerdicts(trials) : decide(trials) };
}

export function report(dir) {
  const plan = JSON.parse(readFileSync(join(dir, 'plan.json'), 'utf8'));
  assert.equal(plan.build, buildDigest(join(dir, 'recorded')), 'different build');
  return evaluate(plan, trial => {
    try {
      return JSON.parse(readFileSync(join(dir, `session-${trial}.json`), 'utf8'));
    } catch (error) {
      if (error.code !== 'ENOENT' && !(error instanceof SyntaxError)) throw error;
      return null;
    }
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  console.log(JSON.stringify(report(process.argv[2]), null, 2));
}
