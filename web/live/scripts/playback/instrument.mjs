import assert from 'node:assert/strict';
import { copyFileSync, readFileSync, writeFileSync } from 'node:fs';
import { basename, join } from 'node:path';

// Insert probes before bundling, never into minified symbols or the release
// tree. Refuse to measure a moved or ambiguous boundary.
function replace(source, anchor, replacement) {
  assert.equal(source.split(anchor).length, 2, `Expected one probe site: ${anchor}`);
  return source.replace(anchor, () => replacement);
}

const hooks = {
  'main.ts': [
    ['scope.own({ dispose: () => engine.shutdown() });', 'window.capture.engine = engine; scope.own({ dispose: () => engine.shutdown() });'],
  ],
  'draft-channel.ts': [
    ['kind: "open", text }', 'kind: "open", text, log: window.capture.draft }'],
    ['this.enqueue({ kind: "edit"', `const ordinal = ++window.capture.edits;
      log.record(window.capture.main, log.EDIT, 0, ordinal); this.enqueue({ kind: "edit", ordinal`],
  ],
  'score-worker.ts': [
    ['function open({ text }', 'function open({ text, log: words }'],
    ['edits: message.edits });', 'edits: message.edits }); log.record(words, log.APPLIED, 0, message.ordinal);'],
  ],
  'compiler-worker.ts': [
    ['data: memory', 'data: [memory, words]'],
    ['if (result === "waiting")', `if (result === "expired") log.record(words, log.EXPIRED, run, id);
      else if (result !== "waiting") {
        log.record(words, log.COMPILE, run, id);
        log.record(words, result === "published" ? log.PUBLISHED : log.PROBLEM, run, id);
      }
      if (result === "waiting")`],
  ],
  'mailbox.ts': [
    ['submit(item: T) {', `get busy() { return state.kind === "working"; },
    get next() { return state.kind === "working" ? state.next : null; },
    submit(item: T) {`],
  ],
  'audio.ts': [
    ['await warmUp(wasmModule, signal);', `const beforeWarmup = performance.now();
      await warmUp(wasmModule, signal);
      window.capture.warmupMs = performance.now() - beforeWarmup;`],
    ['processorOptions: { wasmModule,', 'processorOptions: { probe: window.capture.worklet, wasmModule,'],
    ['const ready = this.waitForReady(node, signal);', `const ready = this.waitForReady(node, signal);
      window.capture.onsets = onsets;
      window.capture.signals = signals;
      if (window.capture.bank) node.port.addEventListener('message', ({ data }) => {
        if (data.type === 'sample-status') window.capture.bank.push({ time: ctx.currentTime, ...data });
      });`],
    ['compiler.postMessage(memory);', `if (window.capture.node) throw Error('Multiple graphs in one capture');
      window.capture.node = node; window.capture.header = new Int32Array(memory.buffer);
      compiler.postMessage([memory, window.capture.compiler]);`],
    ['const previous = state.graph.mailbox.submit(request);', `log.record(window.capture.main, log.SUBMIT, request.run, id, +restart);
      const previous = state.graph.mailbox.submit(request);
      if (previous) log.record(window.capture.main, log.SUPERSEDED, previous.run, previous.id);`],
    ['state.deliver({ kind: "problem", id: data.id, problem: data.problem });', `state.deliver({ kind: "problem", id: data.id, problem: data.problem });
      log.record(window.capture.main, log.DELIVER, data.run, data.id, 4);`],
    ['\n        state.deliver(message);', `
      state.deliver(message);
      if (message.kind === 'receipt') log.record(window.capture.main, log.DELIVER, message.run,
        message.receipt.id.value, {accepted: 1, 'restart-required': 2, rejected: 3}[message.receipt.kind]);`],
    ['Atomics.add(graph.header, CURRENT_RUN, 1);', 'log.record(window.capture.main, log.STOP, Atomics.add(graph.header, CURRENT_RUN, 1), graph.mailbox.next?.id ?? 0);'],
  ],
};

const pressure = {
  'compiler-worker.ts': [
    ['let catalog = compiler.factory_catalog();', 'const setup = performance.now(); let catalog = compiler.factory_catalog();'],
    ['function publish() {', `const catalogMs = performance.now() - setup;
    function publish() { const started = performance.now();`],
    ['log.PUBLISHED : log.PROBLEM, run, id);',
      'log.PUBLISHED : log.PROBLEM, run, id, Math.round((catalogMs + performance.now() - started) * 1000));'],
  ],
  'main.ts': [['const playback = new player.Player(engine, { draft }, renderPlayback);',
    `const playback = new player.Player(engine, { draft }, renderPlayback);
    Object.assign(window.capture, { view, playback, editorDraft: draft });`]],
  'draft-channel.ts': [['this.changes.push({ change, units });', `this.changes.push({ change, units });
    window.capture.depth = Math.max(window.capture.depth ?? 0, this.changes.length);
    window.capture.units = Math.max(window.capture.units ?? 0, this.units);`]],
  'playback.ts': [['this.pending.set(id.value, { input, resolve, reject });',
    `this.pending.set(id.value, { input, resolve, reject });
      if (input && (!sameDraftVersion(input.draftVersion, this.draft.state().version) ||
        input.source !== this.draft.state().text)) throw Error('Submitted a different draft');
      window.capture.pending = Math.max(window.capture.pending ?? 0, this.pending.size);`]],
  'audio.ts': [
    ['probe: window.capture.worklet,', `probe: window.capture.worklet,
      loads: (window.capture.loads = new Uint32Array(new SharedArrayBuffer(8))),`],
    ['state.graph.mailbox.submit(request);', 'state.graph.mailbox.submit(request); if (state.graph.mailbox.next) window.capture.queued = true;'],
    ['this.state = { kind: "active", run, graph, deliver };',
      'window.capture.box = graph.mailbox; this.state = { kind: "active", run, graph, deliver };']],
};

const response = {
  'compiler-worker.ts': pressure['compiler-worker.ts'],
  'main.ts': [...pressure['main.ts'],
    ['dom.transport.start.addEventListener("click", () => {',
      'dom.transport.start.addEventListener("click", () => { window.capture.mark("click");']],
  'playback.ts': [
    ['this.debounce = setTimeout(() => {', `window.capture.mark('confirmed', state.version);
      this.debounce = setTimeout(() => { window.capture.mark('timer', state.version);`],
    ['this.connection = { kind: "open", session: opened.session };',
      `window.capture.mark('ready'); this.connection = { kind: "open", session: opened.session };`],
    ['const result = operation === "update"', `window.capture.mark('send', id.value, operation, input?.draftVersion);
        const result = operation === "update"`],
  ],
  'audio.ts': [
    ['state.deliver(message);\n      if (message.kind', `if (message.kind === 'receipt') {
        const r = message.receipt;
        window.capture.mark('receipt', r.id.value, r.kind, r.state, r.samplePosition);
      } else window.capture.mark?.('status', message.state, message.samplePosition);
      state.deliver(message);
      if (message.kind`],
  ],
};

export function probes(mode) {
  const extra = mode === 'response' ? response : mode === 'pressure' ? pressure : {};
  return {
    name: 'score-capture', enforce: 'pre',
    transform(source, id) {
      const file = basename(id);
      if ((!hooks[file] && !extra[file]) || !id.endsWith(`/live/src/${file}`)) return;
      for (const [anchor, code] of [...hooks[file] ?? [], ...extra[file] ?? []]) source = replace(source, anchor, code);
      return `import * as log from '../scripts/playback/record.mjs';\n${source}`;
    },
  };
}

export function instrumentWorklet(source) {
  source = replace(source, 'super();', 'super(); this.entered = 0; this.blocks = new Blocks(options.processorOptions.probe);');
  source = replace(source, 'process(_inputs, outputs) {', 'process(_inputs, outputs) { this.entered++;');
  source = replace(source, 'const data = event.data;', `const data = event.data;
      if (data === 'finish-capture') {
        this.blocks.finish(this.entered === this.blocks.count ? this.graphBlockSize : 0);
        return;
      }
      this.blocks.ports++;`);
  source = replace(source, 'this.playback.decision(id, code, run);', 'this.blocks.decision(id, code, run); this.playback.decision(id, code, run);');
  source = replace(source, '    return true;\n  }\n\n  missingExports',
    '    this.blocks.end(currentFrame, left.length);\n    return true;\n  }\n\n  missingExports');
  return `import { Blocks } from './record.mjs';\n${source}`;
}

export function installWorklet(outDir, stress = false) {
  const path = join(outDir, 'scheduler-processor.js');
  copyFileSync(new URL('record.mjs', import.meta.url), join(outDir, 'record.mjs'));
  let source = instrumentWorklet(readFileSync(path, 'utf8'));
  if (stress) {
    source = replace(source, 'this.entered = 0;', `this.entered = 0;
      this.loads = options.processorOptions.loads; this.loading = 0; this.concurrent = 0;`);
    source = replace(source, 'this.samples.step();', `const loading = this.samples.queued > 0;
      if (loading) this.loading++;
      this.samples.step();`);
    source = replace(source, 'this.scores.boundary(this.reportScore);', `this.scores.boundary(this.reportScore);
      if (loading && this.blocks.code === 1) this.concurrent++;`);
    source = replace(source, 'this.blocks.finish(', `this.loads[0] = this.loading;
        this.loads[1] = this.concurrent;
        this.blocks.finish(`);
  }
  writeFileSync(path, source);
}
