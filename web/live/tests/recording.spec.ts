import { readFile } from "node:fs/promises";
import { expect, test } from "@playwright/test";
import { replaceCode } from "./editor-helpers";
import { afterTake, recordingButton, updateTake } from "../src/recording-state";

test("resuming while a paused take finishes does not stop twice or enable a second take", () => {
  const paused = updateTake("recording", "pause");
  const resumed = updateTake(paused.phase, "play");
  expect(paused.stop).toBe(true);
  expect(resumed.stop).toBe(false);
  expect(recordingButton(resumed.phase).action).toBeNull();
  expect(recordingButton(afterTake(paused.phase)).action).toBeNull();
  expect(recordingButton(afterTake(resumed.phase)).action).toBe("record");
});

test("a downloaded take contains the performance on both sides of a live edit", async ({ page }) => {
  await page.goto("/");
  const record = page.locator("#record");
  await expect(record).toBeDisabled();
  const phrase = (pitch: string) => `bpm(240); note("${pitch}*4").gain(0.3)`;
  await replaceCode(page, phrase("A3"));
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Playing");
  if (!(await page.evaluate(() => typeof MediaRecorder !== "undefined"))) {
    await expect(record).toBeDisabled();
    await expect(record).toHaveAttribute("title", /unavailable/);
    test.skip(true, "This browser build does not provide MediaRecorder");
  }
  await record.click();
  await expect(record).toHaveText("Save take");
  // Follow the rendered sample clock, including on a slow-starting audio device.
  const position = async () => Number(await page.locator("#status").getAttribute("data-sample-position"));
  const start = await position();
  await expect.poll(position).toBeGreaterThan(start + 96000);
  await replaceCode(page, phrase("D5"));
  const edited = await position();
  await expect.poll(position).toBeGreaterThan(edited + 96000);
  const saved = page.waitForEvent("download");
  await record.click();
  const download = await saved;
  expect(download.suggestedFilename()).toMatch(/^moondsp-take\.(webm|ogg|m4a)$/);
  await expect(page.locator("#status")).toHaveText("Playing");
  const bytes = await readFile((await download.path())!);
  const levels = await page.evaluate(async encoded => {
    const ctx = new OfflineAudioContext(1, 1, 24000);
    const audio = await ctx.decodeAudioData(Uint8Array.from(atob(encoded), ch => ch.charCodeAt(0)).buffer);
    const data = audio.getChannelData(0);
    // Measure each pitch across short windows so note attacks and rests don't cancel out.
    function strength(start: number, hz: number) {
      let total = 0;
      for (let at = start; at + 1024 < start + data.length / 4; at += 1024) {
        let re = 0, im = 0;
        for (let i = 0; i < 1024; i++) {
          const angle = 2 * Math.PI * i * hz / audio.sampleRate;
          re += data[at + i] * Math.cos(angle);
          im += data[at + i] * Math.sin(angle);
        }
        total += re * re + im * im;
      }
      return total;
    }
    const last = Math.floor(data.length * 0.75);
    return [strength(0, 220), strength(0, 587.33), strength(last, 220), strength(last, 587.33)];
  }, bytes.toString("base64"));
  expect(levels[0]).toBeGreaterThan(levels[1] * 4);
  expect(levels[3]).toBeGreaterThan(levels[2] * 4);
  await record.click();
  await page.waitForTimeout(400);
  const second = page.waitForEvent("download");
  await page.locator("#start").click();
  await second;
  await expect(record).toBeDisabled();
});
