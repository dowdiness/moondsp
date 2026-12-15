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
  // A sample-rate mismatch in a multi-entry batch must also reject atomically.
  const wrongRate = { pcm: new Float32Array([0.1]), channels: 1, sampleRate: 44100 } as const;
  const goodAudio = { pcm: new Float32Array([0.25, -0.5]), channels: 1, sampleRate: 48000 } as const;
  expect(() => project.register(draft, [
    { ...rain, audio: goodAudio },
    { ...rain, name: "wind", audio: wrongRate },
  ])).toThrow("Output rate changed");
  expect(project.entries.size).toBe(0);
  expect(sent).toEqual([]);
  const pcm = goodAudio.pcm;
  expect(() => project.register(draft, [{ ...rain, audio: goodAudio }])).toThrow("view failed");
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
  expect(project.recording("rain")).toBe(goodAudio);
});

test("a matching receipt advances the queue, but only success publishes its file and PCM together", () => {
  const project = new ProjectSamples();
  const draft = new Draft('s("rain")');
  const rain = { name: "rain", root: "A4" };
  const first = recording("a.wav", 400);
  const latest = recording("d.wav", 800, 2);
  const sent: { type: string; id?: number; channels?: number; data?: Float32Array }[] = [];
  project.select(draft, rain, first);
  const port = { postMessage(message: { type: string; id?: number; channels?: number; data?: Float32Array }) { sent.push(message); } } as MessagePort;
  project.connect(port, 48000, reason => { throw new Error(reason); });
  const receipt = { kind: "sample-receipt", name: "rain", id: 1, refusal: null } as const;
  expect(project.receive(receipt)).toBe(true);
  project.select(draft, rain, recording("b.wav", 600));
  project.select(draft, rain, recording("c.wav", 700));
  project.select(draft, rain, latest);
  // Only one in-flight replacement is posted; superseding selections coalesce into one pending slot.
  expect(sent.filter(message => message.type === "sample-load").map(message => message.id)).toEqual([1, 2]);
  expect(project.receive(receipt)).toBe(false);
  expect(project.receive({ ...receipt, id: 2, name: "wind" })).toBe(false);
  expect(project.receive({ ...receipt, id: 2, refusal: "memory" })).toBe(true);
  const current = project.entries.get("rain")!;
  expect(project.state(current)).toBe("Loaded");
  expect(current.file).toBe(first.file);
  expect(project.recording("rain")).toBe(first.audio);
  // After id 2 settles, only the latest superseding selection (d.wav) is posted as id 3.
  const loads = sent.filter(message => message.type === "sample-load");
  expect(loads.map(message => message.id)).toEqual([1, 2, 3]);
  expect(loads[2].channels).toBe(2);
  expect(loads[2].data?.length).toBe(1600);
  expect(project.receive({ ...receipt, id: 3 })).toBe(true);
  expect(project.entries.get("rain")?.file).toBe(latest.file);
  expect(project.recording("rain")).toBe(latest.audio);
  expect(project.state(project.entries.get("rain")!)).toBe("Loaded");
});

test("stale receipts from a previous session are ignored after reconnect", () => {
  const project = new ProjectSamples();
  const draft = new Draft('s("rain")');
  const rain = { name: "rain", root: "A4" };
  const initial = recording("a.wav", 400);
  const replacement = recording("b.wav", 500, 2);
  const events: unknown[] = [];
  const view = new AbortController();
  project.observe(change => events.push(change), view.signal);

  expect(project.select(draft, rain, initial)).toBe("Prepared");
  const entry = project.entries.get("rain")!;
  expect(project.state(entry)).toBe("Prepared");

  const port1 = { postMessage() {} } as MessagePort;
  project.connect(port1, 48000, reason => { throw new Error(reason); });
  expect(project.receive({ kind: "sample-receipt", name: "rain", id: 1, refusal: null })).toBe(true);
  expect(project.state(project.entries.get("rain")!)).toBe("Loaded");

  // Start a replacement on port1, then disconnect before its receipt arrives.
  expect(project.select(draft, rain, replacement)).toBe("Queued");
  project.disconnect(port1);
  expect(events.at(-1)).toEqual({ kind: "closed", interrupted: new Set(["rain"]) });
  expect(project.state(project.entries.get("rain")!)).toBe("Prepared");
  expect(project.entries.get("rain")?.file).toBe("a.wav");
  expect(project.recording("rain")).toBe(initial.audio);

  // Reconnect on port2: transfer IDs continue monotonically (id 3 for a.wav).
  const sentOnPort2: { type: string; id?: number }[] = [];
  const port2 = { postMessage(message: { type: string; id?: number }) { sentOnPort2.push(message); } } as MessagePort;
  project.connect(port2, 48000, reason => { throw new Error(reason); });
  expect(sentOnPort2.filter(message => message.type === "sample-load").map(message => message.id)).toEqual([3]);

  // Late receipts from port1 (id 1 or id 2) must be ignored without notifying views.
  const eventCount = events.length;
  expect(project.receive({ kind: "sample-receipt", name: "rain", id: 1, refusal: null })).toBe(false);
  expect(project.receive({ kind: "sample-receipt", name: "rain", id: 2, refusal: null })).toBe(false);
  expect(events).toHaveLength(eventCount);
  expect(project.state(project.entries.get("rain")!)).toBe("Prepared");
  expect(project.entries.get("rain")?.file).toBe("a.wav");
  expect(project.recording("rain")).toBe(initial.audio);

  // Receipt for the current session (id 3) installs the project recording.
  expect(project.receive({ kind: "sample-receipt", name: "rain", id: 3, refusal: null })).toBe(true);
  expect(project.state(project.entries.get("rain")!)).toBe("Loaded");
  expect(project.entries.get("rain")?.file).toBe("a.wav");
  expect(project.recording("rain")).toBe(initial.audio);
  view.abort();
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
