import { expect, test } from "@playwright/test";
import { insertText, platformKeys, openPitchControls, readCode, replaceCode } from "./editor-helpers";

test("catalog changes preserve accepted highlights through an error and repair it without an edit", async ({ page }) => {
  await page.goto("/");
  await replaceCode(page, 'let beat = s("bd*4"); beat');
  await page.locator("#start").click();
  const hit = page.locator(".cm-playback-atom").filter({ hasText: "bd" });
  await expect(hit).toBeVisible();
  await page.locator(".cm-content").press(`${(await platformKeys(page)).mod}+End`);
  await insertText(page, ' + s("breath*4")');
  const problem = "unknown drum or sample name 'breath'";
  await expect(page.locator("body")).toContainText(problem);
  await expect(hit).toBeVisible();
  await page.locator("#sounds-toggle").click();
  await page.locator("#local-picker summary").click();
  const declare = (name: string) => page.locator("#local-manifest").setInputFiles({
    name: "samples.json", mimeType: "application/json",
    buffer: Buffer.from(JSON.stringify({ samples: [{ name, file: `${name}.wav`, root: "A4", channels: "mono" }] })),
  });
  await declare("rain");
  await expect(page.locator("#sample-status")).toContainText("rain");
  await expect(page.locator("body")).toContainText(problem);
  await expect(hit).toBeVisible();
  await declare("breath");
  await expect(page.locator("body")).not.toContainText(problem);
  await expect(page.locator(".cm-playback-atom").filter({ hasText: "breath" })).toBeVisible();
});

test("real onset decorations preserve editing selection, scroll and shared Undo", async ({ page }) => {
  await page.goto("/");
  const { mod } = await platformKeys(page);
  const source = 'bpm(120); note("C4 E4 G4").gain(.2)';
  await replaceCode(page, source);
  await page.locator(".moving-score__note-block").nth(2).click();
  await openPitchControls(page);
  await page.getByRole("button", { name: "Set A4", exact: true }).click();
  const edited = source.replace("G4", "A4");
  await expect.poll(() => readCode(page)).toBe(edited);
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Playing");
  const editor = page.locator(".cm-content");
  await editor.focus();
  await editor.press(`${mod}+Home`);
  for (let i = 0; i < source.indexOf("C4"); i++) await editor.press("ArrowRight");
  await editor.press("Shift+ArrowRight");
  await editor.press("Shift+ArrowRight");
  const before = await page.evaluate(() => ({
    selection: window.getSelection()?.toString(),
    scroll: document.querySelector(".cm-scroller")!.scrollTop,
  }));
  expect(before.selection).toBe("C4");
  await expect(page.locator(".cm-playback-atom").first()).toBeVisible();
  const after = await page.evaluate(() => ({
    selection: window.getSelection()?.toString(),
    scroll: document.querySelector(".cm-scroller")!.scrollTop,
  }));
  expect(after).toEqual(before);
  await expect(editor).toBeFocused();
  expect(await readCode(page)).toBe(edited);
  await page.locator("#undo").click();
  await expect.poll(() => readCode(page)).toBe(source);
});
