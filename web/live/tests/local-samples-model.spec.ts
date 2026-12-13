import { expect, test } from "@playwright/test";
import { readFileSync } from "node:fs";
import { prepare_recording } from "../src/generated/authoring.js";
import { factoryScalars, recordedBank, RECORDED_SAMPLES, SAMPLE_MAX_FRAMES, SAMPLE_STORE_SCALARS } from "../src/generated/recorded-samples.js";
import { Draft } from "../src/authoring";
import { fitsSelection, ProjectSamples, settleTransfer, type LocalSample } from "../src/local-samples";

// These decisions consume buffer identity, rate and length without reading PCM.
function recording(file: string, length: number, sampleRate = 48000) {
  return { file, buffer: { length, sampleRate } as AudioBuffer };
}

test("registration rejects a whole bad batch and schedules layout and PCM before notifying views", () => {
  const project = new ProjectSamples();
  const draft = new Draft('s("rain")');
  const sent: unknown[] = [];
  const port = { postMessage(message: unknown) { sent.push(message); } } as MessagePort;
  project.connect(port, 48000, reason => { throw new Error(reason); });
  const view = new AbortController();
  project.observe(() => { throw new Error("view failed"); }, view.signal);
  const rain = { name: "rain", root: "A4", file: "rain.wav" };
  expect(() => project.register(draft, [rain, { ...rain, name: "bd" }])).toThrow();
  expect(project.entries.size).toBe(0);
  expect(sent).toEqual([]);
  const pcm = new Float32Array([0.25, -0.5]);
  const buffer = { sampleRate: 48000, getChannelData: () => pcm } as AudioBuffer;
  expect(() => project.register(draft, [{ ...rain, buffer }])).toThrow("view failed");
  expect(sent).toEqual([
    { type: "sample-layout", entries: [{ name: "rain", root: 69, missing: false }] },
    { type: "sample-load", channels: 1, slot: project.entries.get("rain")!.slot, id: 1, data: pcm },
  ]);
  view.abort();
  expect(project.receive({ kind: "sample-receipt", name: "rain", id: 1, refusal: null })).toBe(true);
  expect(project.entries.get("rain")?.state).toBe("Loaded");
});

test("a matching receipt advances the queue, but only success publishes its file and PCM together", () => {
  const current: LocalSample = {
    name: "rain", root: "A4", midi: 69, slot: 11, state: "Loaded", ...recording("a.wav", 400),
  };
  const samples = new Map([[current.name, current]]);
  const pending = recording("b.wav", 600);
  const next = recording("c.wav", 800);
  const transfers = new Map([[current.name, { id: 5, recording: pending, next }]]);
  const receipt = { kind: "sample-receipt", name: "rain", id: 5, refusal: null } as const;
  expect(settleTransfer(samples, transfers, { ...receipt, id: 4 })).toBeNull();
  expect(settleTransfer(samples, transfers, { ...receipt, name: "wind" })).toBeNull();
  const rejected = settleTransfer(samples, transfers, { ...receipt, refusal: "memory" });
  expect(rejected?.sample).toBe(current);
  expect(rejected?.next).toBe(next);
  const accepted = settleTransfer(samples, transfers, receipt);
  expect(accepted?.sample).toEqual({ ...current, ...pending });
  expect(accepted?.next).toBe(next);
  expect(current.file).toBe("a.wav");
});

test("selection reserves the largest possible winner per name, excluding the replaced slot", () => {
  const samples = new Map<string, LocalSample>();
  for (const name of ["a", "b", "c", "d"]) {
    samples.set(name, { name, root: "A4", midi: 69, slot: 11 + samples.size, state: "Loaded", ...recording(name, 1_400_000) });
  }
  const transfers = new Map([["d", { id: 2, recording: recording("e", 500), next: recording("f", 1_440_000) }]]);
  const free = SAMPLE_STORE_SCALARS - factoryScalars(48000) - 3 * 1_400_000 - 1_440_000;
  expect(fitsSelection(samples, transfers, "new", recording("g", free).buffer)).toBe(true);
  expect(fitsSelection(samples, transfers, "new", recording("g", free + 1).buffer)).toBe(false);
  expect(fitsSelection(samples, transfers, "d", recording("g", free + 1).buffer)).toBe(true);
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
    let frames = Math.round(1.5 * rate) + Math.round(0.3 * rate);
    for (const { name } of RECORDED_SAMPLES) {
      const file = new URL(`../public/samples/vcsl/${name}.flac`, import.meta.url);
      prepare_recording(readFileSync(file), rate, pcm => {
        expect(pcm.length).toBeLessThanOrEqual(SAMPLE_MAX_FRAMES);
        frames += pcm.length;
      }, reason => { throw new Error(`${name}: ${reason}`); });
    }
    expect(factoryScalars(rate)).toBe(frames);
    expect(frames).toBeLessThan(SAMPLE_STORE_SCALARS);
  }
});
