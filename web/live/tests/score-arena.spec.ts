import { expect, test } from "@playwright/test";
import { readCode, replaceCode } from "./editor-helpers";

test("an incompatible memory fails worklet linking before the first grant", async ({ page }) => {
  await page.goto("/");
  await page.locator(".cm-content").click();
  const result = await page.evaluate(async () => {
    const ctx = new AudioContext();
    try {
      await ctx.resume();
      await ctx.audioWorklet.addModule("/arena/worklet.js");
      const module = await window.__loadWasmModule!("/arena/probe.wasm");
      const reader = await window.__loadWasmModule!("/arena/reader.wasm");
      const memory = new WebAssembly.Memory({ initial: 196, maximum: 196, shared: true });
      const node = new AudioWorkletNode(ctx, "arena-probe", { processorOptions: { memory, reader, module } });
      return await new Promise(resolve => {
        node.port.onmessage = ({ data }) => resolve([data.startupFailure, Atomics.load(new Int32Array(memory.buffer), 0)]);
        node.connect(ctx.destination);
      });
    } finally { await ctx.close(); }
  });
  expect(result).toEqual(["LinkError", 0]);
  await replaceCode(page, 'note("D4")');
  expect(await readCode(page)).toBe('note("D4")');
});

test("catalog changes and edits share one ordered Draft history", async ({ page }) => {
  await page.goto("/");
  const events = await page.evaluate(async () => {
    const { createArena, ScoreReader } = await import("/arena/probe.js");
    const { DraftChannel } = await import("/arena/session.js");
    const memory = createArena();
    const module = await window.__loadWasmModule!("/arena/probe.wasm");
    const reader = await window.__loadWasmModule!("/arena/reader.wasm");
    new ScoreReader(memory, reader, module, { spectest: { print_char() {} } });
    return await new Promise<string[]>((resolve, reject) => {
      const trace: string[] = [];
      const channel = new DraftChannel(new Worker("/arena/worker.js", { type: "module" }), memory,
        'note("60")', (event: any) => {
          if (event.kind === "draft") {
            trace.push(event.state.text);
            if (trace.length === 4) channel.locate(7, [], []);
          } else if (event.kind === "declared") trace.push(event.entries[0].name);
          else if (event.kind === "locations") {
            channel.close();
            resolve([...trace, `${event.id}:${event.version[1]}`]);
          } else reject(Error(event.kind));
        });
      channel.declare([{ name: "rain", root: "A4" }]);
      channel.edit([{ from: 6, to: 8, inserted: "62" }]);
    });
  });
  expect(events).toEqual(['note("60")', "rain", 'note("60")', 'note("62")', "7:2"]);
});

test("a worker compiles ordered Draft edits and the worklet reads relocated scores", async ({ page }) => {
  await page.goto("/");
  await page.locator(".cm-content").click();
  const rounds = 145;
  const decisions = await page.evaluate(async rounds => {
    const ctx = new AudioContext({ sampleRate: 48000 });
    const worker = new Worker("/arena/worker.js", { type: "module" });
    try {
      await ctx.resume();
      const { createArena } = await import("/arena/probe.js");
      const { DraftChannel } = await import("/arena/session.js");
      const memory = createArena();
      const module = await window.__loadWasmModule!("/arena/probe.wasm");
      const reader = await window.__loadWasmModule!("/arena/reader.wasm");
      await ctx.audioWorklet.addModule("/arena/worklet.js");
      const node = new AudioWorkletNode(ctx, "arena-probe", { processorOptions: { module, reader, memory } });
      return await new Promise<number>((resolve, reject) => {
        let id = 1, blocks = 0, replies = 0;
        let session: InstanceType<typeof DraftChannel>;
        const finish = () => { if (blocks === rounds && replies === rounds) resolve(replies); };
        node.onprocessorerror = () => reject(Error("arena processor failed"));
        node.port.onmessage = ({ data }) => {
          if (data === "ready") session = new DraftChannel(worker, memory, 'note("60").gain(0.25)', receive);
          else { blocks++; finish(); }
        };
        function receive(data: { kind: string; id: number }) {
          if (data.kind === "draft") {
            session.compile(id, id % 7 ? 1 : 2, id === 1);
            return;
          }
          if (data.id !== id || data.kind !== (id % 7 ? "accepted" : "expired")) {
            reject(Error(JSON.stringify(data))); return;
          }
          replies++;
          if (++id > rounds) { finish(); return; }
          session.edit([{ from: 18, to: 19, inserted: id % 2 ? "2" : "7" }]);
        }
        node.connect(ctx.destination);
      });
    } finally {
      worker.terminate();
      await ctx.close();
    }
  }, rounds);
  expect(decisions).toBe(rounds);
});

test("an edit can overtake an ACK but a lost worker cannot reclaim a publication", async ({ page }) => {
  await page.goto("/");
  const trace = await page.evaluate(async () => {
    const { createArena, ScoreReader } = await import("/arena/probe.js");
    const { DraftChannel } = await import("/arena/session.js");
    const module = await window.__loadWasmModule!("/arena/probe.wasm");
    const reader = await window.__loadWasmModule!("/arena/reader.wasm");
    const open = () => new ScoreReader(createArena(), reader, module, { spectest: { print_char() {} } });
    const memory = createArena();
    const engine = new ScoreReader(memory, reader, module, { spectest: { print_char() {} } });
    const worker = new Worker("/arena/worker.js", { type: "module" });
    const events: string[] = [];
    const channel = new DraftChannel(worker, memory, 'note("60")', (event: { kind: string; id?: number }) => {
      events.push(event.kind + (event.id ?? ""));
    });
    async function until(ready: () => boolean) {
      while (!ready()) await new Promise(resolve => setTimeout(resolve, 5));
    }
    try {
      channel.compile(1, 1, true);
      await until(() => Atomics.load(engine.a, 0) === -1);
      channel.compile(2, 1, false);
      channel.compile(3, 1, false);
      channel.edit([{ from: 0, to: 10, inserted: "note(" }]);
      channel.compile(4, 1, false);
      await until(() => events.filter(e => e === "draft").length === 2);
      engine.boundary();
      await until(() => events.includes("problem4"));
      channel.edit([{ from: 5, to: 5, inserted: '"62")' }]);
      channel.compile(5, 1, false);
      await until(() => Atomics.load(engine.a, 0) < 0);
      channel.close();
      if (!engine.boundary() || engine.boundary()) throw Error("Expected exactly one decision");
      const fresh = open();
      return { events, base: engine.engine.player_base(), gain: engine.engine.window(0), fresh: fresh.engine.player_base() };
    } finally { channel.close(); }
  });
  expect(trace.events).toEqual(["draft", "superseded2", "superseded3", "draft", "accepted1", "problem4", "draft"]);
  expect(trace).toMatchObject({ base: 2, gain: 1, fresh: 0 });
});

test("exhausting edit credit requires explicit resynchronization before publication", async ({ page }) => {
  await page.goto("/");
  const trace = await page.evaluate(async () => {
    const { createArena, ScoreReader } = await import("/arena/probe.js");
    const { DraftChannel } = await import("/arena/session.js");
    const memory = createArena();
    const module = await window.__loadWasmModule!("/arena/probe.wasm");
    const reader = await window.__loadWasmModule!("/arena/reader.wasm");
    const engine = new ScoreReader(memory, reader, module, { spectest: { print_char() {} } });
    const events: string[] = [];
    const channel = new DraftChannel(new Worker("/arena/worker.js", { type: "module" }), memory,
      'note("60")', (e: { kind: string }) => events.push(e.kind));
    for (let i = 0; i < 65; i++) channel.edit([{ from: 0, to: 0, inserted: " " }]);
    return [events, engine.boundary(), engine.engine.player_base(), Atomics.load(engine.a, 0)];
  });
  expect(trace).toEqual([["resync-required"], false, 0, 1]);
});

test("disabling onset observation still allows isolated playback and sample loading", async ({ page }) => {
  const sample = page.waitForResponse(r => r.url().endsWith(".flac") && r.ok());
  await page.goto("/?onsets=0");
  await replaceCode(page, 'note("C4")');
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Playing");
  await sample;
});

test("without isolation Play explains the requirement and leaves the editor usable", async ({ page }) => {
  await page.route("**/?onsets=0", async route => {
    const response = await route.fetch();
    const headers = response.headers();
    delete headers["cross-origin-opener-policy"];
    delete headers["cross-origin-embedder-policy"];
    await route.fulfill({ status: 200, headers, body: await response.body() });
  });
  await page.goto("/?onsets=0");
  expect(await page.evaluate(() => crossOriginIsolated)).toBe(false);
  await replaceCode(page, 'note("C4")');
  await page.locator("#start").click();
  await expect(page.locator("#log")).toContainText("cross-origin isolation");
  await replaceCode(page, 'note("D4")');
  expect(await readCode(page)).toBe('note("D4")');
});
