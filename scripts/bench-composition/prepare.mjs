// Time one construction after runtime and host buffers are ready. Every
// sample has fresh module state. Keep preparation out of render timings.
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

const [out, paths] = process.argv.slice(2);
const rows = ['case,target,trial,construct_us'];
for (const row of readFileSync(paths, 'utf8').trim().split('\n')) {
  const key = row.split('|')[0];
  const dir = out + '/' + key;
  const wasm = new WebAssembly.Module(readFileSync(dir + '/probe.wasm'));
  for (let i = 0; i < 20; i++) {
    const us = execFileSync(dir + '/native', ['--construct'], {encoding: 'utf8'}).trim();
    rows.push([key, 'native', i, us].join(','));
    const js = await import(pathToFileURL(dir + '/probe.mjs').href + '?trial=' + i);
    const instance = new WebAssembly.Instance(wasm);
    for (const [target, m] of [['wasm-gc', instance.exports], ['js', js]]) {
      const start = performance.now();
      m.construct();
      const elapsed = performance.now() - start;
      rows.push([key, target, i, (elapsed * 1000).toFixed(6)].join(','));
    }
  }
}
writeFileSync(out + '/prepare.csv', rows.join('\n') + '\n');
