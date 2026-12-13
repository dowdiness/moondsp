import { expect, test } from "@playwright/test";
import { readFileSync } from "node:fs";
import { prepare_recording } from "../src/generated/authoring.js";
import { factoryScalars, recordedBank, RECORDED_SAMPLES, SAMPLE_MAX_FRAMES, SAMPLE_STORE_SCALARS } from "../src/generated/recorded-samples.js";
import { Draft } from "../src/authoring";
import { ProjectSamples } from "../src/local-samples";

function recording(file: string, frames: number, channels: 1 | 2 = 1) {
  return { file, audio: { pcm: new Float32Array(frames * channels), sampleRate: 48000, channels } };
}

test("registration rejects a whole bad batch and schedules layout and PCM before notifying views", () => {
  const project = new ProjectSamples();
  const draft = new Draft('s("rain")');
  const sent: unknown[] = [];
  const port = { postMessage(message: unknown) { sent.push(message); } } as MessagePort;
  project.connect(port, 48000, reason => { throw new Error(reason); });
  const view = new AbortController();
  project.observe(() => { throw new Error("view failed"); }, view.signal);
  const rain = { name: "rain", policy: "preserve", root: "A4", file: "rain.wav" } as const;
  expect(() => project.register(draft, [rain, { ...rain, name: "bd" }])).toThrow();
  expect(project.entries.size).toBe(0);
  expect(sent).toEqual([]);
  const pcm = new Float32Array([0.25, -0.5]);
  const audio = { pcm, channels: 1, sampleRate: 48000 } as const;
  expect(() => project.register(draft, [{ ...rain, audio }])).toThrow("view failed");
  expect(sent).toEqual([
    { type: "sample-layout", entries: [{ name: "rain", root: 69, missing: false }] },
    { type: "sample-load", channels: 1, slot: project.entries.get("rain")!.slot, id: 1, data: pcm },
  ]);
  view.abort();
  const rainEntry = project.entries.get("rain")!;
  expect(project.state(rainEntry)).toBe("Prepared");
  expect(project.receive({ kind: "sample-receipt", name: "rain", id: 1, refusal: null })).toBe(true);
  expect(project.state(rainEntry)).toBe("Loaded");
  project.disconnect(port);
  expect(project.entries.get("rain")).toBe(rainEntry);
  expect(project.state(rainEntry)).toBe("Prepared");
  expect(project.recording("rain")).toBe(audio);
});

test("a matching receipt advances the queue, but only success publishes its file and PCM together", () => {
  const project = new ProjectSamples();
  const draft = new Draft('s("rain")');
  const rain = { name: "rain", root: "A4" };
  const first = recording("a.wav", 400);
  const latest = recording("d.wav", 800, 2);
  project.select(draft, rain, first);
  const port = { postMessage() {} } as MessagePort;
  project.connect(port, 48000, reason => { throw new Error(reason); });
  const receipt = { kind: "sample-receipt", name: "rain", id: 1, refusal: null } as const;
  expect(project.receive(receipt)).toBe(true);
  project.select(draft, rain, recording("b.wav", 600));
  project.select(draft, rain, recording("c.wav", 700));
  project.select(draft, rain, latest);
  expect(project.receive(receipt)).toBe(false);
  expect(project.receive({ ...receipt, id: 2, name: "wind" })).toBe(false);
  expect(project.receive({ ...receipt, id: 2, refusal: "memory" })).toBe(true);
  const current = project.entries.get("rain")!;
  expect(project.state(current)).toBe("Loaded");
  expect(current.file).toBe(first.file);
  expect(project.recording("rain")).toBe(first.audio);
  expect(project.receive({ ...receipt, id: 3 })).toBe(true);
  expect(project.entries.get("rain")?.file).toBe(latest.file);
  expect(project.recording("rain")).toBe(latest.audio);
  expect(project.state(project.entries.get("rain")!)).toBe("Loaded");
});

test("selection reserves the largest possible winner per name, excluding the replaced slot", () => {
  const project = new ProjectSamples();
  const draft = new Draft('s("a")');
  const select = (name: string, frames: number, channels: 1 | 2 = 1) =>
    project.select(draft, { name, root: "A4" }, recording(name, frames, channels));
  for (const name of ["a", "b", "c", "d"]) {
    select(name, 1_400_000);
  }
  project.connect({ postMessage() {} } as MessagePort, 48000, reason => { throw new Error(reason); });
  select("d", 720_000, 2);
  const free = SAMPLE_STORE_SCALARS - factoryScalars(48000) - 3 * 1_400_000 - 1_440_000;
  expect(() => select("new", free + 1)).toThrow("Sample memory limit");
  expect(select("new", free)).toBe("Queued");
  expect(select("d", 1_440_000)).toBe("Queued");
});

test("the reserve covers Web Audio resampling, including fractional frame lengths", async ({ page }) => {
  await page.goto("/");
  for (const rate of [44100, 44101, 48000]) {
    const bank = recordedBank(rate);
    const decoded = await page.evaluate(async ({ rate, names }) => {
      const ctx = new OfflineAudioContext(1, 1, rate);
      const lengths = [];
      for (const { name } of names) {
        const response = await fetch(`/samples/vcsl/${name}.flac`);
        const audio = await ctx.decodeAudioData(await response.arrayBuffer());
        lengths.push({ frames: audio.length, channels: audio.numberOfChannels });
      }
      return lengths;
    }, { rate, names: bank });
    for (const [i, { name, frames, channels }] of bank.entries()) {
      expect(decoded[i].frames, `${name} at ${rate} Hz`).toBeLessThanOrEqual(frames);
      expect(decoded[i].channels).toBe(channels);
    }
    const generated = Math.round(1.5 * rate) + Math.round(0.3 * rate);
    expect(bank.reduce((sum, entry) => sum + entry.frames * entry.channels, generated)).toBe(factoryScalars(rate));
  }
});

test("factory reserve matches decoded recordings plus ping and burst", () => {
  for (const rate of [44100, 48000]) {
    let scalars = Math.round(1.5 * rate) + Math.round(0.3 * rate);
    for (const { name, channels } of RECORDED_SAMPLES) {
      const file = new URL(`../public/samples/vcsl/${name}.flac`, import.meta.url);
      prepare_recording(readFileSync(file), rate, "preserve", (pcm, width) => {
        expect(width).toBe(channels);
        expect(pcm.length / width).toBeLessThanOrEqual(SAMPLE_MAX_FRAMES);
        scalars += pcm.length;
      }, reason => { throw new Error(`${name}: ${reason}`); });
    }
    expect(factoryScalars(rate)).toBe(scalars);
    expect(scalars).toBeLessThan(SAMPLE_STORE_SCALARS);
  }
});
