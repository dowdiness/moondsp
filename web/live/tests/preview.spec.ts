import { expect, test } from "@playwright/test";
import { Previewer } from "../src/preview";
import { ScoreProgram } from "../src/score-program";
import { SampleLoader, type SampleEntry, type SampleLoad } from "../../sample-loader.js";
import { RECORDED_SAMPLES } from "../src/generated/recorded-samples.js";
import { RATE, wasm } from "./score-player";

/** What a score is in the engine: its first `frames` on the left. */
function heard(text: string, frames: number, entries: SampleEntry[] = [], load?: SampleLoad): number[] {
  const program = new ScoreProgram(wasm, RATE, () => {});
  const samples = new SampleLoader(program.wasm, () => {});
  samples.installLayout(entries);
  if (load) samples.receive(load);
  while (samples.step());
  const score = program.compile({ text });
  if (!("words" in score)) throw Error(score.message);
  expect(program.take(score, "beginning")).toBeNull();
  const samplesHeard: number[] = [];
  while (samplesHeard.length < frames) {
    program.process();
    samplesHeard.push(...program.left);
  }
  return samplesHeard.slice(0, frames);
}

/** Longer than one cycle, so that a pattern would begin it again. */
const FRAMES = 3 * RATE;
const tone = (channels: 1 | 2) => Float32Array.from({ length: FRAMES * channels }, (_, i) => 0.8 * Math.sin(Math.floor(i / channels) / 20));
const { slot, name } = RECORDED_SAMPLES.find(({ channels }) => channels === 1)!;
const FACTORY = new SampleLoader(new ScoreProgram(wasm, RATE, () => {}).wasm, () => {}).names.filter(Boolean).length;
const mine: SampleEntry[] = [{ name: "other", root: 60, missing: true }, { name: "mine", root: 62.5, missing: false }];

const PREVIEWS = {
  "a built-in sound": { text: 'bpm(120); s("pluck").gate(0.5)' },
  "a sound of the text": { text: 'sound beep(pitch) { output saw(pitch) * decay(0.4); }\nbpm(120); s("beep").gate(0.5)' },
  "a recording": { text: `bpm(120); s("${name}").slow(64)`, load: { type: "sample-load", slot, channels: 1, data: tone(1) } },
  "a stereo file of the user": { text: 'bpm(120); s("mine").slow(64)', entries: mine,
    load: { type: "sample-load", slot: FACTORY + 1, id: 1, channels: 2, data: tone(2) } },
} as const;

for (const [what, preview] of Object.entries(PREVIEWS)) {
  test(`the preview of ${what} is what a score plays`, () => {
    const load = "load" in preview ? preview.load : undefined;
    const entries = "entries" in preview ? preview.entries : undefined;
    const { left } = new Previewer(wasm, RATE).render({ text: preview.text, entries, load });
    // Without the end, which fades out.
    const until = left.length - 0.03 * RATE;
    expect(Math.abs(left.at(-1)!)).toBeLessThan(0.001);
    expect(left.length).toBeGreaterThanOrEqual(load ? FRAMES : 0.85 * RATE);
    expect(Math.max(...left)).toBeGreaterThan(0.02);
    expect([...left.slice(0, until)]).toEqual(heard(preview.text, until, entries, load));
  });
}

test("one previewer plays one sound after the other, and says why it cannot", () => {
  const previewer = new Previewer(wasm, RATE);
  const { recording } = { recording: PREVIEWS["a recording"] };
  const first = previewer.render(recording);
  previewer.render(PREVIEWS["a stereo file of the user"]);
  previewer.render(PREVIEWS["a built-in sound"]);
  expect(previewer.render(recording)).toEqual(first);
  const load = { ...recording.load, data: new Float32Array([0, NaN]) };
  expect(() => previewer.render({ ...recording, load })).toThrow(`${name}: non-finite sample`);
  expect(() => previewer.render({ text: 's("nobody")' })).toThrow("nobody");
});
