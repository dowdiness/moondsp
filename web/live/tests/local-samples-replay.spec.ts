import { expect, test, type Page } from "@playwright/test";
import { readFile } from "node:fs/promises";
import { replaceCode } from "./editor-helpers";
import { expectFrequency, frequency, tone } from "./local-sample-helpers";
import { SAMPLE_MAX_FRAMES } from "../src/generated/recorded-samples.js";

test("a replacement cannot take the last piano's space while its download is delayed", async ({ page }) => {
  test.setTimeout(60_000);
  const release = Promise.withResolvers<void>();
  await page.route("**/piano_c2.flac", async route => {
    await release.promise;
    await route.continue();
  });
  await page.goto("/?sampleRate=48000");
  await expect(page.locator("body")).toHaveAttribute("data-authoring", "ready");
  await replaceCode(page, 's("piano_c2*4")');
  await page.locator("#start").click();
  const bank = page.locator("#sample-status");
  await expect(bank).toHaveText("Loading samples: piano_c2");
  await page.locator("#sounds-toggle").click();
  await page.locator("#local-picker summary").click();
  const load = async (name: string, hz: number, frames: number) => {
    await page.locator("#local-file").setInputFiles({ ...tone(hz, frames), name: `${name}${hz}.wav` });
    await page.locator("#local-name").fill(name);
    await page.locator("#local-load").click();
  };
  const list = page.locator("#local-list");
  // 6,000,000 local + 2,342,400 factory scalars leave 46,208 for exchanges.
  try {
    for (const name of ["rain", "air", "wind", "light", "bell"]) {
      await load(name, 220, name === "rain" ? 300000 : 1425000);
      await expect(list).toContainText(`Loaded · ${name}220.wav`);
    }
    await load("rain", 440, 300000);
    await expect(page.locator("#local-status")).toHaveText(/^(rain: memory|Loaded rain · A4)$/);
  } finally {
    release.resolve();
  }
  await expect(bank).not.toContainText("piano_c2");
  await expect(page.locator("#local-status")).toHaveText("rain: memory");
  await expect(list).toContainText("Loaded · rain220.wav");
  await expect.poll(() => frequency(page)).toBeGreaterThan(0);
});

async function openSampler(page: Page) {
  await page.goto("/");
  await expect(page.locator("body")).toHaveAttribute("data-authoring", "ready");
  const graphs = await page.evaluateHandle(() => {
    const nodes: AudioWorkletNode[] = [];
    const engines: Worker[] = [];
    const messages: string[][] = [];
    const acknowledged = new Set<Worker>();
    let failures = 0;
    window.AudioWorkletNode = class extends AudioWorkletNode {
      constructor(...args: ConstructorParameters<typeof AudioWorkletNode>) {
        super(...args);
        nodes.push(this);
      }
    };
    window.Worker = class extends Worker {
      constructor(...args: ConstructorParameters<typeof Worker>) {
        super(...args);
        if (!String(args[0]).includes("engine-worker")) return;
        engines.push(this);
        this.addEventListener("message", ({ data }) => {
          if (data.type === "sample-receipt" && data.name === "breath" && data.refusal === null) acknowledged.add(this);
        });
        const sent: string[] = [];
        messages.push(sent);
        const post = this.postMessage;
        this.postMessage = function(message, transfer) {
          if (message.type === "sample-layout" && failures > 0) {
            failures--;
            throw new Error("layout unavailable");
          }
          if (message.type === "sample-layout" || (message.type === "sample-load" && message.id !== undefined)) sent.push(message.type);
          Reflect.apply(post, this, [message, transfer]);
        };
      }
    };
    // Keep the original callback: disposal clears onmessage on the old worker.
    function hold(index: number) {
      const worker = engines[index];
      const deliver = worker.onmessage!.bind(worker);
      let held: MessageEvent | undefined;
      worker.onmessage = event => {
        if (event.data.type === "sample-receipt" && event.data.name === "breath") {
          held = event;
          worker.onmessage = deliver;
        } else deliver(event);
      };
      return { receipt: () => held?.data, release: () => deliver(held!) };
    }
    return { nodes, engines, messages, hold, failLayouts: (n: number) => { failures = n; }, replayed: () => acknowledged.has(engines[1]) };
  });
  const start = page.locator("#start");
  await replaceCode(page, 's("bd")');
  await start.click();
  await expect.poll(() => page.evaluate(() => window.__moondspEngine!.getStatus().kind)).toBe("running");
  await page.locator("#sounds-toggle").click();
  await page.locator("#local-picker summary").click();
  const list = page.locator("#local-list");
  const load = async (name: string, hz: number, channels: 1 | 2 = 1) => {
    await page.locator("#local-file").setInputFiles({ ...tone(hz, 48000, channels), name });
    await page.locator("#local-name").fill("breath");
    await page.locator("#local-root").fill("A3");
    await page.locator("#local-load").click();
  };
  await load("a.wav", 220);
  await expect(list).toContainText("Loaded · a.wav");
  return { graphs, start, list, load, status: page.locator("#local-status") };
}

test("a failed layout send retains the whole import and retires the incomplete graph", async ({ page }) => {
  test.setTimeout(30_000);
  const { graphs, start, list } = await openSampler(page);
  await graphs.evaluate(g => g.failLayouts(1));
  const samples = ["air", "rain", "wind"].map(name => ({ name, file: `${name}.wav`, root: "A4", channels: "mono" }));
  await page.locator("#local-manifest").setInputFiles({ name: "samples.json", mimeType: "application/json",
    buffer: Buffer.from(JSON.stringify({ samples })) });
  await expect(page.locator("#local-status")).toContainText("layout unavailable");
  for (const { name } of samples) await expect(list).toContainText(`Missing · ${name}.wav`);
  await expect(list).toContainText("Prepared · a.wav");
  await expect.poll(() => graphs.evaluate(g => g.nodes[0].context.state)).toBe("closed");
  await expect(page.locator('[data-sound="wind"]')).toBeVisible();
  await replaceCode(page, 'note("A4 A4 A4 A4").s("wind")');
  await start.click();
  await expect(page.locator("#sample-status")).toContainText("wind (Reconnect in Local samples)");
  await expect(list).toContainText("Loaded · a.wav");
  await page.getByRole("button", { name: "Reconnect wind" }).click();
  await page.locator("#local-file").setInputFiles(tone(330));
  await page.locator("#local-load").click();
  await expectFrequency(page, 330);
});

test("a prepared file survives failed registration and failed replay on a new graph", async ({ page }) => {
  const { graphs, start, list, status } = await openSampler(page);
  await graphs.evaluate(g => g.failLayouts(2));
  await page.locator("#local-file").setInputFiles({ ...tone(330), name: "wind.wav" });
  await page.locator("#local-name").fill("wind");
  await page.locator("#local-root").fill("A4");
  await page.locator("#local-load").click();
  await expect(status).toContainText("layout unavailable");
  await expect(list).toContainText("Prepared · wind.wav");
  await replaceCode(page, 'note("A4 A4 A4 A4").s("wind")');
  await start.click();
  await expect.poll(() => graphs.evaluate(g => g.nodes[1]?.context.state)).toBe("closed");
  await start.click();
  await expect(list).toContainText("Loaded · wind.wav");
  await expectFrequency(page, 330);
});

test("a fresh engine replays only the last acknowledged local recording", async ({ page }) => {
  test.setTimeout(30_000);
  const { graphs, start, list, load, status } = await openSampler(page);
  await load("b.wav", 330, 2);
  await expect(list).toContainText("Loaded · b.wav");
  // A4 plays the A3 recording at double speed, not the default root's 330 Hz.
  await replaceCode(page, 'note("A4 A4 A4 A4").s("breath")');
  await page.locator("#restart").click();
  const expectB = () => expectFrequency(page, 660);
  await expectB();

  // Live's transport pauses the player without closing its audio session.
  await start.click();
  await expect(start).toHaveAttribute("data-action", "play");
  await expect.poll(() => page.evaluate(() => {
    const samples = new Float32Array(1024);
    const rate = window.__moondspEngine!.readWaveform(samples);
    return rate !== null && samples.every(value => Math.abs(value) < 0.0001);
  })).toBe(true);
  await start.click();
  await expect(start).toHaveAttribute("data-action", "pause");
  await expectB();
  const first = ["sample-layout", "sample-load", "sample-load"];
  expect(await graphs.evaluate(g => g.messages)).toEqual([first]);

  const b = await page.evaluateHandle(() => window.__moondspEngine!.samples.recording("breath"));
  const pending = await graphs.evaluateHandle(g => g.hold(0));
  await load("c.wav", 440);
  await expect.poll(() => pending.evaluate(p => p.receipt())).toMatchObject({ refusal: null });
  await expect(list).toContainText("Loaded · b.wav");
  // Invoke the installed handler. Chromium reports a real processor
  // exception as "error" and ignores a synthetic "processorerror" here.
  await graphs.evaluate(g => g.nodes[0].onprocessorerror!(new Event("error")));
  await expect.poll(() => page.evaluate(() => window.__moondspEngine!.getStatus().kind)).toBe("error");
  await expect(status).toHaveText("breath: Audio graph closed");
  await start.click();
  await expectB();
  expect(await graphs.evaluate(g => g.messages)).toEqual([
    [...first, "sample-load"], ["sample-layout", "sample-load"],
  ]);
  // The new engine installs D before its receipt reaches the page. Neither
  // C's old callback nor C's ID on the current engine may acknowledge D.
  await expect.poll(() => graphs.evaluate(g => g.replayed())).toBe(true);
  await expect(status).toHaveText("breath: Audio graph closed");
  const replacement = await graphs.evaluateHandle(g => g.hold(1));
  await load("d.wav", 250);
  await expect.poll(() => replacement.evaluate(p => p.receipt())).toMatchObject({ refusal: null });
  const stale = await pending.evaluate(p => p.receipt());
  expect(await replacement.evaluate(p => p.receipt().id)).not.toBe(stale.id);
  await pending.evaluate(p => p.release());
  await graphs.evaluate((g, data) => g.engines[1].dispatchEvent(new MessageEvent("message", { data })), stale);

  const preview = await page.evaluateHandle(() => {
    const start = AudioBufferSourceNode.prototype.start;
    let buffer: AudioBuffer | null = null;
    AudioBufferSourceNode.prototype.start = function(...args) {
      buffer = this.buffer;
      start.apply(this, args);
    };
    return () => buffer;
  });
  const expectPublished = async (file: string) => {
    await expect(list).toContainText(`Loaded · ${file}`);
    await page.getByRole("button", { name: "Preview breath" }).click();
    await expect.poll(() => preview.evaluate(played => {
      const buffer = played();
      const { channels, pcm, sampleRate } = window.__moondspEngine!.samples.recording("breath");
      if (!buffer || buffer.numberOfChannels !== channels || buffer.sampleRate !== sampleRate || buffer.length * channels !== pcm.length) return false;
      for (let c = 0; c < channels; c++) {
        if (!buffer.getChannelData(c).every((v, i) => v === pcm[i * channels + c])) return false;
      }
      return true;
    })).toBe(true);
    const downloading = page.waitForEvent("download");
    await page.locator("#local-export").click();
    const path = await (await downloading).path();
    expect(JSON.parse(await readFile(path, "utf8")).samples).toEqual([{ name: "breath", root: "A3", file, channels: "preserve" }]);
  };
  expect(await b.evaluate(old => window.__moondspEngine!.samples.recording("breath") === old)).toBe(true);
  await expectPublished("b.wav");
  await replacement.evaluate(p => p.release());
  expect(await b.evaluate(old => window.__moondspEngine!.samples.recording("breath") === old)).toBe(false);
  await expectPublished("d.wav");
  await expectFrequency(page, 500);
});

test("a failed queued send publishes the previous commit and leaves the slot reusable", async ({ page }) => {
  const { graphs, list, load, status } = await openSampler(page);
  const pending = await graphs.evaluateHandle(g => g.hold(0));
  await load("b.wav", 330);
  await expect.poll(() => pending.evaluate(p => p.receipt())).toMatchObject({ refusal: null });
  await load("c.wav", 440);
  await expect(status).toContainText("Queued");
  await graphs.evaluate(({ engines }) => {
    const worker = engines[0];
    const post = worker.postMessage;
    worker.postMessage = function(message, transfer) {
      if (message.type === "sample-load" && message.id !== undefined) {
        worker.postMessage = post;
        throw new Error("cannot post C");
      }
      Reflect.apply(post, this, [message, transfer]);
    };
  });
  await pending.evaluate(p => p.release());
  await expect(list).toContainText("Loaded · b.wav");
  await expect(status).toHaveText("breath: cannot post C");
  await load("d.wav", 250);
  await expect(list).toContainText("Loaded · d.wav");
});

test("a refusal advances directly to the newest waiting replacement", async ({ page }) => {
  const { graphs, list, load, status } = await openSampler(page);
  const pending = await graphs.evaluateHandle(g => g.hold(0));
  await graphs.evaluate(({ engines }, limit) => {
    const worker = engines[0];
    const post = worker.postMessage;
    worker.postMessage = function(message, transfer) {
      if (message.type === "sample-load" && message.id !== undefined) {
        worker.postMessage = post;
        message.data = new Float32Array(limit + 1);
      }
      Reflect.apply(post, this, [message, transfer]);
    };
  }, SAMPLE_MAX_FRAMES);
  await load("b.wav", 330);
  await expect.poll(() => pending.evaluate(p => p.receipt())).toMatchObject({ refusal: "length" });
  for (const file of ["c.wav", "d.wav"]) {
    await load(file, 440);
    await expect(status).toContainText("Queued");
  }
  await expect(list).toContainText("Loaded · a.wav");
  await pending.evaluate(p => p.release());
  await expect(list).toContainText("Loaded · d.wav");
  await expect(status).toHaveText("Loaded breath · A3");
  expect(await graphs.evaluate(g => g.messages[0])).toEqual([
    "sample-layout", "sample-load", "sample-load", "sample-load",
  ]);
});
