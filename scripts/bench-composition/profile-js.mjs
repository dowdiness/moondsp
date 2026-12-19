// Run separately from timing. Pass the generated probe and a checked f32le
// render. Use node --trace-gc for a collection trace, or add --sample for
// a statistical heap profile. Neither method counts individual allocations.
import assert from 'node:assert/strict';
import { readFileSync, realpathSync } from 'node:fs';
import { Session } from 'node:inspector/promises';
import { pathToFileURL } from 'node:url';

const args = process.argv.slice(2);
const stereo = args.includes('--stereo');
const [probe, reference, flag] = args.filter(arg => arg !== '--stereo');
const url = pathToFileURL(realpathSync(probe)).href;
const expected = readFileSync(reference);
const frames = expected.length / (stereo ? 8 : 4);
assert.ok(frames > 0 && frames % 128 === 0);
const sample = flag === '--sample';
const wasm = probe.endsWith('.wasm');
assert.ok(!flag || (sample && !wasm), 'sample only a JS module');
const m = wasm ? new WebAssembly.Instance(new WebAssembly.Module(readFileSync(probe))).exports
  : await import(url);

async function profile(label, action) {
  if (!sample) {
    console.log('begin', label);
    action();
    console.log('end', label);
    return;
  }
  const session = new Session();
  session.connect();
  try {
    await session.post('HeapProfiler.startSampling', {
      samplingInterval: 8192,
      includeObjectsCollectedByMajorGC: true,
      includeObjectsCollectedByMinorGC: true,
    });
    action();
    const {profile} = await session.post('HeapProfiler.stopSampling');
    // Count descendants too, e.g. calls into built-in arithmetic functions.
    const sites = new Map();
    function visit(node, inside) {
      const active = inside || node.callFrame.url === url;
      if (active) sites.set(node.id, node);
      for (const child of node.children) visit(child, active);
    }
    visit(profile.head, false);
    const samples = profile.samples.filter(s => sites.has(s.nodeId));
    const estimatedBytes = samples.reduce((sum, s) => sum + s.size, 0);
    const largestSites = [...sites.values()].filter(node => node.selfSize > 0)
      .sort((a, b) => b.selfSize - a.selfSize).slice(0, 5)
      .map(({callFrame, selfSize}) => ({
        callee: callFrame.functionName, line: callFrame.lineNumber + 1, selfSize,
      }));
    console.log(JSON.stringify({label, samples: samples.length, estimatedBytes, largestSites}));
  } finally {
    session.disconnect();
  }
}

function compare() {
  for (let i = 0; i < expected.length / 4; i++) {
    if ((m.sample_bits(i) >>> 0) !== expected.readUInt32LE(4 * i)) {
      throw Error('probe differs at channel ' + Math.floor(i / frames) + ', frame ' + i % frames);
    }
  }
}

function replay() {
  m.restart();
  m.play(0, frames, 128);
}

m.construct();
await profile('first', () => m.play(0, frames, 128));
compare();
for (let i = 0; i < 12; i++) replay();
await profile('four-replays', () => {
  for (let i = 0; i < 4; i++) replay();
});
compare();
console.log('matched', frames, 'frames');
