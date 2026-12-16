const { test, expect } = require('@playwright/test');

// The fixture boots real WASM and exercises the public owner protocol.
// Receipts are immediate; rendering only advances the underlying transport.
test.beforeEach(async ({ page }) => {
  await page.goto('/');
  await page.evaluate(async () => {
    const { PlaybackController } = await import('/playback-controller.js');
    const { instance } = await WebAssembly.instantiate(
      await (await fetch('/moonbit_dsp.wasm')).arrayBuffer(),
      { spectest: { print_char() {} },
        'moonbit:ffi': { make_closure(fn, closure) { return fn.bind(null, closure); } } },
    );
    const wasm = instance.exports;
    if (!wasm.sample_store_init(48000) || !wasm.player_init(128)) throw new Error('init failed');
    const replies = [];
    const controller = new PlaybackController(wasm, reply => replies.push(structuredClone(reply)));
    const { createArena, connectScores, scoreCompiler } = await import("/score-arena.js");
    const memory = createArena();
    const reader = await WebAssembly.compileStreaming(fetch("/score-reader.wasm"));
    const scores = connectScores(memory, reader, wasm, 48000, 128);
    const compiler = scoreCompiler(memory, await import("/score-compiler.js"));
    function submit(id, input, restart) {
      const problem = compiler.publish(id, 0, restart, JSON.stringify({ schema: 2, ...input }));
      if (problem) return replies.push({ kind: "problem", id, problem });
      scores.boundary((id, code, run) => controller.decision(id, code, run));
    }
    function send(data) { controller.handle({ run: 0, ...data }); }
    window.playback = {
      submit,
      update(id, text) {
        submit(id, { text }, false);
      },
      restart(id, text) {
        submit(id, { text }, true);
      },
      play(id = 1) { send({ type: 'player-play', id }); },
      pause(id = 1) { send({ type: 'player-pause', id }); },
      render(blocks = 1) {
        for (let i = 0; i < blocks; i++) {
          if (!wasm.player_process()) throw new Error('render failed');
        }
      },
      receipts() { return replies.splice(0); },
      snapshot() {
        return controller.snapshot({});
      },
    };
  });
});

for (const [reason, input] of [
  ['invalid source', { text: 'note(' }],
  ['incomplete pattern provenance', {
    text: 'note("72")', draft: {
      version: [9, 3], sourceMap: { epoch: 9, atoms: [], definitions: [], references: [] },
    },
  }],
  ['a draft without a source map', {
    text: 'song(section("a",1,note("67")),part("first","a"))', draft: { version: [10, 4] },
  }],
]) {
  test(`Restart rejects ${reason} without disturbing playback`, async ({ page }) => {
    const result = await page.evaluate(input => {
      const p = window.playback;
      p.restart(1, 'note("60").slow(8)'); p.render(8); p.receipts();
      const before = p.snapshot();
      p.submit(2, input, true);
      const rejected = p.receipts()[0];
      const after = p.snapshot();
      p.render();
      return { before, rejected, after, continued: p.snapshot() };
    }, input);
    expect(result.before.state).toBe('Playing');
    expect(result.rejected).toMatchObject({
      id: 2, kind: "problem", problem: { message: expect.any(String) },
    });
    expect(result.after).toEqual(result.before);
    expect(result.continued.samplePosition).toBe(result.before.samplePosition + 128);
  });
}

test('transport rejects an ID outside the score arena range before changing state', async ({ page }) => {
  const result = await page.evaluate(() => {
    const p = window.playback;
    p.restart(1, 'note("60")');
    p.receipts();
    p.pause(0x80000000);
    const state = p.snapshot().state;
    p.pause(0x7fffffff);
    return { state, replies: p.receipts() };
  });
  expect(result.state).toBe('Playing');
  expect(result.replies).toMatchObject([
    { type: 'error', message: 'invalid Player request id' },
    { id: 0x7fffffff, outcome: 'accepted', state: 'Paused' },
  ]);
});

test('a rearranged song is refused as restart-required, not as an invalid source', async ({ page }) => {
  const rejected = await page.evaluate(() => {
    const p = window.playback;
    p.restart(1, 'song(section("a",8,note("60")),part("a1","a"))'); p.render(4); p.receipts();
    p.update(2, 'song(section("a",9,note("60")),part("a1","a"))');
    return p.receipts()[0];
  });
  expect(rejected).toMatchObject({ id: 2, outcome: 'restart-required', message: expect.any(String) });
});

test('Update while Paused changes tempo without advancing; Play resumes in place', async ({ page }) => {
  const result = await page.evaluate(() => {
    const p = window.playback;
    p.update(1, 'note("60").slow(8)'); p.play(2); p.render(8);
    const beforePause = p.snapshot();
    p.pause(3);
    p.receipts();
    const paused = p.snapshot();
    p.update(4, 'bpm(90); note("72").slow(8)');
    const update = p.receipts()[0];
    const beforeRender = p.snapshot();
    p.render(10);
    const frozen = p.snapshot();
    p.play(5);
    const resumed = p.receipts()[0];
    p.render();
    return { beforePause, paused, update, beforeRender, frozen, resumed, continued: p.snapshot() };
  });
  expect(result.paused).toMatchObject({
    state: 'Paused',
    samplePosition: result.beforePause.samplePosition,
    cyclePosition: result.beforePause.cyclePosition,
  });
  expect(result.update).toEqual(expect.objectContaining({
    outcome: 'accepted', state: 'Paused', tempo: 90,
    samplePosition: result.paused.samplePosition,
  }));
  expect(result.frozen).toEqual(result.beforeRender);
  expect(result.resumed).toMatchObject({
    outcome: 'accepted', state: 'Playing', samplePosition: result.paused.samplePosition,
  });
  expect(result.continued.samplePosition).toBe(result.paused.samplePosition + 128);
});

test('Update after Ended preserves position; Play starts the latest score', async ({ page }) => {
  const result = await page.evaluate(() => {
    const p = window.playback;
    const finite = 'song(section("a",1/200,note("60")),part("a1","a"))';
    p.update(1, finite); p.play(); p.receipts(); p.render(4);
    const ended = p.snapshot();
    p.update(2, 'note("72")');
    const update = p.receipts()[0];
    p.play(3);
    const replay = p.receipts()[0];
    p.render();
    return { ended, update, replay, after: p.snapshot() };
  });
  expect(result.ended).toEqual(expect.objectContaining({ state: 'Ended', mode: 'song', samplePosition: 480, cyclePosition: 0.005 }));
  expect(result.update).toEqual(expect.objectContaining({
    id: 2, outcome: 'accepted', state: 'Ended', mode: 'pattern', samplePosition: 480, cyclePosition: 0.005,
  }));
  expect(result.replay).toEqual(expect.objectContaining({ id: 3, outcome: 'accepted', state: 'Playing', samplePosition: 0 }));
  expect(result.after).toEqual(expect.objectContaining({ state: 'Playing', samplePosition: 128 }));
});

test('source size boundary preserves playback for rejected Update and Restart', async ({ page }) => {
  const result = await page.evaluate(() => {
    const p = window.playback;
    p.restart(1, 'bpm(80); note("60").slow(8)'.padEnd(8192, ' '));
    const accepted = p.receipts()[0];
    p.render(8);
    const tooLarge = 'bpm(96); note("72")'.padEnd(8193, ' ');
    p.update(2, tooLarge);
    p.restart(3, tooLarge);
    const rejected = p.receipts();
    p.render();
    return { accepted, rejected, after: p.snapshot() };
  });
  expect(result.accepted).toMatchObject({ outcome: 'accepted', state: 'Playing', tempo: 80 });
  expect(result.accepted).not.toHaveProperty('message');
  expect(result.rejected).toEqual([
    expect.objectContaining({ id: 2, kind: "problem", problem: expect.objectContaining({message: expect.any(String)}) }),
    expect.objectContaining({ id: 3, kind: "problem", problem: expect.objectContaining({message: expect.any(String)}) }),
  ]);
  expect(result.after).toEqual(expect.objectContaining({ state: 'Playing', tempo: 80, samplePosition: 1152 }));
});

test('status position follows the piecewise musical clock across tempo edits', async ({ page }) => {
  const result = await page.evaluate(() => {
    const p = window.playback;
    const empty = p.snapshot();
    p.restart(1, 'note("60")');
    p.render(125);
    const before = p.snapshot();
    p.update(2, 'bpm(240); note("60")');
    const changed = p.receipts().at(-1);
    p.render(125);
    const after = p.snapshot();
    return { empty, before, changed, after };
  });
  expect(result.empty).toMatchObject({ state: 'Empty', mode: 'none', cyclePosition: 0 });
  expect(result.before).toMatchObject({ state: 'Playing', mode: 'pattern', tempo: 120, samplePosition: 16000 });
  expect(result.before.cyclePosition).toBeCloseTo(1 / 6, 12);
  expect(result.changed).toMatchObject({ outcome: 'accepted', tempo: 240, samplePosition: 16000 });
  expect(result.changed.cyclePosition).toBe(result.before.cyclePosition);
  expect(result.after.cyclePosition).toBeCloseTo(1 / 2, 12);
});

test('acceptance reports the cut without predicting future attacks', async ({ page }) => {
  const result = await page.evaluate(() => {
    const p = window.playback;
    p.restart(1, 'bpm(400); let melody = note("60").slow(0.75); let drums = s("bd"); stack(melody, drums)');
    p.render();
    p.update(2, 'bpm(400); let melody = note("72").slow(0.75); let drums = s("sd"); stack(melody, drums)');
    const accepted = p.receipts().at(-1);
    p.render(170);
    const firstEntry = p.snapshot();
    p.render(57);
    return { accepted, firstEntry, secondEntry: p.snapshot() };
  });
  expect(result.accepted).toMatchObject({ outcome: "accepted", samplePosition: 128 });
  for (const snapshot of Object.values(result)) {
    expect(snapshot).not.toHaveProperty("pendingCount");
    expect(snapshot).not.toHaveProperty("skippedCount");
  }
});
