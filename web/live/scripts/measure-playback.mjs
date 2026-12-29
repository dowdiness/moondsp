// How long it takes until an edit is heard, and whether the sound breaks off.
//   npm --prefix web/live run measure:playback -- [chromium|firefox|webkit] [seconds]
// Prints one line for each text, first on a quiet machine, then with a busy worker for each core.
import { availableParallelism } from "node:os";
import { chromium, firefox, webkit } from "@playwright/test";
import { preview } from "vite";

const [name = "chromium", seconds = "8"] = process.argv.slice(2);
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
const texts = { short: [short(60), short(72)], long: [long(60), long(72)] };

/** Runs in the page. */
async function measure({ texts, milliseconds, busy }) {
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
  const wire = text => ({ wire: JSON.stringify({ schema: 2, text }) });
  const workers = Array.from({ length: busy }, () => new Worker(loop));
  let id = 0;
  session.restart(++id, wire(texts[0]));
  while (!engine.readOnsets(performance.now()).length) await wait(performance.now() + 5);
  const heard = [];
  const end = performance.now() + milliseconds;
  for (let next = performance.now() + 500; next < end; next += 200 + (id * 37) % 50) {
    await wait(next);
    const pitch = id % 2 ? 72 : 60;
    const asked = performance.now();
    engine.readOnsets(asked);
    session.update(++id, wire(texts[pitch === 72 ? 1 : 0]));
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
  const cases = Object.entries(texts).flatMap(([text, both]) =>
    [0, availableParallelism()].map(busy => ({ text, busy, texts: both })));
  for (const { text, busy, texts } of cases) {
    // One after the other: they would disturb each other.
    const page = await browser.newPage();
    await page.goto(server.resolvedUrls.local[0]);
    await page.waitForFunction(() => window.__moondspEngine);
    await page.mouse.click(5, 5);
    const result = await page.evaluate(measure, { texts, busy, milliseconds: 1000 * Number(seconds) });
    console.log(JSON.stringify({ browser: name, text, busy, ...result }, (_, value) =>
      typeof value === "number" ? Math.round(value) : value));
    await page.close();
  }
} finally {
  await browser.close();
  await server.close();
}
