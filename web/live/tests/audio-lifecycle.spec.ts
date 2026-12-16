import { expect, test } from "@playwright/test";
import { mailbox } from "../src/mailbox";

test("Stop cancels only unsent work, including across repeated reopenings", () => {
  const sent: number[] = [];
  const box = mailbox<{ id: number }>(item => sent.push(item.id));
  expect(box.submit({ id: 1 })).toBeNull();
  expect(box.submit({ id: 2 })).toBeNull();
  box.stop();
  expect(box.submit({ id: 3 })).toBeNull();
  box.stop();
  expect(box.submit({ id: 4 })).toBeNull();
  expect(box.submit({ id: 5 })).toEqual({ id: 4 });
  expect(sent).toEqual([1]);
  box.finish();
  expect(sent).toEqual([1, 5]);
  box.finish();
  expect(box.submit({ id: 6 })).toBeNull();
  expect(sent).toEqual([1, 5, 6]);
});

test("warmup owns only the module and ends before opening, even on abort or failure", async ({ page }) => {
  await page.goto("/");
  await page.locator(".cm-content").click();
  const trace = await page.evaluate(async () => {
    const engine = window.__moondspEngine!;
    const events: string[] = [];
    const cancel = new AbortController();
    let attempts = 0;
    const workers = new Set<Worker>();
    const post = Worker.prototype.postMessage;
    const terminate = Worker.prototype.terminate;
    Worker.prototype.terminate = function() {
      if (workers.delete(this)) events.push("terminated");
      terminate.call(this);
    };
    Worker.prototype.postMessage = function(data) {
      if (data instanceof WebAssembly.Module) {
        events.push("warmup");
        workers.add(this);
        attempts++;
        if (attempts === 1) { cancel.abort(); return; }
        if (attempts === 2) { this.dispatchEvent(new ErrorEvent("error")); return; }
      }
      post.call(this, data);
    };
    window.AudioWorkletNode = class extends AudioWorkletNode {
      constructor(...args: ConstructorParameters<typeof AudioWorkletNode>) {
        super(...args);
        events.push("node");
      }
    };
    const deliver = () => {};
    await engine.openSession(deliver, cancel.signal).catch(error => events.push(error.name));
    const failed = await engine.openSession(deliver);
    if (failed.kind === "failed") events.push(failed.message);
    for (let i = 0; i < 2; i++) {
      const result = await engine.openSession(deliver);
      if (result.kind !== "opened") throw Error(result.kind);
      events.push("opened");
      await result.session.close();
    }
    return events;
  });
  expect(trace).toEqual([
    "warmup", "terminated", "AbortError",
    "warmup", "terminated", "Audio warmup failed",
    "warmup", "terminated", "node", "opened", "opened",
  ]);
});

test("Pause overtakes compilation and Stop expires a suspended publication before reuse", async ({ page }) => {
  await page.goto("/");
  await page.locator(".cm-content").click();
  const result = await page.evaluate(async () => {
    const engine = window.__moondspEngine!;
    const post = Worker.prototype.postMessage;
    let context!: AudioContext;
    let header!: Int32Array;
    let release!: () => void;
    let hold = false;
    let graphs = 0;
    window.AudioContext = class extends AudioContext {
      constructor(options?: AudioContextOptions) { super(options); context = this; }
    };
    Worker.prototype.postMessage = function(data) {
      if (data instanceof WebAssembly.Memory) { header = new Int32Array(data.buffer); graphs++; }
      if (hold && data.wire) { release = () => post.call(this, data); return; }
      post.call(this, data);
    };
    const trace: string[] = [];
    const open = async () => {
      const opened = await engine.openSession(event => {
        if (event.kind === "receipt") trace.push(`${event.receipt.id.value}:${event.receipt.state}:${event.receipt.tempo}`);
        if (event.kind === "superseded") trace.push(`${event.id}:superseded`);
      });
      if (opened.kind !== "opened") throw Error("Could not open graph");
      return opened.session;
    };
    const until = async (ready: () => boolean) => {
      while (!ready()) await new Promise(resolve => setTimeout(resolve, 5));
    };
    const id = (value: number) => ({ value } as import("../src/playback-protocol").RequestId);
    const score = (bpm: number) => ({ wire: JSON.stringify({ schema: 2, text: `bpm(${bpm}); note("60")` }) } as import("../src/authoring").PlaybackInput);
    const session = await open();
    session.restart(id(1), score(120));
    await until(() => trace.length === 1);
    hold = true;
    session.update(id(2), score(150));
    session.pause(id(3));
    await until(() => trace.length === 2);
    hold = false;
    release();
    await until(() => trace.length === 3);
    await context.suspend();
    session.restart(id(4), score(180));
    await until(() => Atomics.load(header, 0) < 0);
    const oldBase = header[1];
    await session.close();
    const resumed = await open();
    await until(() => Atomics.load(header, 0) > 0);
    const expired = [header[8], header[9], header[1] === oldBase];
    resumed.restart(id(5), score(200));
    await until(() => trace.some(line => line.startsWith("5:")));
    await resumed.close();
    return { graphs, trace, expired };
  });
  expect(result).toEqual({ graphs: 1, expired: [4, 3, true],
    trace: ["1:Playing:120", "3:Paused:120", "2:Paused:150", "5:Playing:200"] });
});

test("compiler loss with an outstanding request fails the run and Retry creates a fresh arena", async ({ page }) => {
  await page.goto("/");
  await expect(page.locator("body")).toHaveAttribute("data-authoring", "ready");
  await page.evaluate(() => {
    const post = Worker.prototype.postMessage;
    let fail = true;
    Worker.prototype.postMessage = function(data) {
      if (data.wire && fail) {
        fail = false;
        this.dispatchEvent(new ErrorEvent("error"));
      } else post.call(this, data);
    };
  });
  await page.locator("#start").click();
  await expect(page.locator("#log")).toContainText("Score compiler failed");
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Playing");
});

// Exercise the real AudioEngine with real Web Audio resources. Only the
// external failure notification is injected; close/resume timing is real.
for (const phase of ["closing", "suspended", "resuming"] as const) {
  test(`runtime failure during ${phase} survives async completion and permits recovery`, async ({ page }) => {
    await page.goto("/");
    await page.locator(".cm-content").click();
    const result = await page.evaluate(async phase => {
      const engine = window.__moondspEngine!;
      const events: string[] = [];
      const first = await engine.openSession(event => events.push(event.kind));
      if (first.kind !== "opened") throw new Error("initial audio open failed");
      const closing = first.session.close();
      const fault = () => engine._testInjectReply({ type: "error", message: "controlled runtime failure" });
      let resumeResult: string | undefined;
      if (phase === "closing") {
        fault();
        await closing;
      } else {
        await closing;
        if (phase === "resuming") {
          const resuming = engine.openSession(event => events.push(event.kind));
          fault();
          resumeResult = (await resuming).kind;
        } else {
          fault();
        }
      }
      const afterFault = engine.getStatus();
      const retry = await engine.openSession(event => events.push(event.kind));
      const afterRetry = engine.getStatus();
      if (retry.kind === "opened") await retry.session.close();
      return { afterFault, afterRetry, resumeResult, events };
    }, phase);
    expect(result.afterFault).toMatchObject({ kind: "error" });
    expect(result.afterRetry).toEqual({ kind: "running" });
    if (phase === "resuming") expect(result.resumeResult).toBe("failed");
    if (phase !== "suspended") expect(result.events).toContain("failed");
  });
}

test("retired session cannot play or close a later playback run", async ({ page }) => {
  await page.goto("/");
  await page.locator(".cm-content").click();
  const result = await page.evaluate(async () => {
    const engine = window.__moondspEngine!;
    const first = await engine.openSession(() => {});
    if (first.kind !== "opened") throw new Error("initial audio open failed");
    const closing = first.session.close();
    const duringClose = first.session.play({ value: 1 });
    await closing;
    const afterClose = first.session.play({ value: 2 });
    const second = await engine.openSession(() => {});
    if (second.kind !== "opened") throw new Error("audio resume failed");
    const afterReopen = first.session.play({ value: 3 });
    const oldClose = await first.session.close();
    const currentPlay = second.session.play({ value: 4 });
    const currentStatus = engine.getStatus();
    await second.session.close();
    return { duringClose, afterClose, afterReopen, oldClose, currentPlay, currentStatus };
  });
  expect(result).toEqual({
    duringClose: "session-expired", afterClose: "session-expired", afterReopen: "session-expired",
    oldClose: { kind: "session-expired" }, currentPlay: "issued", currentStatus: { kind: "running" },
  });
});

test("immediate reopen cannot replay the old score or continue it on Update", async ({ page }) => {
  await page.goto("/");
  await page.locator(".cm-content").click();
  const result = await page.evaluate(async () => {
    const engine = window.__moondspEngine!;
    const score = { wire: JSON.stringify({ schema: 2, text: 'note("60").room(0.7).release(1)' }) } as import("../src/authoring").PlaybackInput;
    const replies: string[] = [];
    let next = Promise.withResolvers<void>();
    async function open() {
      const opened = await engine.openSession(event => {
        if (event.kind !== "receipt") return;
        const r = event.receipt;
        replies.push(`${r.id.value}:${r.kind}:${r.state}:${r.samplePosition}`);
        next.resolve();
      });
      if (opened.kind !== "opened") throw Error(opened.kind);
      return opened.session;
    }
    const first = await open();
    first.restart({ value: 1 }, score);
    await next.promise;
    const closing = first.close();
    const second = await open();
    await closing;
    next = Promise.withResolvers<void>();
    second.play({ value: 2 });
    await next.promise;
    next = Promise.withResolvers<void>();
    second.update({ value: 3 }, score);
    await next.promise;
    await second.close();
    return replies;
  });
  expect(result).toEqual(["1:accepted:Playing:0", "2:rejected:Empty:0", "3:accepted:Ready:0"]);
});

test("a failed Stop cannot overwrite an immediate Retry", async ({ page }) => {
  await page.goto("/");
  await page.locator(".cm-content").click();
  const result = await page.evaluate(async () => {
    const engine = window.__moondspEngine!;
    const first = await engine.openSession(() => {});
    if (first.kind !== "opened") throw new Error("initial audio open failed");
    const closing = first.session.close();
    engine._testInjectReply({ type: "error", message: "failure during Stop" });
    const retrying = engine.openSession(() => {});
    await closing;
    const retry = await retrying;
    const status = engine.getStatus();
    const obsolete = first.session.play({ value: 1 });
    if (retry.kind === "opened") await retry.session.close();
    return { status, retry: retry.kind, obsolete };
  });
  expect(result).toEqual({ status: { kind: "running" }, retry: "opened", obsolete: "session-expired" });
});

test("cancelling stalled WASM fetch closes the owned context before reopening", async ({ page }) => {
  await page.goto("/");
  await page.locator(".cm-content").click();
  const result = await page.evaluate(async () => {
    const engine = window.__moondspEngine!;
    const originalFetch = window.fetch;
    const originalClose = AudioContext.prototype.close;
    const contexts: AudioContext[] = [];
    const fetchStarted = Promise.withResolvers<void>();
    let fetchAborted = false;
    AudioContext.prototype.close = function() {
      contexts.push(this);
      return originalClose.call(this);
    };
    window.fetch = (_input, init) => {
      fetchStarted.resolve();
      return new Promise<Response>((_resolve, reject) => {
        init?.signal?.addEventListener("abort", () => {
          fetchAborted = true;
          reject(new DOMException("aborted", "AbortError"));
        }, { once: true });
      });
    };
    try {
      const controller = new AbortController();
      const opening = engine.openSession(() => {}, controller.signal).catch(error => error.name);
      await fetchStarted.promise;
      controller.abort();
      const cancellation = await opening;
      const retiredStates = contexts.map(context => context.state);
      window.fetch = originalFetch;
      const retry = await engine.openSession(() => {});
      const status = engine.getStatus();
      if (retry.kind === "opened") await retry.session.close();
      return { cancellation, fetchAborted, retiredStates, retry: retry.kind, status };
    } finally {
      window.fetch = originalFetch;
      AudioContext.prototype.close = originalClose;
    }
  });
  expect(result).toEqual({
    cancellation: "AbortError", fetchAborted: true, retiredStates: ["closed"],
    retry: "opened", status: { kind: "running" },
  });
});

test("cancelling suspended resume closes its graph before a late completion", async ({ page }) => {
  await page.goto("/");
  await page.locator(".cm-content").click();
  const result = await page.evaluate(async () => {
    const engine = window.__moondspEngine!;
    const first = await engine.openSession(() => {});
    if (first.kind !== "opened") throw new Error("initial audio open failed");
    await first.session.close();
    const originalResume = AudioContext.prototype.resume;
    const resumeStarted = Promise.withResolvers<AudioContext>();
    const resumeRelease = Promise.withResolvers<void>();
    AudioContext.prototype.resume = function() {
      resumeStarted.resolve(this);
      return resumeRelease.promise;
    };
    try {
      const controller = new AbortController();
      const opening = engine.openSession(() => {}, controller.signal).catch(error => error.name);
      const context = await resumeStarted.promise;
      controller.abort();
      const cancellation = await opening;
      const retiredState = context.state;
      AudioContext.prototype.resume = originalResume;
      const retry = await engine.openSession(() => {});
      resumeRelease.resolve();
      await new Promise(resolve => setTimeout(resolve, 0));
      const status = engine.getStatus();
      if (retry.kind === "opened") await retry.session.close();
      return { cancellation, retiredState, retry: retry.kind, status };
    } finally {
      AudioContext.prototype.resume = originalResume;
    }
  });
  expect(result).toEqual({
    cancellation: "AbortError", retiredState: "closed", retry: "opened", status: { kind: "running" },
  });
});

test("late non-abortable WASM completion cannot disturb the replacement session", async ({ page }) => {
  const errors: string[] = [];
  page.on("pageerror", error => errors.push(error.message));
  await page.goto("/");
  await page.locator(".cm-content").click();
  const result = await page.evaluate(async () => {
    const engine = window.__moondspEngine!;
    const originalFetch = window.fetch;
    const bodyStarted = Promise.withResolvers<void>();
    const bodyRelease = Promise.withResolvers<ArrayBuffer>();
    window.fetch = async () => ({
      ok: true,
      arrayBuffer: () => { bodyStarted.resolve(); return bodyRelease.promise; },
    } as Response);
    try {
      const controller = new AbortController();
      const opening = engine.openSession(() => {}, controller.signal).catch(error => error.name);
      await bodyStarted.promise;
      controller.abort();
      const cancellation = await opening;
      window.fetch = originalFetch;
      const retry = await engine.openSession(() => {});
      bodyRelease.resolve(new ArrayBuffer(8));
      await new Promise(resolve => setTimeout(resolve, 0));
      const status = engine.getStatus();
      if (retry.kind === "opened") await retry.session.close();
      return { cancellation, retry: retry.kind, status };
    } finally {
      window.fetch = originalFetch;
    }
  });
  expect(result).toEqual({ cancellation: "AbortError", retry: "opened", status: { kind: "running" } });
  expect(errors).toEqual([]);
});

test("the initialization deadline covers a fetch that never settles", async ({ page }) => {
  test.setTimeout(30_000);
  await page.goto("/");
  await page.locator(".cm-content").click();
  const result = await page.evaluate(async () => {
    const engine = window.__moondspEngine!;
    const originalFetch = window.fetch;
    window.fetch = () => new Promise<Response>(() => {});
    try {
      const opening = await engine.openSession(() => {});
      return { opening, status: engine.getStatus() };
    } finally {
      window.fetch = originalFetch;
    }
  });
  // The deadline ends the start and says how to recover.
  expect(result.opening).toMatchObject({ kind: "failed", message: expect.stringContaining("Press Play again") });
  expect(result.status).toMatchObject({ kind: "error" });
  // Pressing Play, as the failure advises, starts audio in every browser.
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Playing");
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Paused");
});

test("Play right after a cancelled start starts audio inside its own click", async ({ page }) => {
  // Browsers start audio only from a user gesture, and Safari only while the
  // click is being handled. Record whether each context is made or resumed then.
  await page.addInitScript(() => {
    const calls: boolean[] = [];
    let inClick = false;
    window.addEventListener("click", () => { inClick = true; }, true);
    window.addEventListener("click", () => { inClick = false; });
    const resume = AudioContext.prototype.resume;
    AudioContext.prototype.resume = function() { calls.push(inClick); return resume.call(this); };
    // Closing a context can take a while, as it does in Firefox.
    const close = AudioContext.prototype.close;
    AudioContext.prototype.close = function() { return close.call(this).then(() => new Promise(resolve => setTimeout(resolve, 300))); };
    window.AudioContext = class extends AudioContext {
      constructor(options?: AudioContextOptions) { super(options); calls.push(inClick); }
    };
    Object.assign(window, { __audioStarts: calls });
  });
  // A slow engine download keeps the first start cancellable.
  await page.route("**/moonbit_dsp.wasm", async route => {
    await new Promise(resolve => setTimeout(resolve, 500));
    await route.continue();
  });
  await page.goto("/");
  await expect(page.locator("body")).toHaveAttribute("data-authoring", "ready");
  const start = page.locator("#start"), status = page.locator("#status");
  await start.click();
  await expect(status).toHaveText("Starting");
  await start.click();
  await start.click();
  await expect(status).toHaveText("Playing");
  const starts = await page.evaluate(() => (window as unknown as { __audioStarts: boolean[] }).__audioStarts);
  // The first click and the replacing click each made a context.
  expect(starts.length).toBeGreaterThanOrEqual(2);
  expect(starts).not.toContain(false);
});
