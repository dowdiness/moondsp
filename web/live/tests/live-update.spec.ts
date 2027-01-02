import { expect, test } from "@playwright/test";
import { replaceCode } from "./editor-helpers";

test("live edits can rotate and subdivide a playing loop", async ({ page }) => {
  await page.goto("/");
  await replaceCode(page, 'bpm(120); note("60 64").iter(2)');
  await page.locator("#start").click();
  const status = page.locator("#status");
  await expect(status).toHaveText("Playing");
  await replaceCode(page, 'bpm(135); note("60 64").iter(3).ply(2)');
  await expect(status).toHaveAttribute("data-tempo", "135");
  await expect(status).toHaveText("Playing");
  await expect(page.locator("#log")).not.toHaveClass(/error/);
});

test("invalid Restart preserves a paused song, and Play resumes it without compiling the editor", async ({ page }) => {
  await page.goto("/");
  await replaceCode(page, 'note("60").slow(8).room(0.5)');
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Playing");
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Paused");
  const position = await page.locator("#status").getAttribute("data-sample-position");
  await replaceCode(page, "note(");
  await expect(page.locator("#log")).toHaveClass(/error/);
  await page.locator("#restart").click();
  await expect(page.locator("#status")).toHaveText("Paused");
  await expect(page.locator("#status")).toHaveAttribute("data-sample-position", position!);
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Playing");
  await expect(page.locator("#log")).toHaveClass(/error/);
  await replaceCode(page, 'note("67").slow(8)');
  await expect(page.locator("#log")).not.toHaveClass(/error/);
});

test("Ended accepts a different song without starting; Play begins its latest version", async ({ page }) => {
  await page.goto("/");
  await replaceCode(page, 'bpm(1000); song(section("a",1,silence()),part("first","a"))');
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Ended");
  const endedPosition = await page.locator("#status").getAttribute("data-sample-position");
  await replaceCode(page, 'bpm(30); note("67").slow(8)');
  await expect(page.locator("#status")).toHaveAttribute("data-tempo", "30");
  await expect(page.locator("#status")).toHaveText("Ended");
  await expect(page.locator("#status")).toHaveAttribute("data-sample-position", endedPosition!);
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Playing");
  await expect(page.locator("#status")).toHaveAttribute("data-tempo", "30");
});

test("playback details tell the cycle of the part that plays, as loopCycle counts it", async ({ page }) => {
  await page.goto("/");
  await replaceCode(page, 'bpm(960); song(section("a",4,note("60")),section("b",4000,note("62")),part("intro","a"),part("verse","b"))');
  const parts = page.locator("#playback-parts");
  await expect(parts).toHaveAttribute("hidden");
  await page.locator("#start").click();
  // The verse starts at cycle 4 of the song, and counts from 0.
  await expect(parts).toHaveText(/^verse: cycle \d+$/);
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Paused");
  const position = Number((await page.locator("#playback-position").textContent())!.match(/[\d.]+/)![0]);
  const cycle = Number((await parts.textContent())!.match(/\d+/)![0]);
  // The position is rounded to two digits.
  expect(position - 4).toBeGreaterThanOrEqual(cycle);
  expect(position - 4).toBeLessThanOrEqual(cycle + 1);
  await page.getByRole("button", { name: "Help", exact: true }).click();
  await page.getByText("Playback details", { exact: true }).click();
  await expect(parts).toBeVisible();
});

// Each gain is one a score may have, and their product is too large for a number.
const HUGE = `1${"0".repeat(200)}`;

test("notes dropped for an out-of-range value are reported while playing", async ({ page }) => {
  await page.goto("/");
  await replaceCode(page, `note("60 64").gain("${HUGE} 1").gain("${HUGE} 1")`);
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Playing");
  await expect(page.locator("#change-timing")).toBeVisible();
  await expect(page.locator("#change-timing")).toContainText(/notes? (was|were) dropped: a value was out of range\./);
});

test("a dropped note stays visible after the song ends until the next run", async ({ page }) => {
  await page.goto("/");
  await replaceCode(page, `bpm(1000); song(section("a",1,note("60").gain(${HUGE}).gain(${HUGE})),part("first","a"))`);
  const play = page.locator("#start");
  const status = page.locator("#status");
  const notice = page.locator("#change-timing");
  await play.click();
  await expect(status).toHaveText("Ended");
  await expect(notice).toBeVisible();
  await expect(notice).toContainText("1 note was dropped");
  await replaceCode(page, 'bpm(90); note("67")');
  await expect(status).toHaveAttribute("data-tempo", "90");
  await expect(notice).toBeVisible();
  await expect(notice).toContainText("1 note was dropped");
  await play.click();
  await expect(status).toHaveText("Playing");
  // On a slow machine it can still tell that the sound broke off.
  await expect(notice).not.toContainText("dropped");
});
