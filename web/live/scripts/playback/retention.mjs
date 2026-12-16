import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { tourScore } from '../../../../scripts/score_admission/corpus.mjs';
import { correlate } from './evidence.mjs';
import { PUBLISHED } from './record.mjs';

// Page GC does not collect dedicated worker isolates. Attach once, before
// baseline, and retain neither remote objects nor per-request CDP listeners.
async function isolates(page) {
  const cdp = await page.context().newCDPSession(page);
  const agents = { page: method => cdp.send(method) };
  let id = 0;
  cdp.on('Target.attachedToTarget', ({ sessionId, targetInfo }) => {
    const name = targetInfo.url.match(/\/(compiler|score)-worker-/)?.[1];
    if (!name) return;
    agents[name] = async method => {
      const command = { id: ++id, method };
      const response = new Promise(resolve => {
        function receive(event) {
          if (event.sessionId !== sessionId) return;
          const message = JSON.parse(event.message);
          if (message.id !== command.id) return;
          cdp.off('Target.receivedMessageFromTarget', receive);
          resolve(message);
        }
        cdp.on('Target.receivedMessageFromTarget', receive);
      });
      await cdp.send('Target.sendMessageToTarget', { sessionId, message: JSON.stringify(command) });
      const { result, error } = await response;
      assert(!error, error?.message);
      return result;
    };
  });
  await cdp.send('Target.setAutoAttach', { autoAttach: true, waitForDebuggerOnStart: false, flatten: false });
  assert.deepEqual(Object.keys(agents).sort(), ['compiler', 'page', 'score']);
  return async () => {
    const heaps = {};
    for (const [name, send] of Object.entries(agents)) {
      await send('HeapProfiler.collectGarbage');
      heaps[name] = await send('Runtime.getHeapUsage');
    }
    return heaps;
  };
}

function resident(pid) {
  let rss = 0, executable = 0, anonymous = 0;
  const maps = readFileSync(`/proc/${pid}/smaps`, 'utf8');
  for (const mapping of maps.split(/\n(?=[0-9a-f]+-[0-9a-f]+ )/)) {
    const size = Number(mapping.match(/^Rss:\s+(\d+)/m)[1]);
    rss += size;
    anonymous += Number(mapping.match(/^Anonymous:\s+(\d+)/m)[1]);
    if (/^\S+ ..x. \S+ \S+ 0(?:\s|$)/.test(mapping)) executable += size;
  }
  return { rss, executable, anonymous };
}

async function start(editor) {
  const c = window.capture;
  if (editor) {
    c.submit = async text => {
      c.view.dispatch({ changes: { from: 0, to: c.view.state.doc.length, insert: text } });
      return c.playback.restart();
    };
  } else {
    let pending, id = 0;
    const opened = await c.engine.openSession(event => {
      if (event.kind === 'receipt') pending.resolve(event.receipt);
      else if (event.kind !== 'status' && event.kind !== 'samples') pending.reject(Error(JSON.stringify(event)));
    });
    if (opened.kind !== 'opened') throw Error(opened.kind);
    c.submit = (text, method) => {
      pending = Promise.withResolvers();
      opened.session[method]({ value: ++id }, { wire: JSON.stringify({ schema: 2, text }) });
      return pending.promise;
    };
  }
}

async function cycle({ first, actions, fixed }) {
  const c = window.capture;
  const times = [];
  for (const [method, text] of actions) {
    const i = first + times.length;
    const start = performance.now();
    const receipt = await c.submit(text, method);
    while (c.box.busy) await new Promise(resolve => setTimeout(resolve, 1));
    times.push(performance.now() - start);
    const a = c.header;
    const slot = i % 131 + 1;
    const grant = Atomics.load(a, 0);
    c.words ??= a[4];
    if (receipt.kind !== 'accepted' || receipt.state !== 'Playing' || receipt.rejectedCount ||
        grant <= 0 || a[8] !== receipt.id.value || a[9] !== 1 ||
        (fixed && (grant !== slot % 131 + 1 || a[1] !== slot || a[4] !== c.words))) {
      throw Error(`Unexpected publication ${i}: ${JSON.stringify(receipt)}, ${a.slice(0, 10)}`);
    }
  }
  return { times, words: c.words };
}

async function trial({ launch, openPage, url, rate, finish, dir, virtual }, route, input, mixed) {
  const name = `${route}-${input}`;
  const browser = await launch();
  const watchdog = setTimeout(() => browser.close(), 90000);
  try {
    const page = await browser.newPage();
    await openPage(page, url, true);
    await page.locator('.cm-content').click();
    const editor = route === 'editor';
    const fixed = !mixed;
    const count = input === 'control' ? 0 : mixed ? 300 : 131;
    const action = i => mixed ? mixed[i % mixed.length] : ['restart', tourScore(input === 'varied' ? i : 0)];
    await page.evaluate(start, editor);
    const { words } = await page.evaluate(cycle, { first: 0, actions: [action(0)], fixed });
    assert.equal(await page.evaluate(() => window.measuredContext.sampleRate), rate);
    const collect = await isolates(page);
    const system = await browser.newBrowserCDPSession();
    const samples = [];
    await page.waitForTimeout(2000);
    for (let w = 0; w <= 8; w++) {
      const first = 1 + (w - 1) * count;
      const actions = Array.from({ length: w ? count : 0 }, (_, i) => action(first + i));
      const start = performance.now();
      const { times } = await page.evaluate(cycle, { first, actions, fixed });
      const elapsed = performance.now() - start;
      assert(elapsed < 5000, `late window ${w}: ${elapsed}`);
      await page.waitForTimeout(6000 - elapsed);
      const heaps = await collect();
      const { processInfo } = await system.send('SystemInfo.getProcessInfo');
      const renderers = processInfo.filter(p => p.type === 'renderer');
      assert.equal(renderers.length, 1);
      const { id } = renderers[0];
      if (w) assert.equal(id, samples[0].id);
      const memory = resident(id);
      samples.push({ id, heaps, memory, elapsed, times });
      console.log(name, w, memory, heaps.page.usedSize, heaps.score.usedSize, heaps.compiler.usedSize, elapsed);
    }
    await page.evaluate(() => window.measuredContext.suspend());
    const logs = await finish(page);
    const { requests, edits, audio } = correlate(logs);
    assert.equal(audio.frames, 128);
    assert.equal(requests.length, 1 + 8 * count);
    assert(requests.every((r, i) => r.restart === (action(i)[0] === 'restart') && r.delivery === 'accepted'));
    assert.equal(edits, editor ? requests.length : 0);
    const published = logs.compiler.filter((_, i, a) => i > 0 && i % 4 === 0 && a[i - 3] === PUBLISHED);
    assert.equal(published.length, requests.length);
    for (const [i, sample] of samples.entries()) {
      sample.publishUs = published.slice(i ? 1 + (i - 1) * count : 0, 1 + i * count);
    }
    writeFileSync(join(dir, `${name}.json`), JSON.stringify({ name, rate, virtual, version: browser.version(),
      words, samples, logs }));
  } finally {
    clearTimeout(watchdog);
    await browser.close();
  }
}

export async function retention(options, mixed) {
  await trial(options, 'direct', 'mixed', mixed);
  for (const route of ['editor', 'direct']) {
    for (const input of ['control', 'varied', 'repeated']) await trial(options, route, input);
  }
}
