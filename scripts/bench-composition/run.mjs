import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync, appendFileSync, statSync } from 'node:fs';

const dir = process.argv[2];
const batch = Number(process.argv[3]);
assert.ok([1, 2, 3, 4].includes(batch));
const meters = process.argv[4] === 'meters';
const duet = process.argv[4] === 'duet';
const frames = duet ? 576000 : 262144, warm = 5, runs = 5;
const forms = duet ? ['direct', 'record'] : meters ? ['direct', 'generic'] : ['direct', 'generic', 'function', 'wrapped'];
const paths = duet ? ['gentle', 'strong'] : meters ? ['48000', '44100'] : ['echo', 'pole', 'phasor', 'pm'];
const observations = size => size === 1 ? 16384 : frames / size;
const load = file => new WebAssembly.Instance(new WebAssembly.Module(readFileSync(file))).exports;
const values = (cmd, args) => execFileSync(cmd, args.map(String), {encoding: 'utf8'}).trim().split(/\s+/).map(Number);

function auditWasm(path, size) {
  const m = load(path + '/count.wasm');
  const counters = Object.entries(m).filter(([k]) => k.startsWith('alloc:'));
  const total = () => counters.reduce((s, [, g]) => s + Number(g.value), 0);
  function delta(action) {
    const start = total();
    action();
    return total() - start;
  }
  const play = () => m.play(0, frames, size);
  const setup = delta(m.construct), cold = delta(play);
  const hash = m.fingerprint() >>> 0;
  const reset = delta(m.restart), hot = delta(play);
  assert.equal(m.fingerprint() >>> 0, hash);
  return [setup, null, cold, reset, hot, hash];
}

function timeWasm(path, size) {
  const m = load(path + '/probe.wasm');
  const blocks = frames / size;
  const sweeps = [], times = new Float64Array(observations(size));
  m.construct();
  let hash;
  for (let i = -warm; i < runs; i++) {
    m.restart();
    const start = performance.now();
    m.play(0, frames, size);
    const elapsed = performance.now() - start;
    if (i >= 0) sweeps.push(1000 * elapsed / blocks);
    const h = m.fingerprint() >>> 0;
    if (hash !== undefined) assert.equal(h, hash);
    hash = h;
  }
  // Warming the loop inside Wasm does not warm the JS-to-Wasm wrapper.
  // Cross V8's 1000-call transition before collecting individual maxima.
  for (let pass = 0; pass < 3; pass++) {
    m.restart();
    for (let i = 0; i < times.length; i++) {
      const start = performance.now();
      m.play(i * size, (i + 1) * size, size);
      times[i] = 1000 * (performance.now() - start);
    }
    if (times.length < blocks) m.play(times.length * size, frames, size);
    assert.equal(m.fingerprint() >>> 0, hash);
  }
  const bits = new Uint32Array(frames);
  for (let i = 0; i < frames; i++) bits[i] = m.sample_bits(i);
  return {hash, sweeps, times: Array.from(times), trace: Buffer.from(bits.buffer)};
}

function timeNative(path, size) {
  const file = path + '/output.bin';
  const [hash, ...data] = values(path + '/native', [size, warm, runs, file]);
  return {hash, sweeps: data.slice(0, runs), times: data.slice(runs), trace: readFileSync(file)};
}

function compare(a, b, tag) {
  if (a.equals(b)) return;
  let first = -1, peak = 0;
  for (let i = 0; i < a.length; i += 4) {
    if (a.readUInt32LE(i) !== b.readUInt32LE(i) && first < 0) first = i;
    peak = Math.max(peak, Math.abs(a.readFloatLE(i) - b.readFloatLE(i)));
  }
  throw Error(`${tag} frame ${first / 4} expected ${a.readFloatLE(first)}, got ${b.readFloatLE(first)}, max abs ${peak}`);
}

const sizes = meters || duet ? [128, 64, 256, 1] : [128, 64, 256];
const log = dir + '/raw.jsonl';
if (batch === 1) writeFileSync(log, '');
for (const size of sizes) {
  for (const workload of paths) {
    for (const target of ['native', 'wasm-gc']) {
      const native = target === 'native';
      const base = `${dir}/${workload}-${target}.bin`;
      const cells = forms.map(form => {
        const path = `${dir}/${workload}-${form}`;
        const [setup, liveBytes, cold, reset, hot, hash] = native
          ? values(path + '/count', [size, warm, runs, '-']) : auditWasm(path, size);
        assert.ok(setup > 0, path + ' has no setup allocation control');
        const bytes = native
          ? Number(execFileSync('size', [path + '/probe.o'], {encoding: 'utf8'}).trim().split('\n')[1].trim().split(/\s+/)[0])
          : statSync(path + '/probe.wasm').size;
        return {target, workload, size, form, setup, liveBytes, cold, reset, hot, hash, bytes};
      });
      for (let round = 0; round < forms.length; round++) {
        for (let i = 0; i < forms.length; i++) {
          const cell = cells[(i + round) % forms.length];
          const path = `${dir}/${workload}-${cell.form}`;
          const {hash, sweeps, times, trace} = (native ? timeNative : timeWasm)(path, size);
          assert.equal(times.length, observations(size));
          assert.equal(sweeps.length, runs);
          assert.equal(trace.length, frames * 4);
          if (batch === 1 && round === 0 && size === 128 && cell.form === 'direct') writeFileSync(base, trace);
          compare(readFileSync(base), trace, `${target} ${workload} ${size} ${cell.form} ${round}`);
          assert.equal(hash, cell.hash, path + ' counted vs plain');
          appendFileSync(log, JSON.stringify({...cell, batch, round, sweeps, times}) + '\n');
        }
      }
      console.log(batch, target, size, workload, 'matched', cells[0].hash);
    }
  }
}

if (batch < 4) process.exit(0);
const rows = readFileSync(log, 'utf8').trim().split('\n').map(line => JSON.parse(line));
const mean = xs => xs.reduce((a, b) => a + b) / xs.length;
const median = sorted => (sorted[Math.floor((sorted.length - 1) / 2)] + sorted[Math.floor(sorted.length / 2)]) / 2;
const tickKey = duet ? 'preset' : 'rate';
const ticks = [`target,${tickKey},form,ordinary_n,ordinary_median_us,tick_n,tick_median_us`];
const summary = ['target,frames,path,form,mean_us,sd_us,median_us,max_sweep_us,ratio,p99_block_us,max_block_us,setup,live_B,cold,reset,hot,code_B,hash'];
for (const r of rows.filter(r => r.batch === 1 && !r.round)) {
  const group = rows.filter(t => t.size === r.size && t.target === r.target && t.workload === r.workload);
  const matches = group.filter(t => t.form === r.form);
  assert.equal(new Set(matches.map(m => m.batch * forms.length + m.round)).size, 4 * forms.length);
  assert.equal(matches.length, 4 * forms.length);
  assert.ok(matches.every(m => m.setup === r.setup && m.liveBytes === r.liveBytes && m.bytes === r.bytes));
  const sweeps = matches.flatMap(t => t.sweeps).sort((a, b) => a - b);
  const blocks = matches.flatMap(t => t.times).sort((a, b) => a - b);
  const avg = mean(sweeps);
  const sd = Math.sqrt(sweeps.reduce((sum, x) => sum + (x - avg) ** 2, 0) / (sweeps.length - 1));
  const ratio = avg / mean(group.filter(t => t.form === 'direct').flatMap(t => t.sweeps));
  if (r.size === 1) {
    const fs = duet ? 48000 : Number(r.workload);
    const ordinary = [], readout = [];
    for (const run of matches) run.times.forEach((us, i) => {
      const tick = Math.floor((i + 1) * 1000 / fs) > Math.floor(i * 1000 / fs);
      (tick ? readout : ordinary).push(us);
    });
    const split = [ordinary, readout].flatMap(xs => [xs.length, median(xs.sort((a, b) => a - b)).toFixed(6)]);
    ticks.push([r.target, r.workload, r.form, ...split].join(','));
  }
  const stats = [avg, sd, median(sweeps), sweeps.at(-1), ratio,
    blocks[Math.ceil(.99 * blocks.length) - 1], blocks.at(-1)];
  const counts = ['cold', 'reset', 'hot'].map(key => Math.max(...matches.map(m => m[key])));
  summary.push([r.target, r.size, r.workload, r.form, ...stats.map(n => n.toFixed(6)),
    r.setup, r.liveBytes, ...counts, r.bytes, r.hash].join(','));
}
writeFileSync(dir + '/summary.csv', summary.join('\n') + '\n');
if (meters || duet) writeFileSync(dir + '/ticks.csv', ticks.join('\n') + '\n');
assert.ok(rows.every(r => r.cold === 0 && r.reset === 0 && r.hot === 0), 'allocation during render or reset, see summary.csv');
