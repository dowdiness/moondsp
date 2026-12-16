import { ScoreReader as Reader } from "./score-arena.js";
export { createArena } from "./score-arena.js";
export class ScoreReader extends Reader {
  constructor(memory, helper, module, imports) {
    const { read } = new WebAssembly.Instance(helper, { arena: { memory } }).exports;
    const probe = new WebAssembly.Instance(module, { ...imports, arena: { read } }).exports;
    Atomics.store(new Int32Array(memory.buffer), 13, 1);
    super(memory, probe, probe.rate(), probe.frames());
  }
}
