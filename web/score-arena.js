const slots = 131, words = 24576, header = 512;
const pages = Math.ceil((header + slots * words) * 4 / 65536);
const GRANT = 0, BASE = 1, REQUEST = 2, RESTART = 3, RUN = 7, ACK = 8, DECISION = 9;
const RATE = 10, FRAMES = 11, POOLS = 12, MASKS = 16 + 256;
export const CURRENT_RUN = 13;
export const LOCAL_SAMPLES = 14;
const decisions = [null, "accepted", "restart-required", "expired", "repeat-too-short", "end-out-of-range", "evaluation-limit", "fault"];

export function createArena() {
  if (!globalThis.crossOriginIsolated) throw Error("Playback requires cross-origin isolation");
  return new WebAssembly.Memory({ initial: pages, maximum: pages, shared: true });
}

export function connectScores(memory, reader, engine, rate, frames) {
  const { read } = new WebAssembly.Instance(reader, { arena: { memory } }).exports;
  engine.player_connect_scores(read);
  return new ScoreReader(memory, engine, rate, frames);
}

export function scoreCompiler(memory, compiler) {
  const a = new Int32Array(memory.buffer);
  const submit = compiler.connect_publisher(a);
  return {
    publish(id, run, restart, wire) {
      const result = submit(id, run, restart, wire, compiler.factory_catalog());
      if (result === "published") return null;
      if (result === "waiting") throw Error("Previous score still pending");
      return JSON.parse(result);
    },
    // Offline hosts and probes have no receipt port. Reading never settles a score.
    decision() {
      if (Atomics.load(a, GRANT) < 0) return null;
      const decision = decisions[a[DECISION]];
      if (!decision) throw Error("Unknown score decision");
      return decision;
    },
  };
}

export class ScoreReader {
  constructor(memory, engine, rate, frames) {
    this.a = new Int32Array(memory.buffer);
    if (Atomics.load(this.a, GRANT) !== 0) throw Error("Score session already initialized");
    this.engine = engine;
    this.a[RATE] = rate;
    this.a[FRAMES] = frames;
    const pools = this.a[POOLS] = engine.player_pools();
    if (pools < 1 || MASKS + pools * 2 > header) throw Error("Invalid voice layout");
    for (let i = 0; i < pools; i++) {
      this.a[MASKS + i] = engine.player_key_mask(i);
      const voices = engine.player_pool_voices(i);
      if (!Number.isInteger(voices) || voices < 1) {
        throw Error("Invalid pool voice count");
      }
      this.a[MASKS + pools + i] = voices;
    }
    this.grant = 1;
    this.run = Atomics.load(this.a, CURRENT_RUN);
    Atomics.store(this.a, GRANT, this.grant);
  }

  enterRun() {
    const run = Atomics.load(this.a, CURRENT_RUN);
    if (run !== this.run) {
      this.engine.player_stop_run();
      this.run = run;
    }
    return run;
  }

  boundary(notify) {
    const a = this.a;
    const word = Atomics.load(a, GRANT);
    // Acquire the publication before its fence, even when no score is pending.
    const current = this.enterRun();
    if (word === this.grant) return false;
    if (word !== -this.grant) throw Error("Lost score grant");
    const engine = this.engine;
    const id = a[REQUEST], run = a[RUN];
    const decision = engine.player_decide(-word, run !== current, a[RESTART]);
    a[DECISION] = decision;
    a[ACK] = id;
    a[BASE] = engine.player_base();
    this.grant = engine.player_grant();
    Atomics.store(a, GRANT, this.grant);
    notify?.(id, decision, run);
    return true;
  }
}
