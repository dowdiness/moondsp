// How long the engine takes for a block of 128 frames, and to compile a text and take the score,
// in a worker, without an audio device.
//   npm --prefix web/live run measure:blocks -- [chromium|firefox|webkit] [milliseconds] [text...]
// At 1000 beats per minute, where a block is as wide as it can be. Two texts that differ in
// one thing only say what that thing costs.
import { readFileSync } from "node:fs";
import { chromium, firefox, webkit } from "@playwright/test";
import { createServer } from "vite";
import { dense } from "./dense-score.mjs";

const BLOCK_MS = 128 / 48;
const [name = "chromium", milliseconds = "1000", ...chosen] = process.argv.slice(2);
const browserType = { chromium, firefox, webkit }[name];
if (!browserType) throw new Error(`Not a browser: ${name}`);

const fastest = text => `bpm(1000);\n${text}`;
const example = file => readFileSync(new URL(`../../../examples/${file}.mini`, import.meta.url), "utf8");
const layers = count => fastest(`stack(${Array.from({ length: count }, (_, i) =>
  `s("hh*16").gain(0.02).pan(${(i % 9 + 1) / 10}).lpf(${1000 + i * 50})`).join(",")})`);
const rests = times => fastest(`note("60${" ~".repeat(999)}").fast(${times})`);
const texts = {
  // As written, at their own tempo.
  "light-orbit": example("light-orbit"),
  "kalimba-garden": example("kalimba-garden"),
  // For the size of a compiled score. 50 layers are near the limit.
  "dense 1": dense(1),
  "dense 5": dense(5),
  "dense 11": dense(11),
  "dense 22": dense(22),
  "dense 50": dense(50),
  "dense 5, unnamed": dense(5, { named: false }),
  "dense 5, 1000 bpm": dense(5, { bpm: 1000 }),
  "dense 11, 1000 bpm": dense(11, { bpm: 1000 }),
  "dense 22, 1000 bpm": dense(22, { bpm: 1000 }),
  "layers 75": layers(75),
  "layers 95": layers(95),
  "layers 117": layers(117),
  // 244 notes begin in each block. Then each of them also goes through 29 transforms.
  "notes": fastest(`note("60").fast(22000)`),
  "notes, 29 rev": fastest(`note("60").fast(22000)${".rev()".repeat(29)}`),
  // The limits are for 1000 bpm. These are near them, at a tempo of music, where a block has an eighth.
  "notes, 125 bpm": `bpm(125);\nnote("60").fast(180000)`,
  "notes, 24 rev, 125 bpm": `bpm(125);\nnote("60").fast(90000)${".rev()".repeat(24)}`,
  // All at one moment, twice a second, and nothing between.
  "1000 notes at once, 125 bpm": `bpm(125);\nlet a = note("60").gain(0.001);\nstack(${Array(1000).fill("a").join(",")})`,
  // Values that are read in each block whatever the tempo: of sounds that are held, and of what
  // follows a phrase, each through all that moves it.
  "held notes, 64,000 reads": `bpm(125);\nlet a = note("60").slow(64).s("pad").gain(0.001)${".attack(sine)".repeat(14)}${".late(1)".repeat(14)};\nstack(${Array(136).fill("a").join(",")})`,
  "effects, 64,000 reads": `sound echo(signal, time) { output signal + 0.5 * self.ago(time); }\nbpm(125);\nlet a = note("60").echo(0.01)${".gain(sine)".repeat(12)}${".late(1)".repeat(12)};\nstack(${Array(125).fill("a").join(",")})`,
  "effects, nothing read": `sound echo(signal, time) { output signal + 0.5 * self.ago(time); }\nbpm(125);\nlet a = note("60").echo(0.01);\nstack(${Array(125).fill("a").join(",")})`,
  // Notes and the members of a score that they are in, as many as there can be at once.
  "1020 members, 125 bpm": `bpm(125);\nstack(${Array.from({ length: 1020 }, (_, i) => `note("${30 + i % 60}").slow(64).gain(${(i % 17 + 1) / 100000})`).join(",")})`,
  // A note and 999 rests, 0.1, 1, 10 and 100 times in a block.
  "rests 9": rests(9),
  "rests 90": rests(90),
  "rests 900": rests(900),
  "rests 9000": rests(9000),
};

/** Runs in the page. */
async function time(data) {
  const module = await WebAssembly.compileStreaming(fetch("/moonbit_dsp.wasm"));
  const worker = new Worker("/scripts/block-timer.ts", { type: "module" });
  try {
    return await new Promise((resolve, reject) => {
      worker.onmessage = event => resolve(event.data);
      worker.onerror = event => reject(new Error(event.message));
      worker.postMessage({ module, ...data });
    });
  } finally {
    worker.terminate();
  }
}

const server = await createServer({ server: { port: 0, host: "127.0.0.1", hmr: false }, logLevel: "error" });
await server.listen();
const browser = await browserType.launch();
try {
  for (const [text, source] of Object.entries(texts)) {
    if (chosen.length && !chosen.includes(text)) continue;
    // With an empty cache: WebKit refuses a worker that the server answers with 304, which has no headers.
    const page = await browser.newPage();
    await page.goto(`${server.resolvedUrls.local[0]}favicon.svg`);
    const { refused, mean, longestOfSixteen, compile, take, words } = await page.evaluate(time, { text: source, milliseconds: Number(milliseconds) });
    console.log(JSON.stringify({ browser: name, text, ...(refused ? { refused } : {
      microseconds: Math.round(1000 * mean), ofBlock: `${(100 * mean / BLOCK_MS).toFixed(1)}%`, longestOfSixteen: Math.round(1000 * longestOfSixteen), words, compile, take,
    }) }));
    await page.close();
  }
} finally {
  await browser.close();
  await server.close();
}
