import { execFileSync } from 'node:child_process';
import { connectScores, scoreCompiler } from '../../web/score-arena.js';
import * as authoring from '../../_build/js/release/build/browser_authoring/browser_authoring.js';

const reader = new WebAssembly.Module(execFileSync('moon-wasm-opt', ['--all-features', 'web/score-reader.wat', '-o', '-']));

export function host(engine) {
  const memory = new WebAssembly.Memory({ initial: 197, maximum: 197, shared: true });
  Atomics.store(new Int32Array(memory.buffer), 13, 1);
  const scores = connectScores(memory, reader, engine, 48000, 128);
  const compiler = scoreCompiler(memory, authoring);
  let id = 0;
  return {
    publish(wire, restart, run = 1) { return compiler.publish(++id, run, restart, wire); },
    decide() {
      if (!scores.boundary()) throw Error('Missing score');
      return compiler.decision();
    },
  };
}
