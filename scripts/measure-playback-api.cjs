// node scripts/measure-playback-api.cjs [URL] [--worklet] [--exact-origin|--onset-observation] [--order=AB|BA]
// Default: page-local WASM. --worklet: actual AudioWorklet with instrumentation.
// --exact-origin compares text/tracked inputs; --onset-observation compares the
// same tracked inputs with observation disabled/enabled. Both imply --worklet.
const { chromium } = require('@playwright/test');
const fs = require('node:fs/promises');
const path = require('node:path');
const lengths = [12, 12, 24, 48, 24, 23, 1, 24, 24, 24, 12, 12];
const body = 'stack(note("E4 G4 A4").slow(3),note("D5 A4 G4 E5").slow(4).jux(rev()),chord("Cmaj9 Am7 Fmaj9 G6").slow(48),note("C2 A1 F2 G2").slow(48),s("bd"),s("hh(5,8)").slow(4).degradeBy(0.12),s("cp(2,4,1)").slow(4))';
const workload = {
  lengths,
  text: 'song(bpm(120),' + lengths.map((length, i) => `section("s${i}",${length},${body})`).concat(lengths.map((_, i) => `part("p${i}","s${i}")`)).join(',') + ')',
};

async function measureWorklet(page, scenario = null) {
  const sourceUrl = new URL('/scheduler-processor.js', page.url()).href;
  const response = await page.request.get(sourceUrl);
  if (!response.ok()) throw new Error(`Cannot load actual processor: ${response.status()}`);
  const instrumentation = await fs.readFile(path.join(__dirname, 'measure-playback-worklet.js'), 'utf8');
  const source = await response.text();
  const imported = source.replace(/from "\.\/([a-z-]+\.js)"/g, (_, file) => `from "${new URL(file, sourceUrl)}"`);
  if (imported === source || imported.includes('from "./')) throw new Error('Cannot resolve processor imports');
  return page.evaluate(async ({ text, moduleSource, inputs, observe }) => {
    const context = new AudioContext({ sampleRate: 48000 });
    let node;
    let moduleUrl;
    const { OnsetRing, ONSET_BYTES } = await import('/playback-observations.js');
    if (observe && !crossOriginIsolated) throw new Error('Observation requires cross-origin isolation');
    const onsets = observe ? new OnsetRing(new SharedArrayBuffer(ONSET_BYTES)) : null;
    let drainedOnsets = 0;
    const drainTimer = onsets ? setInterval(() => { drainedOnsets += onsets.read(0).length; }, 16) : null;
    const waiters = new Map();
    let nextId = 0;
    let latestStatus = null;
    let failure = null;
    const delay = milliseconds => new Promise(resolve => setTimeout(resolve, milliseconds));
    function waitFor(type, id = '') {
      return new Promise((resolve, reject) => {
        const key = `${type}:${id}`;
        const timeout = setTimeout(() => {
          waiters.delete(key);
          reject(new Error(`Timed out waiting for ${key}`));
        }, 10000);
        waiters.set(key, {
          resolve(value) { clearTimeout(timeout); resolve(value); },
          reject(error) { clearTimeout(timeout); reject(error); },
        });
      });
    }
    function fail(error) {
      failure = error;
      for (const waiter of waiters.values()) waiter.reject(error);
      waiters.clear();
    }
    const { createArena, scoreCompiler } = await import("/score-arena.js");
    const memory = createArena();
    const reader = await WebAssembly.compileStreaming(fetch("/score-reader.wasm"));
    const compiler = await import("/score-compiler.js");
    let scores;
    async function command(type, data = {}, replyType = 'player-receipt') {
      if (failure) throw failure;
      const id = ++nextId;
      const reply = waitFor(replyType, id);
      if (replyType === "player-receipt") {
        const problem = scores.publish(id, 0, type === "restart", data.input);
        if (problem) throw Error(problem.message);
      } else node.port.postMessage({ type, id, ...data });
      const result = await reply;
      if (replyType === 'player-receipt' && result.outcome !== 'accepted') {
        throw new Error(result.message);
      }
      return result;
    }
    function stats(samples) {
      if (samples.length === 0) throw new Error('No timing samples collected');
      const sorted = [...samples].sort((a, b) => a - b);
      return { count: samples.length,
        mean_ms: samples.reduce((a, b) => a + b, 0) / samples.length,
        p50_ms: sorted[Math.floor(sorted.length * 0.5)],
        p95_ms: sorted[Math.floor(sorted.length * 0.95)], max_ms: sorted.at(-1),
        zero_count: samples.filter(value => value === 0).length };
    }
    function summarize(report) {
      if (report.overflow) throw new Error('Worklet measurement storage overflowed');
      return { render: stats(report.blocks), callback_interarrival: stats(report.gaps),
        owner_update: report.updates.length ? stats(report.updates) : null };
    }
    try {
      const wasmModule = await WebAssembly.compile(await (await fetch('/moonbit_dsp.wasm')).arrayBuffer());
      moduleUrl = URL.createObjectURL(new Blob([moduleSource], { type: 'application/javascript' }));
      await context.audioWorklet.addModule(moduleUrl);
      node = new AudioWorkletNode(context, 'measured-moondsp-scheduler', {
        processorOptions: { wasmModule, memory, reader, onsetBuffer: onsets?.buffer }, numberOfInputs: 0, outputChannelCount: [2],
      });
      node.port.onmessage = ({ data }) => {
        if (data.type === 'error') { fail(new Error(data.message)); return; }
        if (data.type === 'player-status' || data.type === 'player-receipt') {
          latestStatus = data;
        }
        const key = `${data.type}:${data.id ?? ''}`;
        const waiter = waiters.get(key);
        if (waiter) { waiters.delete(key); waiter.resolve(data); }
      };
      node.onprocessorerror = () => fail(new Error('AudioWorklet processorerror'));
      const ready = waitFor('ready');
      const muted = context.createGain();
      muted.gain.value = 0;
      node.connect(muted).connect(context.destination);
      await context.resume();
      await ready;
      scores = scoreCompiler(memory, compiler);
      const input = inputs ? inputs[0] : JSON.stringify({ schema: 2, text });
      await command('restart', { input });
      for (let i = 0; i < 10; i++) await command('update', { input });
      await delay(300);
      await command('measurement-start', {}, 'measurement-started');
      await delay(1000);
      const baseline = await command('measurement-report', {}, 'measurement-report');
      await command('measurement-start', {}, 'measurement-started');
      const startStatus = latestStatus;
      let lastUpdateCycle = 0;
      const roundTrips = [];
      for (let i = 0; i < 40; i++) {
        const started = performance.now();
        const receipt = await command('update', {
          input: inputs ? inputs[i + 1] : JSON.stringify({
            schema: 2, text: i % 2 ? text : text.replace('bpm(120)', 'bpm(121)'),
          }),
        });
        lastUpdateCycle = receipt.cyclePosition;
        roundTrips.push(performance.now() - started);
        await delay(20);
      }
      // Observe adoption through existing status messages, not extra per-block
      // Worklet getters/allocations. Keep both arms for six cycles after the
      // last update.
      if (inputs) {
        const deadline = performance.now() + 30000;
        while (latestStatus.cyclePosition < lastUpdateCycle + 6) {
          if (failure) throw failure;
          if (performance.now() >= deadline) throw new Error('Playback did not advance within 30s');
          await delay(50);
        }
      }
      const edited = await command('measurement-report', {}, 'measurement-report');
      if (edited.updates.length !== 40) throw new Error('Missing owner update timings');
      return { mode: 'audio-worklet', workload: inputs ? 'nested reused Pattern, alternating first note 60/61'
          : 'orbit-like 12-section score with alternating 120/121 BPM edits',
        characters: text.length, iterations: 40, warmup_updates: 10,
        sample_rate: edited.sampleRate, block_size: edited.blockSize,
        block_budget_ms: edited.blockSize / edited.sampleRate * 1000,
        worklet_clock: 'Date.now, integer milliseconds; sub-millisecond values are unresolved',
        baseline: summarize(baseline), edited: summarize(edited),
        receipt_roundtrip: stats(roundTrips),
        ...(inputs ? { adoption: {
          start_cycle: startStatus.cyclePosition, last_update_cycle: lastUpdateCycle,
          final_cycle: latestStatus.cyclePosition, post_update_cycles_minimum: 6,
          tempo: latestStatus.tempo,
          rendered_frames: edited.blocks.length * edited.blockSize,
          final_state: latestStatus.state, wait_limit_ms: 30000,
        } } : {}),
        conditions: { headless: true, output_muted: true, cross_origin_isolated: crossOriginIsolated,
          baseline_window_ms: 1000, delay_between_edits_ms: 20, user_agent: navigator.userAgent },
        observation: { enabled: observe, drained: drainedOnsets, ...(onsets?.statistics() ?? {}) },
        interpretation: 'Instrumented callback timings and wall-clock interarrival gaps; not an audible-dropout or real-time deadline guarantee. Buffered callback bursts can exceed one quantum even at baseline.' };
    } finally {
      if (drainTimer !== null) clearInterval(drainTimer);
      node?.disconnect();
      node?.port.close();
      fail(new Error('Measurement closed'));
      if (moduleUrl) URL.revokeObjectURL(moduleUrl);
      await context.close();
    }
  }, { text: scenario ? scenario.source : workload.text,
    inputs: scenario ? scenario.inputs : null, observe: scenario?.observe ?? false,
    moduleSource: imported + '\n' + instrumentation });
}

async function measureExactWorklet(page, order, onsetObservation = false) {
  // Generate the immutable edit sequence outside both audio measurement windows.
  const generated = await fs.readFile(path.join(__dirname,
    '../_build/js/release/build/browser_authoring/browser_authoring.js'), 'utf8');
  const authoring = await import(`data:text/javascript;base64,${Buffer.from(generated).toString('base64')}`);
  const source = 'let motif = note("60 62 64 67"); let phrase = stack(motif, motif.slow(2)); stack(phrase, phrase.slow(3))';
  const draft = await new Promise((resolve, reject) => authoring.create_draft(source, authoring.factory_catalog(), resolve, reject));
  const wires = { text: [], tracked: [] };
  const versions = [];
  for (let i = 0; i <= 40; i++) {
    const note = i % 2 ? '61' : '60';
    const expected = source.replace('"60 ', `"${note} `);
    if (i > 0) {
      const state = JSON.parse(authoring.draft_state(draft));
      const from = source.indexOf('60');
      const edit = JSON.parse(authoring.edit_draft(draft, JSON.stringify({
        base: state.version, edits: [{ from, to: from + 2, inserted: note }],
      })));
      if (!edit.ok) throw new Error(edit.message);
    }
    const prepared = JSON.parse(authoring.prepare_playback(draft));
    if (!prepared.ok) throw new Error(prepared.message);
    const envelope = JSON.parse(prepared.input);
    if (envelope.schema !== 2 || envelope.text !== expected ||
        !Array.isArray(envelope.draft.version) || envelope.draft.version[1] !== i) {
      throw new Error('Tracked input did not preserve the expected causal edit sequence');
    }
    wires.tracked.push(prepared.input);
    wires.text.push(JSON.stringify({ schema: 2, text: expected }));
    versions.push(envelope.draft.version);
  }
  const arms = {};
  for (const kind of order) arms[kind] = await measureWorklet(page, {
    source,
    inputs: onsetObservation ? wires.tracked : wires[kind],
    observe: onsetObservation && kind === 'enabled',
  });
  return { mode: onsetObservation ? 'onset-observation-comparison' : 'exact-origin-comparison',
    source, order, tracked_versions: versions,
    wire_code_units: Object.fromEntries(Object.entries(wires).map(([kind, inputs]) =>
      [kind, { initial: inputs[0].length, minimum: Math.min(...inputs.map(input => input.length)),
        maximum: Math.max(...inputs.map(input => input.length)) }])),
    arms, interpretation: onsetObservation
      ? 'Same tracked source edit sequence; observer disabled/enabled includes the bounded engine ring, primitive reads and SAB writes. Main thread drains at 16ms. Date.now cannot resolve sub-millisecond callback costs. Not an allocation or glitch-free guarantee.'
      : 'Same source edit sequence; text versus tracked includes wire validation/compile/admission differences, not just origin-query overhead. Both arms include existing status notifications. No allocation or glitch-free guarantee.' };
}

(async () => {
  const browser = await chromium.launch({ headless: true, args: ['--autoplay-policy=no-user-gesture-required'] });
  try {
    const page = await browser.newPage();
    await page.goto(process.argv.slice(2).find(argument => !argument.startsWith('--')) || 'http://127.0.0.1:5181');
    const exactOrigin = process.argv.includes('--exact-origin');
    await page.route("**/score-compiler.js", route => route.fulfill({ path: path.resolve(__dirname, "../_build/js/release/build/browser_authoring/browser_authoring.js"), contentType: "text/javascript" }));
    const onsetObservation = process.argv.includes('--onset-observation');
    const orderArgument = process.argv.find(argument => argument.startsWith('--order='));
    const order = (orderArgument ? orderArgument.slice('--order='.length).toUpperCase() : 'AB');
    if (!['AB', 'BA'].includes(order)) throw new Error('--order must be AB or BA');
    const result = exactOrigin || onsetObservation ? await measureExactWorklet(page,
      [...order].map(letter => onsetObservation
        ? (letter === 'A' ? 'disabled' : 'enabled')
        : (letter === 'A' ? 'text' : 'tracked')), onsetObservation)
      : process.argv.includes('--worklet') ? await measureWorklet(page) : await page.evaluate(async ({ text, lengths }) => {
      const bytes = await (await fetch('/moonbit_dsp.wasm')).arrayBuffer();
      const { instance } = await WebAssembly.instantiate(bytes, {
        spectest: { print_char() {} },
        'moonbit:ffi': { make_closure(fn, closure) { return fn.bind(null, closure); } },
      });
      const w = instance.exports;
      if (!w.init_sample_store(48000) || !w.init_scheduler_graph(128)) throw new Error('graph init failed');
      const input = JSON.stringify({ schema: 2, text });
      const { createArena, connectScores, scoreCompiler } = await import("/score-arena.js");
      const memory = createArena();
      const reader = await WebAssembly.compileStreaming(fetch("/score-reader.wasm"));
      const scores = connectScores(memory, reader, w, 48000, 128);
      const compiler = scoreCompiler(memory, await import("/score-compiler.js"));
      let id = 0;
      function measure(restart) {
        const problem = compiler.publish(++id, 0, restart, input);
        if (problem) throw Error(problem.message);
        const start = performance.now();
        scores.boundary();
        const elapsed = performance.now() - start;
        if (compiler.decision() !== "accepted") throw Error("score refused");
        return elapsed;
      }
      const update = () => measure(false), restart = () => measure(true);
      function render() {
        if (!w.process_scheduler_block()) throw new Error('render failed');
      }
      restart();
      render();
      for (let i = 0; i < 10; i++) {
        update(); render();
        restart(); render();
      }
      const updateAcceptance = [];
      const followingUpdateRender = [];
      const steadyRender = [];
      const restartAcceptance = [];
      const followingRestartRender = [];
      for (let i = 0; i < 60; i++) {
        updateAcceptance.push(update());
        let start = performance.now();
        render();
        followingUpdateRender.push(performance.now() - start);
        start = performance.now();
        for (let j = 0; j < 750; j++) render();
        steadyRender.push((performance.now() - start) / 750);
      }
      for (let i = 0; i < 60; i++) {
        restartAcceptance.push(restart());
        const start = performance.now();
        render();
        followingRestartRender.push(performance.now() - start);
      }
      function stats(samples) {
        const sorted = [...samples].sort((a, b) => a - b);
        return { mean_ms: samples.reduce((a, b) => a + b, 0) / samples.length,
          p50_ms: sorted[Math.floor(sorted.length * 0.5)],
          p95_ms: sorted[Math.floor(sorted.length * 0.95)], max_ms: sorted.at(-1) };
      }
      return { workload: 'orbit-like 12-section score', sections: lengths.length,
        cycles: lengths.reduce((a, b) => a + b, 0), characters: text.length,
        sample_rate: 48000, block_size: 128, block_budget_ms: 128 / 48,
        iterations: 60, warmup_operations_per_kind: 10, steady_blocks_per_batch: 750,
        update_acceptance: stats(updateAcceptance), following_update_render: stats(followingUpdateRender),
        steady_render: stats(steadyRender), restart_acceptance: stats(restartAcceptance),
        following_restart_render: stats(followingRestartRender), user_agent: navigator.userAgent };
    }, workload);
    process.stdout.write(JSON.stringify(result, null, 2) + '\n');
  } finally { await browser.close(); }
})().catch(error => { console.error(error); process.exitCode = 1; });
