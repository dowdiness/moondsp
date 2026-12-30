import { expect, test } from "@playwright/test";
import { readFile } from "node:fs/promises";
import type * as SoundRing from "../../sound-ring.js";

// Static Node imports treat this directly served worklet ES module as CommonJS.
const source = await readFile(new URL("../../sound-ring.js", import.meta.url));
const { BLOCK_FRAMES, RingControl, RingReader, RingWriter, createRing } = await import(
  `data:text/javascript;base64,${source.toString("base64")}`
) as typeof SoundRing;

const RATE = 48000;

type Taken = Readonly<{ run: number; at: number; frames: number; context: number; fadesIn: boolean }>;


/** The page, the engine and the callback, which can come between any two words of the others. */
class World {
  readonly ring;
  readonly page;
  readonly engine;
  readonly reader;
  readonly taken: Taken[] = [];
  context = 0;
  wanted = 0;
  newest = 0;
  /** For each block of the ring what the engine wrote there. */
  private readonly rendered: { run: number; at: number }[] = [];
  private rendering = { run: 0, at: 0 };
  /** Starts on their way to the engine. */
  mail: number[] = [];
  /** Runs up to this one were stopped. No block that begins after that may have them. */
  private stopped = 0;
  private over = 0;

  constructor(rate = RATE) {
    this.ring = createRing(rate);
    this.page = new RingControl(this.ring);
    this.engine = new RingWriter(this.ring, rate);
    this.reader = new RingReader(this.ring);
    const copy = this.reader.copy.bind(this.reader);
    this.reader.copy = (left, right, context, fadesIn) => {
      const { next } = this.reader;
      const { run, at } = this.rendered[this.slot(next)];
      for (let more = 0; more < left.length; more += BLOCK_FRAMES) {
        const block = this.rendered[this.slot(next + more)];
        if (block.run !== run || block.at !== at + more) throw Error(`run ${run} at ${at} goes on as run ${block.run} at ${block.at}`);
      }
      if (run <= this.over) throw Error(`run ${run} is heard after it was stopped`);
      this.taken.push({ run, at, frames: left.length, context, fadesIn });
      copy(left, right, context, fadesIn);
    };
  }

  private get frames(): number { return this.ring.samples.byteLength / 8; }
  private slot(frame: number): number { return (frame & (this.frames - 1)) / BLOCK_FRAMES; }

  stop(): void {
    this.wanted = 0;
    this.page.stop(this.newest);
    this.stopped = this.newest;
  }
  want(run: number): void {
    this.wanted = run;
    if (run) this.page.want(run); else this.page.hush();
  }
  start(): void {
    this.newest += 1;
    this.mail.push(this.newest);
    this.want(this.newest);
  }
  /** One block of the engine, or the start of a run. */
  turn(): void {
    const run = this.mail.shift();
    if (run) {
      this.engine.start(run);
      this.rendering = { run, at: 0 };
    }
    this.engine.learn();
    if (!this.engine.isDue()) return;
    this.rendered[this.slot(this.engine.frame)] = { ...this.rendering };
    this.rendering.at += BLOCK_FRAMES;
    this.engine.write(new Float32Array(BLOCK_FRAMES), new Float32Array(BLOCK_FRAMES));
  }
  callback(frames = BLOCK_FRAMES): void {
    this.over = this.stopped;
    this.reader.read(new Float32Array(frames), new Float32Array(frames), this.context);
    this.context += frames;
  }
  play(blocks: number): void {
    for (let i = 0; i < blocks; i++) { this.turn(); this.turn(); this.callback(); }
  }
  /** Fill the ring without a callback. */
  settle(): void { for (let i = 0; i < 200; i++) this.turn(); }
}

const words = { store: Atomics.store, load: Atomics.load };
/** Runs `work`, and `between` before its `n`th word for each kind. */
function interrupted(work: () => void, n: number, between: () => void): boolean {
  let count = 0;
  let inside = false;
  const step = () => {
    if (inside || count++ !== n) return;
    inside = true;
    between();
    inside = false;
  };
  Atomics.store = ((...args: Parameters<typeof words.store>) => { step(); return words.store(...args); }) as typeof Atomics.store;
  Atomics.load = ((...args: Parameters<typeof words.load>) => { step(); return words.load(...args); }) as typeof Atomics.load;
  try { work(); } finally { Object.assign(Atomics, words); }
  return count > n;
}

/** What was heard is each run from its beginning, without a frame missing or twice. */
function expectWhole(world: World): void {
  let run = 0;
  let next = 0;
  for (const block of world.taken) {
    const begins = block.run > run && block.at === 0 && !block.fadesIn;
    const goesOn = block.run === run && block.at === next;
    if (!begins && !goesOn) throw Error(`after frame ${next} of run ${run}: ${JSON.stringify(block)}`);
    run = block.run;
    next = block.at + block.frames;
  }
}

test("a run is heard from its first frame, and the engine stays 60 ms ahead", () => {
  const world = new World();
  world.start();
  world.play(200);
  expectWhole(world);
  expect(world.taken.length).toBeGreaterThan(180);
  expect(world.page.statistics()).toEqual({ misses: 0, leadFrames: 23 * BLOCK_FRAMES });
  world.settle();
  expect(world.engine.frame - world.reader.next).toBe(23 * BLOCK_FRAMES);
});

test("after a stop nothing of the old run is heard", () => {
  const world = new World();
  world.start();
  world.play(60);
  world.stop();
  world.start();
  const before = world.taken.length;
  for (let i = 0; i < 12; i++) world.callback();
  expect(world.taken.length).toBe(before);
  world.play(60);
  expect(world.taken[before].run).toBe(2);
  expectWhole(world);
  expect(world.page.statistics().misses).toBe(0);
});

test("a restart goes on with the old run until the new one is whole, and counts no miss", () => {
  for (const slow of [0, 60]) {
    const world = new World();
    world.start();
    world.play(60);
    world.settle();
    world.start();
    const before = world.taken.length;
    for (let i = 0; i < 10 + slow; i++) world.callback();
    expect(world.taken.slice(before).every(block => block.run === 1)).toBe(true);
    expect(world.taken.length - before).toBe(slow ? 23 : 10);
    world.play(60);
    expect(world.taken.at(-1)!.run).toBe(2);
    expectWhole(world);
    expect(world.page.statistics().misses).toBe(0);
  }
});

test("a run that is overtaken by another start is not heard behind the old one", () => {
  const world = new World();
  world.start();
  world.play(60);
  world.settle();
  world.start();
  world.settle();
  world.start();
  for (let i = 0; i < 60; i++) world.callback();
  world.play(60);
  expectWhole(world);
  expect(new Set(world.taken.map(block => block.run))).toEqual(new Set([1, 3]));
  expect(world.page.statistics().misses).toBe(0);
});

test("a miss takes nothing, is counted once, and makes the lead longer up to 200 ms", () => {
  const world = new World();
  world.start();
  world.play(60);
  const leads = [];
  for (let i = 1; i <= 10; i++) {
    for (let n = 0; n < 100; n++) world.callback();
    expect(world.page.statistics().misses).toBe(i);
    world.settle();
    leads.push(world.page.statistics().leadFrames);
    world.play(20);
  }
  expectWhole(world);
  expect(leads[0]).toBe(31 * BLOCK_FRAMES);
  expect(leads.at(-1)).toBe(75 * BLOCK_FRAMES);
});

/** After so many misses that the engine is as far ahead as it ever goes. */
function atLongestLead(rate: number): World {
  const world = new World(rate);
  world.start();
  world.play(100 * rate / RATE);
  for (let i = 0; i < 8; i++) {
    for (let n = 0; n < 100 * rate / RATE; n++) world.callback();
    while (world.engine.isDue()) world.turn();
    world.play(1);
  }
  while (world.engine.isDue()) world.turn();
  return world;
}

for (const rate of [44100, 48000, 88200, 96000, 192000, 384000]) {
  test(`at ${rate} Hz the old run and the longest lead of a new one have room side by side`, () => {
    const world = atLongestLead(rate);
    const { leadFrames } = world.page.statistics();
    expect(leadFrames / rate).toBeCloseTo(0.2, 2);
    expect(world.engine.frame - world.reader.next).toBe(leadFrames);
    world.start();
    for (let i = 1; i < leadFrames / BLOCK_FRAMES; i++) world.turn();
    const before = world.taken.length;
    for (let i = 0; i < 10; i++) world.callback();
    expect(world.taken.slice(before).map(block => block.run)).toEqual(Array(10).fill(1));
    world.play(100);
    expect(world.taken.at(-1)!.run).toBe(2);
    expectWhole(world);
  });
}

test("starts that overtake each other do not use up the room of the old run", () => {
  const world = atLongestLead(RATE);
  const before = world.taken.length;
  for (let i = 0; i < 50; i++) {
    world.start();
    for (let n = 0; n < 60; n++) world.turn();
    world.callback();
  }
  expect(world.taken.slice(before).map(block => block.run)).toEqual(Array(50).fill(1));
  world.play(100);
  expect(world.taken.at(-1)!.run).toBe(world.newest);
  expectWhole(world);
});

test("the edges where sound stops and goes on do not click, and a beginning keeps its edge", () => {
  const ring = createRing(RATE);
  const page = new RingControl(ring), engine = new RingWriter(ring, RATE), reader = new RingReader(ring);
  const [left, right] = [1, -1].map(sample => new Float32Array(BLOCK_FRAMES).fill(sample));
  const ones = () => { while (engine.isDue()) engine.write(left, right); };
  const block = () => {
    const left = new Float32Array(BLOCK_FRAMES), right = new Float32Array(BLOCK_FRAMES);
    reader.read(left, right, 0);
    expect(right.every((value, i) => value === -left[i])).toBe(true);
    return left;
  };
  const steps = (left: Float32Array) => left.slice(1).map((value, i) => value - left[i]);
  page.want(1);
  engine.start(1);
  ones();
  expect(block()).toEqual(new Float32Array(BLOCK_FRAMES).fill(1));
  page.hush();
  const down = block();
  expect([down[0], down.at(-1)]).toEqual([1 - 1 / BLOCK_FRAMES, 0]);
  expect(Math.min(...steps(down))).toBeCloseTo(-1 / BLOCK_FRAMES, 6);
  expect(block()).toEqual(new Float32Array(BLOCK_FRAMES));
  page.want(1);
  const up = block();
  expect([up[0], up.at(-1)]).toEqual([1 / BLOCK_FRAMES, 1]);
  // From one run to another: the last value of the old one lies over the first block.
  page.want(2);
  engine.start(2);
  ones();
  const across = block();
  expect([across[0], across.at(-1)]).toEqual([2 - 1 / BLOCK_FRAMES, 1]);
});

test("a start that is paused before it is heard keeps its first frame and its edge", () => {
  const world = new World();
  world.start();
  world.settle();
  world.want(0);
  for (let i = 0; i < 5; i++) world.callback();
  expect(world.taken).toEqual([]);
  world.want(1);
  world.play(5);
  expect(world.taken[0]).toMatchObject({ run: 1, at: 0, fadesIn: false });
});

test("the callback can come between any two words of a start", () => {
  // The old run has 23 blocks left.
  for (const slow of [0, 19, 21, 22, 23, 40]) {
    for (const frames of [128, 512]) {
      let n = 0;
      for (;; n++) {
        const world = new World();
        world.start();
        world.play(60);
        world.settle();
        // The page asks, and the old run may run out before the engine answers.
        world.start();
        for (let i = 0; i < slow; i++) world.callback();
        const reached = interrupted(() => { for (let i = 0; i < 40; i++) world.turn(); }, n, () => world.callback(frames));
        world.play(40);
        expectWhole(world);
        expect(world.taken.at(-1)!.run).toBe(2);
        expect(world.page.statistics().misses).toBe(0);
        if (!reached) break;
      }
      expect(n).toBeGreaterThan(4);
    }
  }
});

test("the engine can start a run between any two words that the callback reads", () => {
  // The callback has seen none of this run, or is about to go to the one before it.
  for (const isAnother of [false, true]) {
    for (const slow of [0, 22, 23, 40]) {
      let n = 0;
      for (;; n++) {
        const world = new World();
        world.start();
        world.play(60);
        world.settle();
        world.start();
        for (let i = 0; i < slow; i++) world.callback();
        if (isAnother) world.settle();
        const reached = interrupted(() => world.callback(), n, () => {
          if (isAnother) world.start();
          world.settle();
        });
        world.play(40);
        expectWhole(world);
        expect(world.taken.at(-1)!.run).toBe(world.newest);
        expect(world.page.statistics().misses).toBe(0);
        if (!reached) break;
      }
      expect(n).toBeGreaterThan(isAnother ? 5 : 2);
    }
  }
});

test("frames that are heard have the time at which they were taken, whatever came between", () => {
  const world = new World();
  world.start();
  world.play(40);
  const first = (block: Taken) => block.at + (block.run === 1 ? 0 : world.reader.begin);
  const last = () => world.taken.at(-1)!;
  expect(world.page.heard(1, first(last()))).toBe(last().context);
  expect(world.page.heard(1, world.reader.next)).toBe("ahead");
  expect(world.page.until(world.reader.next + 256)).toBe(256);
  // A pause, and then a miss.
  world.want(0);
  for (let i = 0; i < 100; i++) world.callback();
  expect(world.page.heard(1, world.reader.next)).toBe("ahead");
  world.want(1);
  world.play(3);
  expect(world.page.heard(1, first(last()))).toBe(last().context);
  for (let i = 0; i < 100; i++) world.callback();
  world.settle();
  world.play(3);
  expect(world.page.heard(1, first(last()))).toBe(last().context);
  // What the engine had rendered of the old run is not taken for heard after a restart.
  const unheard = world.reader.next;
  world.start();
  expect(world.page.heard(2, unheard + 5000)).toBe("ahead");
  world.play(60);
  expect(world.page.heard(1, unheard)).toBe("gone");
  expect(world.page.heard(2, first(last()))).toBe(last().context);
});

test("frame numbers may wrap", () => {
  const world = new World();
  world.engine.frame = world.reader.next = 0x7fffffff - 40 * BLOCK_FRAMES + 1;
  new Int32Array(world.ring.words).fill(world.engine.frame, 3, 4).fill(world.engine.frame, 5, 6);
  world.start();
  world.play(200);
  expect(world.reader.next).toBeLessThan(0);
  expectWhole(world);
  expect(world.taken.length).toBeGreaterThan(180);
  expect(world.page.heard(1, world.reader.next - BLOCK_FRAMES)).toBe(world.taken.at(-1)!.context);
});

test("any order of what the three do", () => {
  let seed = 1;
  const random = (below: number) => {
    seed = Math.imul(seed ^ (seed >>> 15), 0x2c1b3c6d) + 0x9e3779b9 | 0;
    return (seed >>> 8) % below;
  };
  let runs = 0;
  for (let game = 0; game < 100; game++) {
    const world = new World();
    const page = () => {
      switch (random(8)) {
        case 0: if (random(2)) world.stop(); world.start(); break;
        case 1: world.want(0); break;
        case 2: if (world.newest) world.want(world.newest); break;
      }
    };
    const engine = () => { for (let i = random(9); i > 0; i--) world.turn(); };
    const callback = () => world.callback(BLOCK_FRAMES << random(3));
    // Nobody comes in between their own words.
    const actors = [page, engine, engine, callback];
    for (let i = 0; i < 400; i++) {
      const actor = actors[random(4)];
      const others = actors.filter(other => other !== actor);
      const between = others[random(others.length)];
      interrupted(actor, random(12), between);
    }
    if (!world.newest) world.start();
    world.want(world.newest);
    world.settle();
    world.play(30);
    expectWhole(world);
    expect(world.taken.at(-1)!.run).toBe(world.newest);
    runs += new Set(world.taken.map(block => block.run)).size;
  }
  // Most games hear several runs.
  expect(runs).toBeGreaterThan(300);
});
