import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';

const [mode, work, wasm] = process.argv.slice(2);
const warm = 256, blocks = 1024, discard = 3, runs = 9;

async function load(path) {
  const { instance } = await WebAssembly.instantiate(readFileSync(path), {
    spectest: { print_char() {} },
    'moonbit:ffi': { make_closure: (fn, closure) => fn.bind(null, closure) },
  });
  return instance.exports;
}

const plain = await load(wasm);
const counted = await load(`${work}/count.wasm`);
const counters = Object.entries(counted).filter(([k]) => k.startsWith('alloc:'));
const allocations = () => counters.reduce((n, [, g]) => n + Number(g.value), 0);

function native(binary, voices, speed, n) {
  const args = [voices, speed, n, warm, blocks].map(String);
  return execFileSync(`${work}/${binary}`, args, { encoding: 'utf8' })
    .trim().split('\n').map(row => row.split(' ').map(Number));
}

function timeWasm(voices, speed) {
  const start = performance.now();
  plain.prepare(voices, speed);
  const init = (performance.now() - start) * 1000;
  plain.render(warm);
  const then = performance.now();
  const sum = plain.render(blocks);
  const steady = (performance.now() - then) * 1000 / blocks;
  plain.clear_pool();
  return [init, steady, sum];
}

function countWasm(voices, speed) {
  const before = allocations();
  counted.prepare(voices, speed);
  const setup = allocations() - before;
  counted.render(warm);
  const start = allocations();
  const sum = counted.render(blocks);
  const calls = allocations() - start;
  counted.clear_pool();
  return [setup, calls, '-', sum];
}

// Median and interquartile range of nine independent pool lifetimes.
function stats(rows, column) {
  const sorted = rows.slice(discard).map(r => r[column]).sort((a, b) => a - b);
  return [4, 2, 6].map(i => sorted[i].toFixed(3));
}

console.log('input,target,voices,speed,init_us,init_p25,init_p75,us_per_block,block_p25,block_p75,init_allocs,allocs_1024_blocks,live_B,energy');
for (const target of ['native', 'wasm-gc']) {
  for (const speed of [1, 1.5, -1]) {
    for (const voices of [1, 4, 8, 16]) {
      const times = target === 'native'
        ? native('native', voices, speed, runs + discard)
        : Array.from({ length: runs + discard }, () => timeWasm(voices, speed));
      const counts = target === 'native'
        ? native('count', voices, speed, 1)[0].slice(2)
        : countWasm(voices, speed);
      assert(counts[0] > 0 && counts[3] > 0 && Number.isFinite(counts[3]));
      for (const row of times) assert.equal(row.at(-1), counts[3]);
      console.log([mode, target, voices, speed, ...stats(times, 0), ...stats(times, 1), ...counts].join(','));
    }
  }
}
