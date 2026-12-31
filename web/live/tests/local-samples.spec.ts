import { expect, test } from "@playwright/test";
import { readFile } from "node:fs/promises";
import { readCode, replaceCode } from "./editor-helpers";
import { expectFrequency, frequency, tone } from "./local-sample-helpers";

test("a local recording repairs the draft, completes, plays, and survives a bad replacement", async ({ page }) => {
  test.setTimeout(30_000);
  await page.goto("/");
  await expect(page.locator("body")).toHaveAttribute("data-authoring", "ready");
  await replaceCode(page, 'note("A4 A5").s("breath")');
  await expect(page.locator("body")).toContainText("unknown sound name 'breath'");
  await page.locator("#sounds-toggle").click();
  await page.locator("#local-picker summary").click();
  const file = page.locator("#local-file");
  const add = page.locator("#local-load");
  await file.setInputFiles(tone(440));
  await page.locator("#local-name").fill("breath");
  await add.click();
  await expect(page.locator("#local-list")).toContainText("Prepared · voice.wav");
  await expect(page.locator('[data-sound="breath"]')).toBeVisible();
  await expect(page.locator("body")).not.toContainText("unknown sound name 'breath'");
  await page.locator("#sounds-toggle").click();
  // An edit of the structure reads its result with the names of the project too.
  await replaceCode(page, 's("breath bd")');
  await page.locator(".structure-timing > summary").click();
  const weight = page.getByRole("spinbutton", { name: "Relative weight" });
  await weight.fill("2");
  await weight.press("Tab");
  await expect.poll(() => readCode(page)).toBe('s("breath@2 bd")');
  await replaceCode(page, 'note("A4").s("bre');
  await page.locator(".cm-content").press("Control+Space");
  await expect(page.locator(".cm-completionLabel").filter({ hasText: /^breath$/ })).toBeVisible();
  await page.keyboard.press("Escape");
  await replaceCode(page, 'note("A4 A5").s("breath")');
  await page.locator("#start").click();
  await expectFrequency(page, 440);
  await expectFrequency(page, 880);
  await page.locator("#sounds-toggle").click();
  await expect(page.locator("#local-list")).toContainText("Loaded · voice.wav");
  await file.setInputFiles({ ...tone(220), buffer: Buffer.from("invalid") });
  await page.locator("#local-name").fill("breath");
  await expect(add).toHaveText("Replace");
  await add.click();
  await expect(page.locator("#local-status")).toContainText("breath: truncated WAV: RIFF header");
  await expectFrequency(page, 440);
  // Bypass only the page-side length check: the real store must refuse this
  // validly decoded replacement and leave preview, export and playback alone.
  const previous = await page.evaluateHandle(() => window.__moondspEngine!.samples.recording("breath"));
  await page.evaluate(() => {
    const post = Worker.prototype.postMessage;
    Worker.prototype.postMessage = function(message, transfer) {
      if (message?.type === "sample-load" && message.slot === window.__moondspEngine!.samples.entries.get("breath")!.slot) {
        Worker.prototype.postMessage = post;
        message.data = new Float32Array(1_440_001);
      }
      Reflect.apply(post, this, [message, transfer]);
    };
  });
  await file.setInputFiles({ ...tone(220), name: "refused.wav" });
  await add.click();
  await expect(page.locator("#local-status")).toContainText("breath: length");
  await expect(page.locator("#local-list")).toContainText("Loaded · voice.wav");
  expect(await page.evaluate(old => window.__moondspEngine!.samples.recording("breath") === old, previous)).toBe(true);
  const downloading = page.waitForEvent("download");
  await page.locator("#local-export").click();
  const path = await (await downloading).path();
  expect(JSON.parse(await readFile(path, "utf8")).samples).toEqual([{ name: "breath", root: "A4", file: "voice.wav", channels: "preserve" }]);
  await expectFrequency(page, 440);
  await file.setInputFiles({ ...tone(330), name: "accepted.wav" });
  await page.locator("#local-name").fill("breath");
  await add.click();
  await expect(page.locator("#local-list")).toContainText("Loaded · accepted.wav");
  expect(await page.evaluate(old => window.__moondspEngine!.samples.recording("breath") === old, previous)).toBe(false);
  await expectFrequency(page, 330);
});

test("a newer selection wins and its exported manifest reopens without audio", async ({ page }) => {
  await page.goto("/");
  await page.locator("#sounds-toggle").click();
  await page.locator("#local-picker summary").click();
  const file = page.locator("#local-file");
  await file.setInputFiles({ ...tone(220), name: "old.wav" });
  // Start the read and change files in one task, before a worker can respond.
  await file.evaluate((input: HTMLInputElement) => {
    document.querySelector<HTMLButtonElement>("#local-load")!.click();
    const transfer = new DataTransfer();
    transfer.items.add(new File([input.files![0]], "new.wav"));
    input.files = transfer.files;
    input.dispatchEvent(new Event("change"));
  });
  await page.locator("#local-load").click();
  await expect(page.locator("#local-list")).toContainText("Prepared · new.wav");
  const downloading = page.waitForEvent("download");
  await page.locator("#local-export").click();
  const download = await downloading;
  await page.reload();
  await expect(page.locator("body")).toHaveAttribute("data-authoring", "ready");
  await page.locator("#local-manifest").setInputFiles(await download.path());
  await expect(page.locator("#local-list li")).toHaveCount(1);
  await expect(page.locator("#local-list")).toContainText("new · A4Missing · new.wav");
  await page.locator("#local-manifest").setInputFiles({
    name: "duplicate.json", mimeType: "application/json",
    buffer: Buffer.from('{"samples":[{"name":"first","name":"second","file":"x.wav","root":"A4"}]}'),
  });
  await expect(page.locator("#local-status")).toContainText("invalid sample bank JSON");
  await expect(page.locator("#local-list li")).toHaveCount(1);
  const fresh = { name: "fresh", file: "fresh.wav", root: "A4", channels: "mono" };
  const upload = (samples: typeof fresh[]) => page.locator("#local-manifest").setInputFiles({
    name: "more.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify({ samples })),
  });
  await upload([fresh, { ...fresh, name: "new", file: "other.wav" }]);
  await expect(page.locator("#local-status")).toHaveClass(/is-error/);
  await expect(page.locator("#local-list li")).toHaveCount(1);
  await upload([fresh]);
  await expect(page.locator("#local-list li")).toHaveCount(2);
});

test("a full UTF-8 manifest reopens but combining imports can exceed the export limit", async ({ page }) => {
  await page.goto("/");
  await page.locator("#sounds-toggle").click();
  await page.locator("#local-picker summary").click();
  const upload = page.locator("#local-manifest");
  const save = page.locator("#local-export");
  const rows = page.locator("#local-list li");
  const bank = (name: string, file: string) => ({
    name: "bank.json", mimeType: "application/json",
    buffer: Buffer.from(JSON.stringify({ samples: [{ name, file, root: "A4", channels: "mono" }] })),
  });
  const limit = 1024 * 1024;
  const remaining = limit - bank("voice", ".wav").buffer.length;
  const path = "é".repeat(Math.floor(remaining / 2)) + "x".repeat(remaining % 2) + ".wav";
  await upload.setInputFiles(bank("voice", path));
  await expect(rows).toHaveCount(1);
  const downloading = page.waitForEvent("download");
  await save.click();
  const download = await (await downloading).path();
  const bytes = await readFile(download);
  expect(bytes.length).toBe(limit);
  expect(JSON.parse(bytes.toString()).samples[0].file).toBe(path);
  await page.reload();
  await expect(page.locator("body")).toHaveAttribute("data-authoring", "ready");
  await page.locator("#sounds-toggle").click();
  await page.locator("#local-picker summary").click();
  await upload.setInputFiles(download);
  await expect(rows).toHaveCount(1);
  await upload.setInputFiles(bank("second", "second.wav"));
  await expect(rows).toHaveCount(2);
  const downloads: string[] = [];
  page.on("download", file => downloads.push(file.suggestedFilename()));
  await save.click();
  await expect(page.locator("#local-status")).toContainText(/exceeds 1 MiB.*shorter names/);
  await expect(page.locator("#local-status")).toBeInViewport();
  await expect(rows.first()).toContainText("…");
  await expect(rows).toHaveCount(2);
  expect(downloads).toEqual([]);
});

test("preview and the real engine keep isolated channels across a live replacement", async ({ page }) => {
  await page.goto("/");
  const levels = await page.evaluateHandle(() => {
    const meters: AnalyserNode[] = [];
    window.AudioWorkletNode = class extends AudioWorkletNode {
      constructor(...args: ConstructorParameters<typeof AudioWorkletNode>) {
        super(...args);
        const split = this.context.createChannelSplitter(2);
        this.connect(split);
        for (let c = 0; c < 2; c++) {
          const meter = this.context.createAnalyser();
          split.connect(meter, c);
          meters.push(meter);
        }
      }
    };
    return () => meters.map(meter => {
      const data = new Float32Array(meter.fftSize);
      meter.getFloatTimeDomainData(data);
      return Math.max(...data.map(Math.abs));
    });
  });
  await replaceCode(page, 's("voice*8")');
  await page.locator("#sounds-toggle").click();
  await page.locator("#local-picker summary").click();
  await page.locator("#local-file").setInputFiles(tone(440, 24000, 2));
  await page.locator("#local-load").click();
  await expect(page.locator("#local-list")).toContainText("Prepared · voice.wav");
  const audio = await page.evaluate(() => {
    const { pcm, channels, sampleRate } = window.__moondspEngine!.samples.recording("voice");
    return { duration: pcm.length / channels / sampleRate, peak: Math.max(...pcm.filter((_, i) => i % 2 === 0)), right: Math.max(...pcm.filter((_, i) => i % 2 === 1).map(Math.abs)) };
  });
  expect(audio.duration).toBeCloseTo(0.5, 4);
  expect(audio.peak).toBeCloseTo(18000 / 32768, 3);
  expect(audio.right).toBe(0);
  await page.locator("#sounds-toggle").click();
  await page.locator("#start").click();
  const sounding = () => levels.evaluate(read => read().map(peak => peak > 0.005));
  await expect.poll(sounding).toEqual([true, false]);
  const right = tone(660, 24000, 2);
  for (let i = 44; i < right.buffer.length; i += 4) {
    right.buffer.writeInt16LE(right.buffer.readInt16LE(i), i + 2);
    right.buffer.writeInt16LE(0, i);
  }
  await page.locator("#sounds-toggle").click();
  await page.locator("#local-file").setInputFiles(right);
  await page.locator("#local-load").click();
  await expect.poll(sounding).toEqual([false, true]);
});

test("reconnecting a manifest applies only explicit downmix and round-trips the policy", async ({ page }) => {
  await page.goto("/");
  await page.locator("#sounds-toggle").click();
  await page.locator("#local-picker summary").click();
  const samples = ["mono", "preserve", undefined].map((channels, i) => ({ name: `rain${i}`, file: `rain${i}.wav`, root: "A4", channels }));
  await page.locator("#local-manifest").setInputFiles({ name: "bank.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify({ samples })) });
  await expect(page.locator("#local-list li")).toHaveCount(3);
  for (const { name, file, channels } of samples) {
    await page.locator("#local-file").setInputFiles({ ...tone(440, 4800, 2), name: file });
    await page.locator("#local-load").click();
    await expect(page.locator("#local-list")).toContainText(`Prepared · ${file}`);
    const result = await page.evaluate(key => {
      const { channels, pcm } = window.__moondspEngine!.samples.recording(key);
      return { width: channels, peak: Math.max(...pcm) };
    }, name);
    expect(result.width).toBe(channels === "mono" ? 1 : 2);
    expect(result.peak).toBeCloseTo((channels === "mono" ? 9000 : 18000) / 32768, 3);
  }
  const downloading = page.waitForEvent("download");
  await page.locator("#local-export").click();
  const path = await (await downloading).path();
  expect(JSON.parse(await readFile(path, "utf8")).samples).toEqual(samples.map(s => ({ ...s, channels: s.channels ?? "preserve" })));
});

test("manual roots follow Mini whitespace rules on add and replacement", async ({ page }) => {
  await page.goto("/");
  await page.locator("#sounds-toggle").click();
  await page.locator("#local-picker summary").click();
  const file = page.locator("#local-file");
  const root = page.locator("#local-root");
  const add = page.locator("#local-load");
  await file.setInputFiles(tone(440));
  await root.fill("\u00a0A4");
  await add.click();
  await expect(page.locator("#local-status")).toContainText("needs a root note");
  await expect(page.locator("#local-list li")).toHaveCount(0);
  await root.fill("\t A4 ");
  await add.click();
  await expect(page.locator("#local-list")).toContainText("Prepared · voice.wav");
  await file.setInputFiles(tone(330));
  await expect(add).toHaveText("Replace");
  await root.fill("\u00a0A4");
  await expect(add).toBeDisabled();
  await root.fill(" A4 ");
  await expect(add).toBeEnabled();
  await root.fill("A3");
  await expect(add).toBeDisabled();
  await root.fill("69");
  await expect(add).toBeEnabled();
  await add.click();
  await expect(page.locator("#local-status")).toHaveText("Prepared voice · A4");
  const download = page.waitForEvent("download");
  await page.locator("#local-export").click();
  const path = await (await download).path();
  expect(JSON.parse(await readFile(path, "utf8")).samples).toEqual([{ name: "voice", root: "A4", file: "voice.wav", channels: "preserve" }]);
});

test("manifest imports reject malformed UTF-8, invalid roots and unknown channel policies atomically", async ({ page }) => {
  await page.goto("/");
  await page.locator("#sounds-toggle").click();
  await page.locator("#local-picker summary").click();
  const upload = (buffer: Buffer) => page.locator("#local-manifest").setInputFiles({
    name: "bank.json", mimeType: "application/json", buffer,
  });
  const entry = { name: "first", file: "first.wav", root: "A4", channels: "mono" };
  await upload(Buffer.from(JSON.stringify({ samples: [entry] })));
  await expect(page.locator("#local-list")).toContainText("first.wav");
  const next = { ...entry, name: "next", file: "next.wav" };
  for (const [name, channels] of [["wide", "surround"], ["invalid", null]]) {
    await upload(Buffer.from(JSON.stringify({ samples: [next, { ...next, name, channels }] })));
    await expect(page.locator("#local-status")).toContainText("invalid sample bank JSON");
    await expect(page.locator("#local-list li")).toHaveCount(1);
  }
  const bank = (root: string) => JSON.stringify({ samples: [next, { ...entry, name: "last", file: "x.wav", root }] });
  await upload(Buffer.from(bank("A4").replace("x.wav", "x\xff.wav"), "latin1"));
  await expect(page.locator("#local-status")).toContainText("UTF-8");
  await upload(Buffer.from(bank("\u00a0A4")));
  await expect(page.locator("#local-status")).toContainText("needs a root note");
  await expect(page.locator("#local-list li")).toHaveCount(1);
  await upload(Buffer.from(bank("\t A4 \n")));
  await expect(page.locator("#local-list li")).toHaveCount(3);
  await expect(page.locator("#local-list")).toContainText("last · A4");
});

test("import declares missing names without fetching local files; reconnect loads FLAC", async ({ page }) => {
  const requests: string[] = [];
  page.on("request", request => requests.push(request.url()));
  await page.goto("/");
  await replaceCode(page, 's("bd breath hh breath")');
  await page.locator("#sounds-toggle").click();
  await page.locator("#local-picker summary").click();
  await page.locator("#local-manifest").setInputFiles({ name: "samples.json", mimeType: "application/json",
    buffer: Buffer.from(JSON.stringify({ samples: [{ name: "breath", root: " Bb ", file: "voice.flac", channels: "mono" }] })) });
  await expect(page.locator("#local-list")).toContainText("Missing");
  await expect(page.getByRole("button", { name: "Clear Hi-hat at source step 3", exact: true })).toBeVisible();
  await page.getByRole("button", { name: "Preview breath" }).click();
  await expect(page.locator("#sound-browser")).toContainText("Reconnect breath");
  await page.getByRole("button", { name: "Reconnect breath" }).click();
  await page.locator("#local-file").setInputFiles("public/samples/vcsl/upright_a4.flac");
  await expect(page.locator("#local-load")).toBeEnabled();
  await page.locator("#local-load").click();
  await expect(page.locator("#local-list")).toContainText("Prepared");
  await replaceCode(page, 'note("A4 A5").s("breath") + s("piano_c4")');
  await page.locator("#start").click();
  await expect(page.locator("#local-list")).toContainText("Loaded");
  await expect.poll(() => frequency(page)).toBeGreaterThan(0);
  await expect(page.locator("#sample-status")).toBeHidden();
  expect(requests.filter(url => /breath|voice\.flac/.test(url))).toEqual([]);
});

test("import during playback reports missing audio until reconnection", async ({ page }) => {
  await page.goto("/");
  await replaceCode(page, 's("bd")');
  await page.locator("#start").click();
  await expect.poll(() => page.evaluate(() => window.__moondspEngine!.getStatus().kind)).toBe("running");
  await page.locator("#sounds-toggle").click();
  await page.locator("#local-picker summary").click();
  await page.locator("#local-manifest").setInputFiles({ name: "samples.json", mimeType: "application/json",
    buffer: Buffer.from('{"samples":[{"name":"breath","root":"A4","file":"voice.wav","channels":"mono"}]}') });
  await expect(page.locator("#sample-status")).toContainText("breath (Reconnect in Local samples)");
  await page.getByRole("button", { name: "Reconnect breath" }).click();
  await page.locator("#local-file").setInputFiles(tone(440));
  await page.locator("#local-load").click();
  await expect(page.locator("#local-list")).toContainText("Loaded");
  await expect(page.locator("#sample-status")).toBeHidden();
});

test("export warns before two local recordings share a filename", async ({ page }) => {
  await page.goto("/");
  await page.locator("#sounds-toggle").click();
  await page.locator("#local-picker summary").click();
  for (const hz of [220, 440]) {
    await page.locator("#local-file").setInputFiles(tone(hz));
    await page.locator("#local-name").fill(`tone${hz}`);
    await page.locator("#local-load").click();
    await expect(page.locator("#local-list")).toContainText(`tone${hz}`);
  }
  let warning = "";
  page.once("dialog", async dialog => { warning = dialog.message(); await dialog.dismiss(); });
  await page.locator("#local-export").click();
  expect(warning).toContain("voice.wav");
});

test("a new output rate does not charge incompatible recordings against the new store", async ({ page }) => {
  test.setTimeout(45_000);
  await page.addInitScript(() => {
    window.AudioContext = class extends AudioContext {
      constructor(options?: AudioContextOptions) {
        super({ ...options, sampleRate: options ? 96000 : 48000 });
      }
    };
  });
  await page.goto("/?nativeSampleRate=1");
  await replaceCode(page, 's("bd")');
  await page.locator("#sounds-toggle").click();
  await page.locator("#local-picker summary").click();
  const long = Buffer.alloc(44 + 30 * 96000);
  tone(220).buffer.copy(long);
  long.writeUInt32LE(long.length - 8, 4);
  long.writeUInt32LE(long.length - 44, 40);
  for (let i = 0; i < 4; i++) {
    await page.locator("#local-file").setInputFiles({ name: `long${i}.wav`, mimeType: "audio/wav", buffer: long });
    await page.locator("#local-load").click();
    await expect(page.locator("#local-list")).toContainText(`Prepared · long${i}.wav`);
  }
  await page.locator("#start").click();
  await expect(page.locator("#sample-status")).toContainText("Output rate changed");
  await page.getByRole("button", { name: "Replace long0" }).click();
  await page.locator("#local-file").setInputFiles(tone(440));
  await page.locator("#local-load").click();
  await expect(page.locator("#local-list")).toContainText("Loaded · voice.wav");
});
