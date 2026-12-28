// Deterministic control for the browser traces. Run by check-render-allocations.sh
// with its counted and unmodified release modules. Never time this run.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { copyFileSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { instantiateMoonBitWasm } from '../../../moonbit-wasm.js';
import { scoreCompiler } from '../../../score-arena.js';
import { SAMPLE_CHUNK } from '../../../sample-loader.js';
import { ONSET_BYTES, SIGNAL_BYTES } from '../../../playback-observations.js';
import { installWorklet } from './instrument.mjs';
import { blocks } from './evidence.mjs';

const work = process.argv[2];
const release = new WebAssembly.Module(readFileSync(join(work, 'browser.wasm')));
const counted = new WebAssembly.Module(readFileSync(join(work, 'browser.counted.wasm')));
const local = new WebAssembly.Module(readFileSync('_build/wasm-gc/release/build/scripts/score_admission/score_admission.wasm'));
const reader = new WebAssembly.Module(execFileSync('moon-wasm-opt', ['--all-features', 'web/score-reader.wat', '-o', '-']));
const pattern = 'note("C4 E4 A4 F4").fast(2)';
const orbit = 'bpm(120);\n' + readFileSync('examples/light-orbit.mini', 'utf8');
const fan = n => `bpm(1000);let a=note("60")${'.gain(0.9)'.repeat(10)}.pan(tri).release(2);stack(${Array(n).fill('a').join(',')})`;
// Static pan has 0 follower reads, so staticFan(32) compiles alone (8064 <= 8192)
// but exceeds READ_LIMIT on LiveReplace while fan(31) voices still hold 312 follower reads.
const staticFan = n => `bpm(1000);let a=note("60")${'.gain(0.9)'.repeat(10)}.pan(0.25).release(2);stack(${Array(n).fill('a').join(',')})`;
const schedule = new Map([
  [1, [pattern, true]], [95, [pattern.replace('E4', 'G4'), false]],
  [207, [orbit, false, 'restart-required']], [220, [orbit, true]], [319, [orbit.replace('E4', 'F4'), false]], [501, [pattern, true]],
  [512, [fan(31), true]], [544, [staticFan(32), false, 'evaluation-limit']],
  [576, [orbit, true, 'expired']], [608, [fan(30), false]],
  [624, ['note("63").room(0.7).delay(0.4).release(1)', true]],
  [704, ['note("64 ~ 64 ~").attack(0.001).hold(0.005).release(0.002).pan(0.25)', true]],
  [800, ['note("60").slow(4).pan(saw)', true]],
  [920, ['note("64").iter(3).ply(8)', false]],
  // The static gate outlives the song. Its deadline still closes it after Ended.
  [950, ['song(section("a",1/100,note("60").hold(0.06).release(0.01)),part("p","a"))', true]],
]);

globalThis.AudioWorkletProcessor = class {
  receipts = [];
  statuses = [];
  records = new Map();
  port = { postMessage: message => {
    if (message.type === 'error') assert.fail(message.message);
    if (message.type !== 'player-receipt' && message.type !== 'player-status') return;
    const key = message.outcome ?? message.type;
    if (!this.records.has(key)) this.records.set(key, new Set());
    this.records.get(key).add(message);
    const history = message.type === 'player-receipt' ? this.receipts : this.statuses;
    history.push(structuredClone(message));
  } };
};
let Processor;
globalThis.registerProcessor = (_, type) => { Processor = type; };
await import('../../../scheduler-processor.js');
const Original = Processor;
for (const file of ['scheduler-processor', 'moonbit-wasm', 'score-arena', 'playback-controller', 'playback-observations', 'sample-loader']) {
  copyFileSync(`web/${file}.js`, join(work, `${file}.js`));
}
installWorklet(work);
await import(pathToFileURL(join(work, 'scheduler-processor.js')));
const Recorded = Processor;
copyFileSync('web/scheduler-processor.js', join(work, 'scheduler-processor.js'));
installWorklet(work, true);
await import(pathToFileURL(join(work, 'scheduler-processor.js')) + '?stress');

function digest(bytes) { return createHash('sha256').update(new Uint8Array(bytes)).digest('hex'); }

async function replay(Type, wasmModule, rate, trial) {
  // The authoring module owns the identity epoch. Start it afresh as a new
  // compiler worker would, including for the uninstrumented reference.
  const authoring = await import(`../../../../_build/js/release/build/browser_authoring/browser_authoring.js?${rate}-${trial}`);
  globalThis.sampleRate = rate;
  const memory = new WebAssembly.Memory({ initial: 197, maximum: 197, shared: true });
  const onsetBuffer = new SharedArrayBuffer(ONSET_BYTES), signalBuffer = new SharedArrayBuffer(SIGNAL_BYTES);
  const probe = new Uint32Array(8 + 6 * (schedule.size + 1));
  const loads = new Uint32Array(2);
  const processor = new Type({ processorOptions: { memory, wasmModule, reader, onsetBuffer, signalBuffer, probe, loads } });
  const reference = new WebAssembly.Instance(local, {
    benchmark: { mark: assert.fail }, spectest: { print_char: assert.fail },
    'moonbit:ffi': { make_closure: (f, c) => f.bind(null, c) },
  }).exports;
  reference.open_reference(rate);
  const output = [[new Float32Array(128), new Float32Array(128)]];
  const pcm = createHash('sha256');
  let audible = false;
  function render(block) {
    globalThis.currentFrame = 4096 + block * 128;
    globalThis.currentTime = currentFrame / rate;
    const paused = block >= 848 && block < 880;
    const position = paused ? processor.wasm.player_sample_position() : reference.advance();
    processor.process([], output);
    assert.equal(processor.wasm.player_sample_position(), position, `clock at block ${block}`);
    for (const [side, channel] of output[0].entries()) {
      for (let i = 0; i < channel.length; i++) {
        const sample = paused ? 0 : reference.sample(side, i);
        if (!Object.is(channel[i], sample)) assert.equal(channel[i], sample, `block ${block}, channel ${side}, sample ${i}`);
      }
      pcm.update(channel);
      audible ||= channel.some(x => Math.abs(x) > 0.001);
    }
  }
  render(0);
  const writer = scoreCompiler(memory, authoring);
  const counters = Object.entries(processor.wasm).filter(([k]) => k.startsWith('alloc:'));
  const total = () => counters.reduce((n, [, counter]) => n + Number(counter.value), 0);
  if (wasmModule === counted) {
    assert(total() > 0, 'initialization must exercise the counters');
    const step = processor.samples.step.bind(processor.samples);
    processor.samples.step = () => {
      const before = total();
      step();
      assert.equal(total(), before, 'sample ingestion');
    };
    const scores = processor.scores;
    const boundary = scores.boundary.bind(scores);
    scores.boundary = notify => {
      const before = total();
      const decided = boundary((...args) => {
        assert.equal(total(), before, 'Wasm construction before grant return');
        notify(...args);
        assert(total() - before <= (args[1] === 3 ? 0 : 1), 'receipt snapshot construction ceiling');
      });
      if (!decided) assert.equal(total(), before, 'idle score poll');
      return decided;
    };
  }
  const header = new Int32Array(memory.buffer);
  const piano = processor.samples.names.indexOf('piano_c2');
  assert(piano >= 0);
  let id = 0;
  for (let block = 1; block <= 1024; block++) {
    const change = schedule.get(block);
    const before = processor.receipts.length;
    const base = header[1];
    const expected = change?.[2] ?? 'accepted';
    const onsets = processor.onsets.statistics().written;
    if (block === 513) {
      const problem = writer.publish(++id, header[13], false, JSON.stringify({ schema: 2, text: fan(32) }));
      assert.match(problem.message, /over the limit for control reads/);
      assert.equal(header[1], base);
      assert(header[0] > 0, 'failed compilation must not publish');
    }
    if (block === 512) {
      processor.port.onmessage({ data: { type: 'sample-pending', slot: piano, channels: 1, frames: SAMPLE_CHUNK } });
      processor.port.onmessage({ data: { type: 'sample-load', slot: piano, channels: 1, data: new Float32Array(SAMPLE_CHUNK).fill(0.25) } });
      assert.equal(processor.samples.queued, 1);
    }
    if (change) {
      const [text, restart] = change;
      assert.equal(writer.publish(++id, header[13], restart, JSON.stringify({ schema: 2, text })), null);
      if (expected === 'expired') {
        Atomics.add(header, 13, 1);
        reference.open_reference(rate);
      }
      if (expected === 'accepted') {
        for (const c of text) reference.push(c.codePointAt(0));
        reference.select_score(restart);
      }
    }
    // Exercise both the idle poll and a command arriving before the first
    // callback after resume. Neither path has a pending publication.
    if (block === 688 || block === 784) {
      const old = Atomics.add(header, 13, 1);
      reference.open_reference(rate);
      if (block === 784) {
        const play = run => processor.port.onmessage({ data: { type: 'player-play', run, id: ++id } });
        play(old + 1);
        const reply = processor.receipts.at(-1);
        assert.deepEqual([reply.run, reply.state, reply.outcome], [old + 1, 'Empty', 'rejected']);
        play(old);
        assert.equal(processor.receipts.length, before + 1);
      }
    }
    if (block === 848 || block === 880) {
      const type = block === 848 ? 'player-pause' : 'player-play';
      processor.port.onmessage({ data: { type, run: header[13], id: ++id } });
      assert.equal(processor.receipts.at(-1).state, block === 848 ? 'Paused' : 'Playing');
    }
    render(block);
    if (block === 576 || block === 688 || block === 784) {
      assert.equal(header[1], base);
      assert(processor.wasm.sample_loaded(piano));
      assert.equal(processor.wasm.player_state(), 0);
    }
    if (block === 608) assert.equal(processor.receipts.at(-1).state, 'Ready');
    if (block === 512) {
      assert.equal(processor.samples.queued, 0);
      assert(processor.wasm.sample_loaded(piano));
      assert.equal(processor.onsets.statistics().written - onsets, 31);
      assert.equal(processor.statuses.at(-1).samplePosition, 128);
      assert.equal(processor.statuses.length, 17);
    }
    if (block === 513) {
      assert.equal(processor.receipts.length, before);
      assert(processor.signals.statistics().written > 0);
    }
    if (change) {
      assert.equal(writer.decision(), expected);
      if (expected !== 'accepted') assert.equal(header[1], base);
      if (expected === 'expired') assert.equal(processor.receipts.length, before);
      else {
        const receipt = processor.receipts.at(-1);
        assert.equal(receipt.id, id);
        assert.equal(receipt.outcome, expected === 'evaluation-limit' ? 'rejected' : expected);
        assert.equal('message' in receipt, expected !== 'accepted');
      }
    }
  }
  assert(audible);
  for (const [kind, records] of processor.records) assert.equal(records.size, 1, `reuse ${kind}`);
  assert.equal(processor.receipts[0].id, 1);
  assert.equal(processor.statuses.at(-1).state, 'Ended');
  assert(output[0].every(channel => channel.every(sample => Math.abs(sample) < 1e-6)), 'gate released after Ended');
  if (Type !== Original) {
    processor.port.onmessage({ data: 'finish-capture' });
    assert.deepEqual(blocks(probe).changes.map(d => d.block), [...schedule.keys()]);
    if (Type === Processor) assert.deepEqual([...loads], [1, 1]);
  }
  return { pcm: pcm.digest('hex'), onsets: digest(onsetBuffer), signals: digest(signalBuffer),
    arena: digest(memory.buffer), receipts: processor.receipts, statuses: processor.statuses, state: processor.playback.snapshot({}) };
}

async function delayedLayout() {
  globalThis.sampleRate = 48000;
  const memory = new WebAssembly.Memory({ initial: 197, maximum: 197, shared: true });
  const processor = new Original({ processorOptions: { memory, wasmModule: release, reader } });
  const output = [[new Float32Array(128), new Float32Array(128)]];
  const render = () => processor.process([], output);
  render();
  const author = await import('../../../../_build/js/release/build/browser_authoring/browser_authoring.js');
  const header = new Int32Array(memory.buffer);
  const publish = author.connect_publisher(header);
  let catalog = author.factory_catalog();
  const wire = text => JSON.stringify({ schema: 2, text });
  assert.equal(publish(1, 0, true, wire('note("60")'), catalog), 'published');
  render();
  const grant = header[0];
  for (const name of ['wind', 'rain']) {
    author.add_recording(catalog, name, 'A4', next => { catalog = next; }, assert.fail);
  }
  const attempt = () => publish(2, 0, true, wire('note("A4").s("rain")'), catalog);
  const layout = names => processor.port.onmessage({ data: {
    type: 'sample-layout', entries: names.map(name => ({ name, root: 69, missing: true })),
  } });
  for (const names of [[], ['wind']]) {
    if (names.length) layout(names);
    assert.equal(attempt(), 'waiting', 'the previous prefix cannot authorize a new slot');
    assert.equal(header[0], grant);
    const before = processor.wasm.player_sample_position();
    render();
    assert.equal(processor.wasm.player_sample_position(), before + 128);
    assert.equal(processor.receipts.length, 1);
  }
  // The worklet can advance beyond the submitted draft before the retry.
  layout(['wind', 'rain', 'waves']);
  assert.equal(attempt(), 'published');
  render();
  assert.equal(processor.receipts[1].outcome, 'accepted');
}

await delayedLayout();
for (const rate of [44100, 48000]) {
  const expected = await replay(Original, release, rate, 'reference');
  instantiateMoonBitWasm(release).exports.player_warm_up();
  assert.deepEqual(await replay(Recorded, release, rate, 'recorded'), expected);
  assert.deepEqual(await replay(Processor, release, rate, 'stress'), expected);
  instantiateMoonBitWasm(counted).exports.player_warm_up();
  assert.deepEqual(await replay(Processor, counted, rate, 'counted'), expected);
  console.log(`ok ${rate} Hz: identical playback, zero Wasm constructions before grant return`);
}
