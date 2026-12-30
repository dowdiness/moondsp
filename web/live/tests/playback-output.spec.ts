import { readFileSync } from "node:fs";
import { expect, test } from "@playwright/test";
import { BLOCK_FRAMES } from "../../sound-ring.js";
import { Draft } from "../src/authoring";
import { ScoreProgram, type ScoreText } from "../src/score-program";
import { wasm } from "./score-player";

const BLOCKS = 700;
const SCORES = {
  attack: 'note("64 ~ 64 ~").attack(0.001).hold(0.005).release(0.002).pan(0.25)',
  sustained: 'note("60 64 67 65").fast(3).pan(tri).room(0.6).delay(0.4).release(1)',
  fan: `bpm(1000);let a=note("60").pan(tri).release(2);stack(${Array(73).fill("a").join(",")})`,
  // scripts/compare-with-command-line.mjs shows that the command line plays it so too.
  written: readFileSync(new URL("../../../examples/instruments/beep.mini", import.meta.url), "utf8"),
};

function textOf(whole: string): ScoreText {
  const { wire, sounds } = new Draft(whole).prepare();
  return { wire, sounds };
}

/** What the player renders without a browser, left and right in turn. */
function reference(text: string, rate: number): number[] {
  const program = new ScoreProgram(wasm, rate, () => {});
  const score = program.compile(textOf(text));
  if (!("words" in score)) throw Error(score.message);
  program.wasm.player_set_gain(0.6);
  program.take(score, "beginning");
  const samples: number[] = [];
  for (let block = 0; block < BLOCKS; block++) {
    program.process();
    for (let i = 0; i < BLOCK_FRAMES; i++) samples.push(program.wasm.player_left_sample(i), program.wasm.player_right_sample(i));
  }
  return samples;
}

for (const rate of [44100, 48000, 96000]) {
  for (const [name, text] of Object.entries(SCORES)) {
    test(`the browser gives out what the player renders: ${name} at ${rate} Hz`, async ({ page }) => {
      await page.goto(`/?sampleRate=${rate}`);
      await page.locator(".cm-content").click();
      const { heard, misses } = await page.evaluate(async ({ wire, sounds, frames }) => {
        const recorder = URL.createObjectURL(new Blob([`
          registerProcessor("recorder", class extends AudioWorkletProcessor {
            process([[left, right]]) {
              if (left) this.port.postMessage([left.slice(), right.slice()]);
              return true;
            }
          });`], { type: "text/javascript" }));
        let output!: AudioWorkletNode;
        const connect = AudioWorkletNode.prototype.connect;
        AudioWorkletNode.prototype.connect = function(...args: unknown[]) {
          output = this;
          return Reflect.apply(connect, this, args);
        };
        const engine = window.__moondspEngine!;
        const opened = await engine.openSession(() => {});
        if (opened.kind !== "opened") throw Error(opened.kind);
        await output.context.audioWorklet.addModule(recorder);
        const tap = new AudioWorkletNode(output.context, "recorder", { numberOfOutputs: 0 });
        output.connect(tap);
        const { session } = opened;
        const input = { wire, sounds } as import("../src/authoring").PlaybackInput;
        let id = 0;
        for (let attempt = 1; ; attempt++) {
          const before = engine.statistics()!.misses;
          const heard: number[] = [];
          const done = Promise.withResolvers<void>();
          tap.port.onmessage = ({ data: [left, right] }: MessageEvent<Float32Array[]>) => {
            if (!heard.length && !left.some(Boolean) && !right.some(Boolean)) return;
            for (let i = 0; i < left.length; i++) heard.push(left[i], right[i]);
            if (heard.length >= 2 * frames) done.resolve();
          };
          session.restart(++id, input);
          await done.promise;
          tap.port.onmessage = null;
          const misses = engine.statistics()!.misses - before;
          // The WebKit of Playwright calls no callback for half a second, soon after audio has
          // begun, and then all of them at once, also on a page without an engine. Such a
          // recording has a gap.
          if (!misses || attempt === 3) {
            await session.close();
            return { heard, misses };
          }
          session.pause(++id);
          await new Promise(resolve => setTimeout(resolve, 100));
        }
      }, { ...textOf(text), frames: (BLOCKS - 8) * BLOCK_FRAMES });
      const rendered = reference(text, rate);
      // The recorder sees the first block that is not silent.
      const first = Math.floor(rendered.findIndex(Boolean) / (2 * BLOCK_FRAMES)) * 2 * BLOCK_FRAMES;
      const { length } = rendered.slice(first, first + heard.length);
      expect(misses).toBe(0);
      expect(length).toBeGreaterThan(2 * 600 * BLOCK_FRAMES);
      expect(heard.slice(0, length).findIndex((sample, i) => sample !== rendered[first + i])).toBe(-1);
    });
  }
}
