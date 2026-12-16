// T2 runs in a separate page after the live trials. Neither compilation nor
// acknowledgement, rendering or UI notification is inside the timed call.
export async function isolated({ sampleRate, inputs }) {
  const { instantiateMoonBitWasm } = await import('/moonbit-wasm.js');
  const { connectScores, createArena, scoreCompiler } = await import('/score-arena.js');
  const authoring = await import('/authoring.js');
  const engine = await WebAssembly.compileStreaming(fetch('/moonbit_dsp.wasm'));
  const reader = await WebAssembly.compileStreaming(fetch('/score-reader.wasm'));
  let resolution = Infinity, previous = performance.now();
  for (let i = 0; i < 100000; i++) {
    const now = performance.now();
    if (now > previous) resolution = Math.min(resolution, now - previous);
    previous = now;
  }
  const trials = [];
  for (const [name, text] of Object.entries(inputs)) {
    const wasm = instantiateMoonBitWasm(engine).exports;
    if (!wasm.init_sample_store(sampleRate) || !wasm.init_scheduler_graph(128)) throw Error('Graph initialization failed');
    const memory = createArena();
    const scores = connectScores(memory, reader, wasm, sampleRate, 128);
    const writer = scoreCompiler(memory, authoring);
    const samples = [];
    for (let i = 0; i <= 100; i++) {
      const input = JSON.stringify({ schema: 2, text: i % 2 ? text.replace('E4', 'F4') : text });
      const problem = writer.publish(i + 1, 0, !i, input);
      if (problem) throw Error(problem.message);
      const start = performance.now();
      const decided = scores.boundary();
      const elapsed = performance.now() - start;
      if (!decided || writer.decision() !== 'accepted' || !wasm.process_scheduler_block()) throw Error('Isolated update failed');
      samples.push(elapsed > 0 ? elapsed * 1000 : null);
    }
    trials.push({ name, restartUs: samples.shift(), updatesUs: samples });
  }
  return { sampleRate, resolutionUs: Number.isFinite(resolution) ? resolution * 1000 : null, trials };
}
