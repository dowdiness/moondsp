import {
  PatchEngine,
  Patch,
  PatchEngineError,
  type AdsrOptions,
  type EngineExit,
  type FilterOptions,
  type PatchEngineErrorCode,
  type PatchEngineWaitOptions,
  type MountedPatch,
} from '../web/graph-engine.js';

const graph = Patch({}, g => ({ output: g.gain(g.triangle(220), 0.1) }));

const extendedGraph = Patch({}, g => {
  const osc = g.sine(220);
  const saw = g.saw(220);
  const sq = g.square(220);
  const mixed = g.multiply(osc, g.multiply(saw, sq));
  const filterOptions: FilterOptions = { cutoffHz: 2000, q: 0.7 };
  const filtered = g.bandpass(g.highpass(g.lowpass(mixed, filterOptions), { cutoffHz: 120, q: 0.7 }), {
    cutoffHz: 1000,
    q: 1.0,
  });
  const adsrOptions: AdsrOptions = { attack: 0.01, decay: 0.08, sustain: 0.7, release: 0.18 };
  const envelope = g.adsr(adsrOptions);
  return { output: g.gain(g.applyEnvelope(filtered, envelope), 0.15) };
});

const parameterizedGraph = Patch({ volume: 0.2, cutoff: 1800 }, g => ({
  output: g.gain(g.lowpass(g.oscillator('sine', 220), { cutoffHz: g.param('cutoff'), q: 0.7 }), g.param('volume')),
})) satisfies Patch<'volume' | 'cutoff'>;

// @ts-expect-error Graphs are opaque, not structural wire descriptions.
const rawGraph: Patch = { nodes: [] };
// @ts-expect-error Empty objects cannot counterfeit graph tokens.
const emptyGraph: Patch = {};
// @ts-expect-error Node arrays are private implementation details.
graph.nodes;
// @ts-expect-error Parameter defaults are not exposed on the token.
parameterizedGraph.params;
// @ts-expect-error Gate metadata is hidden on the token.
graph.gates;

async function consume(context: AudioContext | OfflineAudioContext, signal: AbortSignal) {
  const engine: PatchEngine = await PatchEngine({
    context, signal, wasmUrl: new URL('engine.wasm', import.meta.url), processorUrl: './processor.js',
  });
  const sound: MountedPatch = await engine.mount(extendedGraph);
  const parameterized = await engine.mount(parameterizedGraph);
  await parameterized.update({ params: { volume: 0.3 } });
  await parameterized.update({});
  // @ts-expect-error Named parameter values must be numbers.
  await parameterized.update({ params: { volume: 'loud' } });
  // @ts-expect-error Fresh extra parameter keys are rejected.
  await parameterized.update({ params: { unknown: 1 } });
  const knownValues: { volume: number } = { volume: 0.4 };
  await parameterized.update({ params: knownValues });
  const extraValues = { volume: 0.4, typo: 1 };
  // @ts-expect-error Prebound records must not bypass exact parameter keys.
  await parameterized.update({ params: extraValues });
  // @ts-expect-error Omission is supported; explicit undefined is not.
  await parameterized.update({ params: { volume: undefined } });
  const plain = await engine.mount(graph);
  await plain.update({});
  // @ts-expect-error Numeric-only graphs do not acquire parameter names.
  await plain.update({ params: { volume: 0.2 } });
  const rawDescription = {
    params: { volume: 0.2 },
    nodes: [
      { type: 'oscillator', waveform: 'sine', frequency: 220 },
      { type: 'gain', input: 0, gain: { param: 'volume' } },
      { type: 'output', input: 1 },
    ],
  } as const;
  // @ts-expect-error Even prebound, well-shaped wire descriptions are not graph tokens.
  await engine.mount(rawDescription);
  // @ts-expect-error Mount does not admit empty structural counterfeits.
  await engine.mount({});
  const dynamic: Patch<string> = parameterizedGraph;
  const dynamicValues: Record<string, number> = { volume: 0.2 };
  await (await engine.mount(dynamic)).update({ params: dynamicValues });
  const built = Patch({ pitch: 220 }, g => {
    const oscillator = g.sine(g.param('pitch'));
    const amp = g.adsr({ attack: 0, decay: 0, sustain: 1, release: 0.01 });
    // @ts-expect-error Numeric indices are not builder references.
    g.gain(0, 0.1);
    // @ts-expect-error Parameter names come from defaults, not their usages.
    g.param('typo');
    return { output: g.applyEnvelope(oscillator, amp), gates: { amp } };
  });
  const instrument = await engine.mount(built);
  await instrument.update({ params: { pitch: 440 }, gates: [{ target: 'amp', action: 'on' }] });
  // @ts-expect-error Gate names come from graph declarations.
  await instrument.update({ gates: [{ target: 'other', action: 'off' }] });
  // @ts-expect-error Parameter names survive builder and mount inference.
  await instrument.update({ params: { other: 1 } });
  // @ts-expect-error Graphs without gates cannot receive gate actions.
  await plain.update({ gates: [{ target: 'amp', action: 'on' }] });
  // @ts-expect-error Async construction cannot return a graph.
  Patch({}, async g => ({ output: g.oscillator('sine', 220) }));
  // @ts-expect-error A gate must refer to an ADSR, not an oscillator.
  Patch({}, g => { const osc = g.oscillator('sine', 220); return { output: osc, gates: { amp: osc } }; });
  // @ts-expect-error applyEnvelope requires an ADSR signal as its second argument.
  Patch({}, g => { const osc = g.sine(220); return { output: g.applyEnvelope(osc, osc) }; });
  // @ts-expect-error Legacy biquad() method is removed without backwards-compat alias.
  Patch({}, g => ({ output: g.biquad(g.sine(220), 'lowpass', 1000, 0.7) }));
  // @ts-expect-error Legacy mul() method is removed without backwards-compat alias.
  Patch({}, g => ({ output: g.mul(g.sine(220), g.sine(440)) }));
  // @ts-expect-error Filter options require both cutoffHz and q.
  Patch({}, g => ({ output: g.lowpass(g.sine(220), { cutoffHz: 1000 }) }));
  // @ts-expect-error Structural objects cannot counterfeit ParamRef tokens.
  Patch({ cutoff: 1000 }, g => ({ output: g.lowpass(g.sine(220), { cutoffHz: { param: 'cutoff' }, q: 0.7 }) }));
  // @ts-expect-error The replaced update API is not retained as an alias.
  instrument.setParams({ pitch: 440 });
  const connected: AudioNode = engine.connect(context.destination);
  const indexed: AudioNode = engine.connect(context.destination, 0, 0);
  const gain = context.createGain();
  const paramConnected: void = engine.connect(gain.gain);
  const indexedParam: void = engine.connect(gain.gain, 0);
  const connect: AudioNode['connect'] = engine.connect;
  const disconnect: AudioNode['disconnect'] = engine.disconnect;
  engine.disconnect();
  engine.disconnect(0);
  engine.disconnect(gain);
  engine.disconnect(gain, 0);
  engine.disconnect(gain, 0, 0);
  engine.disconnect(gain.gain);
  engine.disconnect(gain.gain, 0);
  void [connected, indexed, paramConnected, indexedParam, connect, disconnect];
  // @ts-expect-error The native worklet is private.
  engine.output;
  // @ts-expect-error Raw transport is not part of the public API.
  engine.port;
  // @ts-expect-error AudioParam routing has no input index.
  engine.connect(gain.gain, 0, 0);
  const playing: Promise<void> = sound.play();
  await playing;
  await sound.pause();
  await sound.update({});
  // @ts-expect-error Raw numeric controls are not a public API.
  sound.applyControls([]);
  await sound.unmount();
  await parameterized.unmount();
  await engine.close();
  const waitOptions: PatchEngineWaitOptions = {};
  const exit: EngineExit = await engine.wait(waitOptions);
  if (exit.type === 'failed') {
    const failureCode: PatchEngineErrorCode = exit.error.code;
    void failureCode;
  }

  // @ts-expect-error The old lifecycle is not a public alias.
  engine.prepare(graph);
  // @ts-expect-error A mounted graph cannot be started with the old name.
  sound.start();
  // @ts-expect-error Engine lifecycle properties are frozen.
  engine.close = async () => {};
  // @ts-expect-error Mounted handles are type-only, not constructors.
  new MountedPatch();
}

// @ts-expect-error Unknown waveforms must be rejected at the authoring boundary.
Patch({}, g => ({ output: g.oscillator('noise', 440) }));
// @ts-expect-error A gain requires a signal input and a value.
Patch({}, g => ({ output: g.gain(0.1) }));
// @ts-expect-error Frequencies are numeric, not strings.
Patch({}, g => ({ output: g.oscillator('sine', '440') }));
// @ts-expect-error A context is required.
PatchEngine({});

function handle(error: unknown) {
  if (error instanceof PatchEngineError) {
    const code: PatchEngineErrorCode = error.code;
    const index: number | undefined = error.nodeIndex;
    const cause: unknown = error.cause;
    // @ts-expect-error Abort reasons can be arbitrary values, not necessarily Errors.
    const nativeCause: Error = error.cause;
    return { code, index, cause };
  }
  throw error;
}
Patch({ volume: 0.2 }, g => ({
  // @ts-expect-error Parameter references must use a declared name.
  output: g.gain(g.oscillator('sine', 220), g.param('loudness')),
}));

// @ts-expect-error Error codes form a closed public vocabulary.
new PatchEngineError('NOT_AN_ENGINE_ERROR', 'invalid');
