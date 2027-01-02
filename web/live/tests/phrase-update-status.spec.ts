import { expect, test } from "@playwright/test";
import type { PlaybackView } from "../src/playback";
import { phraseUpdateFeedback } from "../src/phrase-update-status";
import { replaceCode } from "./editor-helpers";

function playback(overrides: Partial<PlaybackView> = {}): PlaybackView {
  return {
    status: { kind: "running" }, state: "Playing", currentSource: 'note("60")',
    acceptedVersion: [1, 2], draftVersion: [1, 2], inFlightVersions: [], draftStatus: "accepted",
    tempo: 120, samplePosition: 0, mode: "pattern", cyclePosition: 0,
    parts: [], rejectedCount: 0, misses: 0, feedback: null, diagnostic: null,
    ...overrides,
  };
}

test("an accepted edit stops showing submission feedback", () => {
  expect(phraseUpdateFeedback(playback())).toBeNull();
});

test("older acceptance cannot settle a newer draft; rejection scope is score-wide", () => {
  const newer = phraseUpdateFeedback(playback({ draftStatus: "accepted", acceptedVersion: [1, 1], draftVersion: [1, 2] }));
  expect(newer).toMatchObject({ scope: "phrase", tone: "neutral" });
  const rejected = phraseUpdateFeedback(playback({ draftStatus: "rejected", state: "Paused" }));
  expect(rejected).toMatchObject({ scope: "score", tone: "error" });
  const restart = phraseUpdateFeedback(playback({ draftStatus: "restart-required" }));
  expect(restart).toMatchObject({ text: "Song layout changed · Restart to apply", scope: "score", tone: "neutral" });
});

test("accepted changes settle during a long note without waiting for its next attack", async ({ page }) => {
  await page.goto("/");
  await replaceCode(page, 'note("60").slow(4)');
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Playing");
  await expect.poll(async () => Number(await page.locator("#status").getAttribute("data-sample-position"))).toBeGreaterThan(0);
  await page.locator(".moving-score__note-block").click();
  await page.locator(".moving-score__canvas").press("ArrowUp");
  const update = page.locator(".score-pattern .phrase-update[role=status]");
  await page.locator("#source-toggle").click();
  await replaceCode(page, 'note("62").slow(4)');
  await page.locator("#source-toggle").click();
  await expect(page.locator("#draft-status")).toHaveAttribute("data-state", "accepted");
  await expect(update).toBeHidden();
  await expect(page.locator("#status")).toHaveText("Playing");
});
