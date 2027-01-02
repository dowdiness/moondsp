// How long it takes until an edit is heard, and whether the sound breaks off.
//   npm --prefix web/live run measure:playback -- [chromium|firefox|webkit] [seconds] [text...]
// Prints one line for each text, first on a quiet machine, then with a busy worker for each core.
import { availableParallelism } from "node:os";
import { chromium, firefox, webkit } from "@playwright/test";
import { preview } from "vite";
import { dense } from "./dense-score.mjs";

const [name = "chromium", seconds = "8", ...chosen] = process.argv.slice(2);
const launch = {
  chromium: () => chromium.launch({ args: ["--autoplay-policy=no-user-gesture-required"] }),
  firefox: () => firefox.launch({ firefoxUserPrefs: { "media.autoplay.default": 0, "media.autoplay.blocking_policy": 0 } }),
  webkit: () => webkit.launch(),
}[name];
if (!launch) throw new Error(`Not a browser: ${name}`);

// A note every 15.6 ms says how soon the edit is heard. What follows it makes the text large.
const short = pitch => `note("${pitch}*128").gain(0.1)`;
const long = pitch => `stack(${[short(pitch), ...Array.from({ length: 40 }, (_, i) =>
  `note("${40 + i} ~ [${50 + i} ${52 + i}] ~").gain(0.02).lpf(sine.range(300, 3000)).pan(tri).release(0.3)`)].join(",")})`;
// Eight copies of each line, and nearly as many notes at once as there may be.
const copies = pitch => `stack(${[short(pitch), ...Array.from({ length: 8 }, (_, i) =>
  `note("${40 + i} ${43 + i} ${47 + i} ${50 + i}").off(0.125, fast(2)).superimpose(rev()).jux(rev()).gain(0.02)`)].join(",")})`;
// What a sound remembers is memory that has to be made when the sound is changed.
const echo = (pitch, time) => `sound echo(signal, time) { output signal + 0.6 * self.ago(time); }
  stack(${short(pitch)}, note("c3 e3 g3 e3").gain(0.2).echo(${time}))`;
const pasts = (pitch, time) => `${Array.from({ length: 12 }, (_, i) =>
  `sound s${i}(pitch) { output 0.3 * sine(pitch) * decay(0.2) + 0.5 * self.ago(${time} - ${i} / 100); }`).join("\n")}
  stack(${short(pitch)}, ${Array.from({ length: 12 }, (_, i) => `note("${48 + i}").s("s${i}").gain(0.1)`).join(", ")})`;
const texts = {
  // For the size of a compiled score. 50 layers are near the limit.
  dense5: [60, 72].map(pitch => dense(5, { before: [short(pitch)] })),
  dense11: [60, 72].map(pitch => dense(11, { before: [short(pitch)] })),
  dense22: [60, 72].map(pitch => dense(22, { before: [short(pitch)] })),
  dense50: [60, 72].map(pitch => dense(50, { before: [short(pitch)] })),
  short: [short(60), short(72)],
  long: [long(60), long(72)],
  copies: [copies(60), copies(72)],
  echo: [echo(60, 170), echo(72, 169)],
  pasts: [pasts(60, 2), pasts(72, 1.9)],
};

/** Runs in the page. */
async function measure({ texts, milliseconds, busy, pause }) {
  const wait = until => new Promise(resolve => setTimeout(resolve, until - performance.now()));
  const loop = URL.createObjectURL(new Blob(["for (;;);"], { type: "text/javascript" }));
  const engine = window.__moondspEngine;
  const refusals = [];
  const opened = await engine.openSession(event => {
    if (event.kind === "problem" || event.kind === "failed") refusals.push(event);
    if (event.kind === "receipt" && event.receipt.kind !== "accepted") refusals.push(event.receipt);
  });
  if (opened.kind !== "opened") throw new Error(JSON.stringify(opened));
  const { session } = opened;
  const workers = Array.from({ length: busy }, () => new Worker(loop));
  let id = 0;
  session.restart(++id, { text: texts[0] });
  while (!engine.readOnsets(performance.now()).length) await wait(performance.now() + 5);
  const heard = [];
  const end = performance.now() + milliseconds;
  for (let next = performance.now() + 500; next < end; next += pause + (id * 37) % 50) {
    await wait(next);
    const pitch = id % 2 ? 72 : 60;
    const asked = performance.now();
    engine.readOnsets(asked);
    session.update(++id, { text: texts[pitch === 72 ? 1 : 0] });
    while (performance.now() < asked + 1000) {
      await wait(performance.now() + 2);
      // When the callback has taken the note. What the device adds is not moondsp's.
      const now = performance.now();
      if (!engine.readOnsets(now).some(({ fields }) => fields[5] === pitch)) continue;
      heard.push(now - asked);
      break;
    }
  }
  const { misses, leadFrames } = engine.statistics();
  workers.forEach(worker => worker.terminate());
  await session.close();
  heard.sort((a, b) => a - b);
  return { edits: id - 1, heard: heard.length, median: heard[heard.length >> 1], longest: heard.at(-1), misses, leadFrames, refusals };
}

const server = await preview({ preview: { port: 0, host: "127.0.0.1" }, build: { outDir: "dist-e2e" }, logLevel: "error" });
const browser = await launch();
try {
  const cases = Object.entries(texts).filter(([text]) => !chosen.length || chosen.includes(text)).flatMap(([text, both]) =>
    [0, availableParallelism()].map(busy => ({ text, busy, texts: both })));
  for (const { text, busy, texts } of cases) {
    // One after the other: they would disturb each other.
    const page = await browser.newPage();
    await page.goto(server.resolvedUrls.local[0]);
    await page.waitForFunction(() => window.__moondspEngine);
    await page.mouse.click(5, 5);
    // An old past rings out beside the new one, and there is a limit to both.
    const pause = texts[0].startsWith("sound") ? 500 : 200;
    const result = await page.evaluate(measure, { texts, busy, pause, milliseconds: 1000 * Number(seconds) });
    console.log(JSON.stringify({ browser: name, text, busy, ...result }, (_, value) =>
      typeof value === "number" ? Math.round(value) : value));
    await page.close();
  }
} finally {
  await browser.close();
  await server.close();
}
