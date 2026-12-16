const { test, expect } = require('@playwright/test');

const PROBE_BLOCK_SIZE = 128;
const PROBE_SAMPLE_RATE = 48000;
const PROBE_INITIAL_BPM = 120;
const PROBE_INITIAL_GAIN = 0.5;
const PROBE_EPSILON = 1e-12;

// Keep in sync with SCHEDULER_PROBE_REQUIRED_EXPORTS in web/scheduler-probe-processor.js.
const REQUIRED_EXPORTS = [
  'init_scheduler_graph',
  'process_scheduler_block',
  'scheduler_left_sample',
  'scheduler_right_sample',
  'get_playback_error_length',
  'get_playback_error_char',
  'set_scheduler_bpm',
  'set_scheduler_gain',
];

const PROBE_CASES = [
  {
    name: 'note-triad',
    patternText: 'note("60 64 67")',
    maxBlocks: 128,
    expectParseOk: true,
    expectActiveAudio: true,
  },
  {
    name: 'drum-basic',
    patternText: 's("bd sd hh sd")',
    maxBlocks: 128,
    expectParseOk: true,
    expectActiveAudio: true,
  },
  // Current Mini notation rejects s("~"); a zero-pulse Euclid is the
  // narrow valid silent pattern for this production-path probe.
  {
    name: 'silent-zero-euclid',
    patternText: 's("bd(0,8)")',
    maxBlocks: 128,
    expectParseOk: true,
    expectActiveAudio: false,
  },
  {
    name: 'invalid-pattern',
    patternText: 'invalid!!!',
    maxBlocks: 8,
    expectParseOk: false,
    expectActiveAudio: false,
  },
];

const SINE_COMPARISON_CASES = [
  {
    name: 'browser-test-triangle-synth',
    synthWaveform: 'triangle',
    initExportName: 'init_scheduler_graph',
    patternText: 'note("60 64 67")',
    maxBlocks: 128,
    expectParseOk: true,
    expectActiveAudio: true,
  },
  {
    name: 'browser-test-sine-synth',
    synthWaveform: 'sine',
    initExportName: 'init_scheduler_sine_graph',
    patternText: 'note("60 64 67")',
    maxBlocks: 128,
    expectParseOk: true,
    expectActiveAudio: true,
  },
];

function expectBaseHealth(summary, label) {
  expect(summary.processorErrors, label).toEqual([]);
  expect(summary.rendered.nanOrInfCount, label).toBe(0);
}

function expectParsedSummary(summary, label) {
  expect(summary.patternError, label).toBe('');
  expect(summary.patternUpdated, label).toBe(true);
  expect(summary.parseStatus, label).toBe(0);
  expect(summary.blockCount, label).toBe(summary.maxBlocks);
  expect(summary.doneBlockCount, label).toBe(summary.maxBlocks);
  expect(summary.doneAbsoluteFrameCount, label).toBe(PROBE_BLOCK_SIZE * summary.maxBlocks);
  expect(summary.sequential, label).toBe(true);
  expect(summary.totalNanOrInfCount, label).toBe(0);
  expect(summary.doneRendered?.left?.nanOrInfCount, `${label} left`).toBe(0);
  expect(summary.doneRendered?.right?.nanOrInfCount, `${label} right`).toBe(0);
}

function expectAudioActivity(summary, label) {
  if (summary.expectActiveAudio) {
    expect(summary.maxPeak, label).toBeGreaterThan(0);
    expect(summary.rendered.peak, label).toBeGreaterThan(0);
    expect(summary.rendered.nonZeroSampleCount, label).toBeGreaterThan(0);
  } else {
    expect(summary.maxPeak, label).toBe(0);
    expect(summary.rendered.peak, label).toBe(0);
    expect(summary.rendered.nonZeroSampleCount, label).toBe(0);
  }
}

function expectParseErrorSummary(summary, label) {
  expect(summary.patternUpdated, label).toBe(false);
  expect(summary.patternError.length, label).toBeGreaterThan(0);
  expect(summary.parseStatus, label).toBe(1);
  expect(summary.parseError, label).toBe(summary.patternError);
  expect(summary.blockCount, label).toBe(0);
  expect(summary.doneBlockCount, label).toBe(0);
  expect(summary.doneAbsoluteFrameCount, label).toBe(0);
  expect(summary.rendered.peak, label).toBe(0);
  expect(summary.rendered.nonZeroSampleCount, label).toBe(0);
}

test('scheduler probe: AudioWorklet pattern playback telemetry', async ({ page }) => {
  test.setTimeout(30_000);
  await page.goto('/');
  expect(await page.evaluate(() => crossOriginIsolated)).toBe(true);

  const result = await page.evaluate(async ({
    cases,
    requiredExports,
    blockSize,
    sampleRate,
    initialBpm,
    initialGain,
    epsilon,
    sineComparisonCases,
  }) => {
    if (typeof OfflineAudioContext !== 'function' || typeof AudioWorkletNode !== 'function') {
      return { error: 'OfflineAudioContext or AudioWorkletNode unavailable' };
    }

    const fetchWasmModule = async (url) => {
      const response = await fetch(url);
      if (!response.ok) {
        throw new Error(`${url} fetch failed: ${response.status}`);
      }
      const bytes = await response.arrayBuffer();
      const wasmModule = await WebAssembly.compile(bytes);
      const exportNames = WebAssembly.Module.exports(wasmModule).map((entry) => entry.name);
      return { wasmModule, exportNames };
    };

    let browserWasm;
    let browserTestWasm;
    try {
      browserWasm = await fetchWasmModule('moonbit_dsp.wasm');
      browserTestWasm = await fetchWasmModule('moonbit_dsp_test.wasm');
    } catch (error) {
      return { error: error instanceof Error ? error.message : String(error) };
    }

    const missing = requiredExports.filter((name) => !browserWasm.exportNames.includes(name));
    if (missing.length > 0) {
      return { error: `moonbit_dsp.wasm missing exports: ${missing.join(', ')}`, exportNames: browserWasm.exportNames };
    }
    const testRequiredExports = [...requiredExports, 'init_scheduler_sine_graph'];
    const testMissing = testRequiredExports.filter(
      (name) => !browserTestWasm.exportNames.includes(name),
    );
    if (testMissing.length > 0) {
      return { error: `moonbit_dsp_test.wasm missing exports: ${testMissing.join(', ')}`, exportNames: browserTestWasm.exportNames };
    }

    const summarizeRendered = (rendered) => {
      const summary = {
        peak: 0,
        rms: 0,
        nanOrInfCount: 0,
        nonZeroSampleCount: 0,
      };
      let sumSquares = 0;
      let sampleCount = 0;
      for (let channel = 0; channel < rendered.numberOfChannels; channel += 1) {
        const data = rendered.getChannelData(channel);
        for (let index = 0; index < data.length; index += 1) {
          const sample = data[index];
          sampleCount += 1;
          if (!Number.isFinite(sample)) {
            summary.nanOrInfCount += 1;
          } else {
            const abs = Math.abs(sample);
            summary.peak = Math.max(summary.peak, abs);
            sumSquares += sample * sample;
            if (abs > epsilon) {
              summary.nonZeroSampleCount += 1;
            }
          }
        }
      }
      summary.rms = Math.sqrt(sumSquares / Math.max(1, sampleCount));
      return summary;
    };

    const summarizeBlocks = (blocks) => {
      const summary = {
        maxPeak: 0,
        totalNanOrInfCount: 0,
        maxStep: 0,
        maxBoundaryStep: 0,
        sequential: blocks.every(
          (message, index) => message.blockIndex === index &&
            message.absoluteFrameStart === index * blockSize,
        ),
      };
      for (const block of blocks) {
        for (const channel of [block.left, block.right]) {
          if (!channel) {
            continue;
          }
          summary.maxPeak = Math.max(summary.maxPeak, channel.peak);
          summary.totalNanOrInfCount += channel.nanOrInfCount;
          summary.maxStep = Math.max(summary.maxStep, channel.maxStep);
          summary.maxBoundaryStep = Math.max(summary.maxBoundaryStep, channel.boundaryStep);
        }
      }
      return summary;
    };

    const { createArena, connectScores, scoreCompiler } = await import("/score-arena.js");
    const compiler = await import("/score-compiler.js");
    const { instantiateMoonBitWasm } = await import("/moonbit-wasm.js");
    const reader = (await fetchWasmModule("score-reader.wasm")).wasmModule;
    const renderCase = async (probeCase, wasmModule, initSampleStore) => {
      const memory = createArena();
      let problem = null;
      if (initSampleStore) {
        const host = instantiateMoonBitWasm(wasmModule).exports;
        if (!host.init_sample_store(sampleRate) || !host.init_scheduler_graph(blockSize)) throw Error("profile init failed");
        connectScores(memory, reader, host, sampleRate, blockSize);
        problem = scoreCompiler(memory, compiler).publish(1, 0, true, JSON.stringify({ schema: 2, text: probeCase.patternText }));
      }
      const context = new OfflineAudioContext(2, blockSize * probeCase.maxBlocks, sampleRate);
      await context.audioWorklet.addModule('scheduler-probe-processor.js');
      const messages = [];
      let resolveTerminalMessage;
      const terminalMessage = new Promise((resolve) => {
        resolveTerminalMessage = resolve;
      });
      const node = new AudioWorkletNode(context, 'moondsp-scheduler-probe', {
        numberOfInputs: 0,
        numberOfOutputs: 1,
        outputChannelCount: [2],
        processorOptions: {
          wasmModule,
          memory, reader, problem,
          maxBlocks: probeCase.maxBlocks,
          initialBpm,
          initialGain,
          initExportName: probeCase.initExportName || 'init_scheduler_graph',
          initSampleStore,
        },
      });
      node.port.onmessage = (event) => {
        const message = event.data;
        messages.push(message);
        if (message?.type === 'done' || message?.type === 'error') {
          resolveTerminalMessage(message);
        }
      };
      node.connect(context.destination);
      const [rendered] = await Promise.all([context.startRendering(), terminalMessage]);

      const processorErrors = messages.filter((message) => message?.type === 'error');
      const blocks = messages.filter((message) => message?.type === 'block-metrics');
      const done = messages.find((message) => message?.type === 'done') || null;
      const patternError = messages.find((message) => message?.type === 'pattern-error') || null;
      const patternUpdated = messages.find((message) => message?.type === 'pattern-updated') || null;
      const blockSummary = summarizeBlocks(blocks);
      return {
        ...probeCase,
        processorErrors,
        patternError: patternError?.message || '',
        patternUpdated: Boolean(patternUpdated),
        blockCount: blocks.length,
        doneBlockCount: done?.blockCount ?? null,
        doneAbsoluteFrameCount: done?.absoluteFrameCount ?? null,
        parseStatus: done?.parseStatus ?? null,
        parseError: done?.parseError || '',
        maxDiscontinuity: done?.maxDiscontinuity || null,
        maxDiscontinuityKind: done?.maxDiscontinuityKind || 'none',
        topDiscontinuities: done?.topDiscontinuities || [],
        doneRendered: done?.rendered || null,
        rendered: summarizeRendered(rendered),
        ...blockSummary,
      };
    };

    const summaries = [];
    for (const probeCase of cases) {
      summaries.push(await renderCase(probeCase, browserWasm.wasmModule, true));
    }
    const sineComparisonSummaries = [];
    for (const probeCase of sineComparisonCases) {
      sineComparisonSummaries.push(
        await renderCase(probeCase, browserTestWasm.wasmModule, false),
      );
    }
    return { summaries, sineComparisonSummaries };
  }, {
    cases: PROBE_CASES,
    requiredExports: REQUIRED_EXPORTS,
    blockSize: PROBE_BLOCK_SIZE,
    sampleRate: PROBE_SAMPLE_RATE,
    initialBpm: PROBE_INITIAL_BPM,
    initialGain: PROBE_INITIAL_GAIN,
    epsilon: PROBE_EPSILON,
    sineComparisonCases: SINE_COMPARISON_CASES,
  });

  expect(result.error, 'page-level scheduler probe error').toBeFalsy();
  for (const summary of result.summaries) {
    const label = summary.name;
    expectBaseHealth(summary, label);

    if (summary.expectParseOk) {
      expectParsedSummary(summary, label);
      expectAudioActivity(summary, label);
    } else {
      expectParseErrorSummary(summary, label);
    }
  }

  for (const summary of result.sineComparisonSummaries) {
    const label = summary.name;
    expectBaseHealth(summary, label);
    expectParsedSummary(summary, label);
    expectAudioActivity(summary, label);
  }
  const triangle = result.sineComparisonSummaries.find(
    (summary) => summary.synthWaveform === 'triangle',
  );
  const sine = result.sineComparisonSummaries.find(
    (summary) => summary.synthWaveform === 'sine',
  );
  expect(triangle, 'triangle comparison summary').toBeTruthy();
  expect(sine, 'sine comparison summary').toBeTruthy();
  expect(sine.rendered.rms, 'sine and triangle rendered RMS differ').not.toBe(
    triangle.rendered.rms,
  );

  console.log(`scheduler-probe-report ${JSON.stringify(result.summaries)}`);
  console.log(`scheduler-sine-comparison-report ${JSON.stringify(result.sineComparisonSummaries)}`);
});
