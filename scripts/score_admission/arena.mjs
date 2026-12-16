import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { ScoreReader } from "../../web/score-arena.js";

const [work, wasm] = process.argv.slice(2);
const compiler = await import(`${work}/compiler.mjs`);
const load = path => new WebAssembly.Module(readFileSync(path));
const helper = load(`${work}/reader.wasm`);
const fail = message => { throw Error(message); };
const loop = 'note("60").gain(ramp)';
const song = 'song(section("a",1,note("62").gain(0.5).pan(ramp)),part("p","a"))';

function exercise(module, counted) {
  const memory = new WebAssembly.Memory({ initial: 197, maximum: 197, shared: true });
  const a = new Int32Array(memory.buffer);
  a.fill(-1, 512);
  const { read } = new WebAssembly.Instance(helper, { arena: { memory } }).exports;
  const probe = new WebAssembly.Instance(module, { spectest: { print_char() {} }, arena: { read } }).exports;
  Atomics.store(a, 13, 1);
  const reader = new ScoreReader(memory, probe, probe.rate(), probe.frames());
  const publish = compiler.connect_publisher(a);
  const catalog = compiler.factory_catalog();
  const engine = reader.engine;
  const counters = Object.entries(engine).filter(([k]) => k.startsWith("alloc:"));
  if (counted) assert.ok(counters.length);
  for (const [, c] of counters) c.value = 0n;
  let id = 0;
  function submit(text, restart, expected, advance) {
    const slot = a[0], base = a[1];
    let draft;
    compiler.create_draft(text, catalog, d => { draft = d; }, fail);
    const sender = expected === "expired" ? 0 : 1;
    const wire = JSON.parse(compiler.prepare_playback(draft)).input;
    advance?.();
    assert.equal(publish(++id, sender, restart, wire, catalog), "published");
    assert.equal(Atomics.load(a, 0), -slot);
    const offset = 512 + (slot - 1) * 24576;
    const image = a.slice(offset, offset + a[4]);
    const header = a.slice(0, 512);
    assert.equal(publish(id + 1, 1, !restart, "invalid", catalog), "waiting");
    assert.deepEqual(a.subarray(offset, offset + image.length), image);
    assert.deepEqual(a.subarray(0, 512), header);
    let receipt;
    assert.equal(reader.boundary((request, decision, run) => {
      assert.equal(request, id);
      assert.equal(run, sender);
      assert.equal(decision, a[9]);
      assert.ok(Atomics.load(a, 0) > 0);
      assert.equal(a[8], id);
      receipt = [null, "accepted", "restart-required", "expired"][decision];
    }), true);
    assert.equal(reader.boundary(), false);
    assert.equal(receipt, expected);
    assert.equal(a[1], expected === "accepted" ? slot : base);
    assert.notEqual(a[1], a[0]);
  }
  // Keep every past generation sounding. Slot 131 is the only possible
  // grant after a refusal, including when the ACK arrives much later.
  for (let i = 0; i < 130; i++) {
    assert.equal(a[0], i + 1);
    submit(loop, i === 0, "accepted");
    if (i < 129) engine.window(i);
  }
  assert.equal(a[0], 131);
  submit(song, false, "restart-required");
  assert.equal(a[0], 131);
  submit(loop, true, "expired");
  assert.equal(a[0], 131);
  assert.ok(Math.abs(engine.follow(0) - 129 / 750) < 1e-12);
  submit(song, true, "accepted");
  assert.equal(a[0], 1);
  // Pickup of a successful ACK followed by failure must leave the accepted
  // comparison base available for the next Replace, without touching memory.
  const before = a.slice();
  for (const wire of ["invalid", JSON.stringify({ schema: 2, text: 'note("60").fast(100000)' })]) {
    assert.ok(JSON.parse(publish(++id, 1, true, wire, catalog)).message);
    assert.deepEqual(a, before);
  }
  assert.equal(reader.boundary(), false);
  assert.equal(engine.window(0), 0.5);
  submit(song, false, "accepted");
  submit(loop, false, "restart-required");
  submit(loop, true, "accepted");
  assert.equal(engine.window(0), 0);
  // Refine arena.qnt's Roots to individual readers. The model permits any
  // unused grant; it never predicts the adapter's round-robin choice.
  let seed = 570;
  const draw = n => ((seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0) >>> 8) % n;
  let score = a[1], music = loop;
  const tails = new Int32Array(129);
  tails[0] = score;
  function advance() {
    const voice = draw(tails.length);
    engine.window(voice);
    tails[voice] = score;
  }
  for (let i = 0; i < 1000; i++) {
    const candidate = a[0];
    const restart = draw(31) === 0;
    const next = draw(3) ? loop : song;
    const decision = !draw(7) ? "expired" : restart || next === music ? "accepted" : "restart-required";
    submit(next, restart, decision, draw(2) ? advance : undefined);
    if (decision === "accepted") {
      if (restart) tails.fill(0);
      score = candidate;
      music = next;
    }
    assert.equal(a[1], score);
    assert.ok(a[0] !== score && !tails.includes(a[0]));
    advance();
  }
  assert.throws(() => compiler.connect_publisher(a), /fresh score session/);
  assert.throws(() => new ScoreReader(memory, probe, probe.rate(), probe.frames()), /already initialized/);
  const last = engine.follow(tails.indexOf(score));
  assert.deepEqual(counters.filter(([, c]) => c.value).map(([name]) => name), []);
  return [a[0], a[1], last];
}
assert.deepEqual(exercise(load(wasm), false), exercise(load(`${work}/count.wasm`), true));
console.log("Shared scores: 131 slots, pinned tails, refusal, expiry, restart and reuse, zero Wasm-GC constructions");
