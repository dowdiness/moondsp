import { expect, test } from "@playwright/test";
import { boxOf, centerOf, openPitchControls, readCode, replaceCode } from "./editor-helpers";

test("subdivision and group repetition preserve suffixes and share source history", async ({ page }) => {
  await page.goto("/");
  const source = '// nested phrase\nnote("C4*2@2  D4 E4").fast(1.5).gain(.2)';
  await replaceCode(page, source);
  await page.locator(".moving-score__note-block").first().click();
  await page.locator(".moving-score__structure-details > summary").click();
  await page.getByRole("button", { name: "Split", exact: true }).click();
  const split = source.replace("C4*2@2", "[C4 C4]*2@2");
  await expect.poll(() => readCode(page)).toBe(split);
  await page.locator(".moving-score__group").first().click();
  const repeat = page.getByRole("spinbutton", { name: "Repeat selected source" });
  await expect(page.locator(".moving-score__note.is-selected")).toHaveCount(4);
  await repeat.fill("3");
  await repeat.press("Tab");
  await expect.poll(() => readCode(page)).toBe(split.replace("*2", "*3"));
  await page.locator("#undo").click();
  await expect.poll(() => readCode(page)).toBe(split);
  await page.locator("#undo").click();
  await expect.poll(() => readCode(page)).toBe(source);
});

test("repeated occurrences edit one source atom without flattening its group", async ({ page }) => {
  await page.goto("/");
  const source = 'note("[C4  Eb4]*2 G4").rev().gain(.2)';
  await replaceCode(page, source);
  await page.locator(".moving-score__note-block").first().click();
  await openPitchControls(page);
  await page.getByRole("button", { name: "Set D4", exact: true }).click();
  await expect.poll(() => readCode(page)).toBe(source.replace("C4", "D4"));
  await expect(page.locator(".moving-score__note.is-selected")).toHaveCount(2);
  await page.locator("#undo").click();
  await expect.poll(() => readCode(page)).toBe(source);
});

test("a keyboard boundary edit preserves the following onset and is one Undo", async ({ page }) => {
  await page.goto("/");
  const source = 'note("C4  D4 E4").gain(.2)';
  await replaceCode(page, source);
  await page.locator(".moving-score__structure-details > summary").click();
  const boundary = page.locator(".moving-score__boundary").first();
  await boundary.evaluate(element => (element as SVGElement).focus());
  await boundary.press("ArrowRight");
  await expect.poll(() => readCode(page)).toBe(source.replace("C4  D4 E4", "C4@11  D4@9 E4@10"));
  await page.locator("#undo").click();
  await expect.poll(() => readCode(page)).toBe(source);
});

test("fractional phrase stretch and gate retain outer transforms and produce real audio", async ({ page }) => {
  await page.goto("/");
  const source = 'bpm(120); note("[C4 Eb4]*2 G4").fast(1.5).gain(.2)';
  await replaceCode(page, source);
  await page.locator(".structure-timing > summary").click();
  const stretch = page.getByRole("spinbutton", { name: "Phrase stretch factor" });
  await stretch.fill("0.5");
  await stretch.press("Tab");
  const stretched = `${source}.slow(0.5)`;
  await expect.poll(() => readCode(page)).toBe(stretched);
  const gate = page.getByRole("spinbutton", { name: "Phrase gate fraction" });
  await gate.fill("0.25");
  await gate.press("Tab");
  await expect.poll(() => readCode(page)).toBe(`${stretched}.gate(0.25)`);
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Playing");
  await expect.poll(() => page.evaluate(() => {
    const samples = new Float32Array(2048);
    window.__moondspEngine!.readWaveform(samples);
    return samples.reduce((peak, sample) => Math.max(peak, Math.abs(sample)), 0);
  })).toBeGreaterThan(0.001);
  await page.locator("#undo").click();
  await expect.poll(() => readCode(page)).toBe(stretched);
  await expect(page.locator("#status")).toHaveText("Playing");
});

test("Enter on a selected group starts no single-step edit", async ({ page }) => {
  await page.goto("/");
  const source = 'note("[C4 D4] E4").gain(.2)';
  await replaceCode(page, source);
  await page.locator(".moving-score__note-block").first().click();
  await page.locator(".moving-score__structure-details > summary").click();
  await page.locator(".moving-score__group").first().click();
  await expect(page.locator(".moving-score__note.is-selected")).toHaveCount(2);
  const canvas = page.locator(".moving-score__canvas");
  await canvas.focus();
  await canvas.press("Enter");
  await expect(page.locator(".moving-score__message")).not.toContainText("Drawing");
  await expect(page.locator(".moving-score__preview-block")).toHaveCount(0);
  expect(await readCode(page)).toBe(source);
});

test("the weights in <> move by whole cycles, by key, slider and edge", async ({ page }) => {
  await page.goto("/");
  const source = 'note("<C4@3 D4 E4>").gain(.2)';
  const moved = source.replace("C4@3 D4", "C4@2 D4@2");
  await replaceCode(page, source);
  await page.locator(".moving-score__note-block").first().click();
  await page.locator(".moving-score__structure-details > summary").click();
  // D4 and E4 last one cycle each: only the boundary after C4 can move.
  const boundary = page.locator(".moving-score__boundary");
  await expect(boundary).toHaveCount(1);
  await boundary.evaluate(element => (element as SVGElement).focus());
  await boundary.press("ArrowLeft");
  await expect.poll(() => readCode(page)).toBe(moved);
  await page.locator("#undo").click();
  await expect.poll(() => readCode(page)).toBe(source);

  const share = page.getByRole("slider", { name: "Share with next step" });
  await expect(share).toHaveValue("3");
  await share.focus();
  await share.press("ArrowLeft");
  await expect.poll(() => readCode(page)).toBe(moved);
  await page.locator("#undo").click();
  await expect.poll(() => readCode(page)).toBe(source);

  const [first, second] = [await boxOf(page.locator(".moving-score__note-block").nth(0)), await boxOf(page.locator(".moving-score__note-block").nth(1))];
  const edge = await centerOf(page.locator('.moving-score__note-edge[data-edge="right"]').first());
  await page.mouse.move(edge.x, edge.y);
  await page.mouse.down();
  await page.mouse.move(first.x + (second.x + second.width - first.x) / 2, edge.y, { steps: 5 });
  await page.mouse.up();
  await expect.poll(() => readCode(page)).toBe(moved);
});

test("the slider reaches the last cycle whatever the weights add up to", async ({ page }) => {
  for (const cycles of [9, 11, 12, 13, 15]) {
    await page.goto("/");
    await replaceCode(page, `note("<C4@${cycles - 1} D4>")`);
    await page.locator(".moving-score__note-block").first().click();
    await page.locator(".moving-score__structure-details > summary").click();
    const share = page.getByRole("slider", { name: "Share with next step" });
    await expect(share).toHaveValue(String(cycles - 1));
    await share.focus();
    await share.press("ArrowLeft");
    await expect.poll(() => readCode(page)).toBe(`note("<C4@${cycles - 2} D4@2>")`);
    await share.focus();
    await share.press("ArrowRight");
    await expect.poll(() => readCode(page)).toBe(`note("<C4@${cycles - 1} D4@1>")`);
  }
});

test("a weight that would make <> longer than the editor shows is refused, and says why", async ({ page }) => {
  await page.goto("/");
  // Names of sounds, which only their own kind of notation can read.
  const source = 's("<bd sd@15>").gain(.2)';
  await replaceCode(page, source);
  const weight = page.getByRole("spinbutton", { name: "Relative weight" });
  await page.locator(".structure-timing > summary").click();
  await weight.fill("2");
  await weight.press("Tab");
  await expect(page.locator(".note-properties > .step-feedback")).toContainText("up to 16 cycles; this one repeats after 17");
  expect(await readCode(page)).toBe(source);
  await expect(weight).toHaveValue("1");
});

test("a copy is refused when the editor could not show it, whatever the kind of notation", async ({ page }) => {
  await page.goto("/");
  const long = `note("<${Array.from({ length: 16 }, () => "C4").join(" ")}>")`;
  await replaceCode(page, long);
  await page.locator(".moving-score__note-block").first().click();
  await page.getByRole("button", { name: "Duplicate" }).click();
  await expect(page.locator(".moving-score")).toContainText("up to 16 cycles; this one repeats after 17");
  expect(await readCode(page)).toBe(long);
});
