import { createArena, scoreCompiler } from './score-arena.js';
import { ONSET_BYTES, SIGNAL_BYTES, OnsetRing } from '/playback-observations.js';

function observe(node, blocks) {
  const capture = {
    frames: new Float64Array(new SharedArrayBuffer(blocks * 8)).fill(-1),
    pcm: new Float32Array(new SharedArrayBuffer(blocks * 256 * 4)),
    overflow: new Int32Array(new SharedArrayBuffer(4)),
  };
  const tap = new AudioWorkletNode(node.context, 'output-tap', {
    numberOfInputs: 1, numberOfOutputs: 0, channelCount: 2,
    channelCountMode: 'explicit', channelInterpretation: 'discrete', processorOptions: capture,
  });
  node.connect(tap);
  return (start, length) => {
    const { frames, pcm, overflow } = capture;
    const first = frames.indexOf(start);
    if (overflow[0] || first < 0) throw Error('Missing start or capture overflow');
    for (let i = 0; i < length; i++) {
      if (frames[first + i] !== start + i * 128) throw Error(`Missing frame ${start + i * 128}`);
    }
    return pcm.subarray(first * 256, (first + length) * 256);
  };
}

async function compare(rate, text, pcm) {
  const module = await window.__loadWasmModule('/arena/reference.wasm');
  const fail = () => { throw Error('Unexpected reference import'); };
  const ref = new WebAssembly.Instance(module, {
    benchmark: { mark: fail }, spectest: { print_char: fail },
    'moonbit:ffi': { make_closure: (f, c) => f.bind(null, c) },
  }).exports;
  ref.open_reference(rate);
  for (const c of text) ref.push(c.codePointAt(0));
  ref.select_score(true);
  let peak = 0;
  for (let i = 0; i < pcm.length; i++) {
    if (i % 256 === 0) ref.advance();
    const expected = ref.sample((i >> 7) & 1, i % 128);
    if (pcm[i] !== expected) throw Error(`PCM ${i}: ${pcm[i]} vs ${expected}`);
    peak = Math.max(peak, Math.abs(pcm[i]));
  }
  if (!peak) throw Error('Silent reference');
}

// Record the actual destination edge before Play. Delay only UI receipt
// delivery, never the score publication, render callback or observation.
export function watchLive(delay) {
  const add = Worklet.prototype.addModule;
  Worklet.prototype.addModule = async function(url, options) {
    await add.call(this, url, options);
    if (url === '/scheduler-processor.js') await add.call(this, '/arena/tap.js');
  };
  let read, ctx, ring, delayed = 0;
  const connect = AudioNode.prototype.connect;
  AudioNode.prototype.connect = function(target, ...args) {
    if (target === this.context.destination) {
      if (ctx || !(this instanceof AudioWorkletNode)) throw Error('Unexpected output path');
      ctx = this.context;
      read = observe(this, 2048);
    }
    return connect.call(this, target, ...args);
  };
  window.AudioWorkletNode = class extends AudioWorkletNode {
    constructor(context, name, options) {
      super(context, name, options);
      if (name !== 'moondsp-scheduler') return;
      ring = new OnsetRing(options.processorOptions.onsetBuffer);
      if (delay) this.port.addEventListener('message', event => {
        if (event.data.type !== 'player-receipt' || !event.isTrusted) return;
        event.stopImmediatePropagation();
        delayed++;
        setTimeout(() => this.port.dispatchEvent(new MessageEvent('message', { data: event.data })), delay);
      });
    }
  };
  return async (rate, text) => {
    // Seeing the second onset does not mean its release has rendered yet.
    const end = ctx.currentTime + 640 / rate;
    while (ctx.currentTime < end) await new Promise(resolve => setTimeout(resolve, 5));
    await ctx.suspend();
    if (delayed !== Number(delay > 0)) throw Error('Receipt delay was not exercised');
    const { written, overwritten, busy, engineDropped } = ring.statistics();
    if (ctx.sampleRate !== rate || written !== 2 || overwritten || busy || engineDropped) throw Error('Incomplete markers');
    const start = Math.round(ring.rows[0] * rate);
    if (Math.round(ring.rows[ring.fields + 1] * rate) !== start + rate) throw Error('Shifted second marker');
    await compare(rate, text, read(start, Math.ceil((rate + 512) / 128)));
  };
}

export async function offline(rate, text, blocks, tapped) {
  const ctx = new OfflineAudioContext(2, blocks * 128, rate);
  await ctx.audioWorklet.addModule('/scheduler-processor.js');
  if (tapped) await ctx.audioWorklet.addModule('/arena/tap.js');
  const memory = createArena();
  const onsetBuffer = new SharedArrayBuffer(ONSET_BYTES), signalBuffer = new SharedArrayBuffer(SIGNAL_BYTES);
  const wasmModule = await window.__loadWasmModule('/moonbit_dsp.wasm');
  const reader = await window.__loadWasmModule('/score-reader.wasm');
  const node = new AudioWorkletNode(ctx, 'moondsp-scheduler', { numberOfInputs: 0, outputChannelCount: [2],
    processorOptions: { memory, reader, wasmModule, onsetBuffer, signalBuffer } });
  const receipt = Promise.withResolvers();
  node.port.onmessage = ({ data }) => {
    if (data.type === 'player-receipt') receipt.resolve(data);
    if (data.type === 'error') receipt.reject(Error(data.message));
  };
  node.connect(ctx.destination);
  const read = tapped && observe(node, blocks);
  const pause = ctx.suspend(1024 / rate), rendering = ctx.startRendering();
  await pause;
  const writer = scoreCompiler(memory, await import('./authoring.js'));
  const problem = writer.publish(1, 0, true, JSON.stringify({ schema: 2, text }));
  if (problem) throw Error(problem.message);
  await ctx.resume();
  const output = await rendering;
  const pcm = new Float32Array(blocks * 256);
  for (let i = 0; i < blocks; i++) for (let side = 0; side < 2; side++) {
    output.copyFromChannel(pcm.subarray(i * 256 + side * 128, i * 256 + side * 128 + 128), side, i * 128);
  }
  if (read && read(0, blocks).some((v, i) => v !== pcm[i])) throw Error('Tap differs from destination');
  if (writer.decision() !== 'accepted' || pcm.subarray(0, 2048).some(Boolean) ||
      Math.round(new OnsetRing(onsetBuffer).rows[0] * rate) !== 1024) throw Error('Wrong start');
  await compare(rate, text, pcm.subarray(2048));
  const hash = async buffer => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', new Uint8Array(buffer).slice())));
  return { receipt: await receipt.promise, pcm: await hash(pcm.buffer), arena: await hash(memory.buffer),
    onsets: await hash(onsetBuffer), signals: await hash(signalBuffer) };
}
