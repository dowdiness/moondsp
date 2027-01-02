import { expect, test, type Page } from "@playwright/test";
import { insertText, openPitchControls, readCode, replaceCode } from "./editor-helpers";
import { expectFrequency, tone } from "./local-sample-helpers";
import { Draft } from "../src/authoring";

const BEEP = "sound beep(pitch, open = 2000) { output 0.4 * saw(pitch).lpf(open) * decay(0.4); }";
const TUNE = 'note("a4 ~ e5 a5").s("beep").open("500 4000")';
const ECHO = "sound echo(signal, time) { output signal + 0.6 * self.ago(time).lpf(1500); }";
/** One steady sine, whose pitch can be measured. */
const HUM = "sound hum(pitch) { output 0.5 * sine(pitch) * attack(0.01).release(0.01); }";

const log = (page: Page) => page.locator("#log");

/** Select `old`, which is in the code once, on one line, and write `text` over it, as an author does. */
async function change(page: Page, old: string, text: string) {
  const { left, right, y } = await page.evaluate(old => {
    const walker = document.createTreeWalker(document.querySelector(".cm-content")!, NodeFilter.SHOW_TEXT);
    const nodes: Text[] = [];
    while (walker.nextNode()) nodes.push(walker.currentNode as Text);
    const from = nodes.map(node => node.data).join("").indexOf(old);
    if (from < 0) throw Error(`no '${old}'`);
    const x = (offset: number) => {
      const range = document.createRange();
      for (const node of nodes) {
        if (offset < node.length) {
          range.setStart(node, offset);
          range.setEnd(node, offset + 1);
          break;
        }
        offset -= node.length;
      }
      return range.getBoundingClientRect();
    };
    const [first, last] = [x(from), x(from + old.length - 1)];
    return { left: first.left, right: last.right, y: (first.top + first.bottom) / 2 };
  }, old);
  await page.mouse.move(left + 1, y);
  await page.mouse.down();
  await page.mouse.move(right - 1, y);
  await page.mouse.up();
  expect(await page.evaluate(() => getSelection()!.toString())).toBe(old);
  await insertText(page, text);
}

async function play(page: Page, source: string) {
  await page.goto("/");
  await expect(page.locator("body")).toHaveAttribute("data-authoring", "ready");
  await replaceCode(page, source);
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Playing");
}

test("a sound above the score plays, and is changed while it plays without starting anew", async ({ page }) => {
  await play(page, `${HUM}\nnote("a4").s("hum")`);
  await expectFrequency(page, 440);
  const starts = await page.evaluate(() => {
    const trace: string[] = [];
    new MutationObserver(() => trace.push(document.querySelector("#status")!.textContent!))
      .observe(document.querySelector("#status")!, { childList: true, characterData: true, subtree: true });
    Object.assign(window, { trace });
    return Number(document.querySelector<HTMLElement>("#status")!.dataset.samplePosition);
  });
  await change(page, "sine(pitch)", "sine(pitch * 2)");
  await expectFrequency(page, 880);
  expect(await page.evaluate(() => (window as unknown as { trace: string[] }).trace.filter(state => state !== "Playing"))).toEqual([]);
  expect(Number(await page.locator("#status").getAttribute("data-sample-position"))).toBeGreaterThan(starts);
  await expect(log(page)).not.toHaveClass(/error/);
});

test("a text of more than 30,000 characters plays, and is changed while it plays", async ({ page }) => {
  const notes = Array.from({ length: 300 }, (_, i) => `// ${i}: what this part is for, and how it came to sound like this. ${"-".repeat(50)}`);
  const long = [HUM, ...notes, 'note("a4").s("hum")'].join("\n");
  expect(long.length).toBeGreaterThan(30_000);
  await play(page, long);
  await expectFrequency(page, 440);
  await page.keyboard.press("ControlOrMeta+End");
  await insertText(page, ".fast(2).transpose(12)");
  await expectFrequency(page, 880);
  await expect(log(page)).not.toHaveClass(/error/);
});

test("a mistake in a sound is marked in it, and the last good text plays on", async ({ page }) => {
  await play(page, `${HUM}\nnote("a4").s("hum")`);
  await expectFrequency(page, 440);
  await change(page, "sine(pitch)", "sine(pich)");
  await expect(log(page)).toContainText("pich");
  await expect(page.locator(".cm-line").first().locator(".cm-diagnostic-error")).toHaveText("p");
  await expect(page.locator("#status")).toHaveText("Playing");
  await expectFrequency(page, 440);
  // The page has the whole text of what plays, and gives it back.
  await page.locator("#restore-score").click();
  expect(await readCode(page)).toBe(`${HUM}\nnote("a4").s("hum")`);
  await expect(log(page)).not.toHaveClass(/error/);
});

test("a wrong number in a sound that nothing uses is marked, and the last good text plays on", async ({ page }) => {
  const dull = "sound dull(signal) { output 0.5 * signal * decay(1); }";
  await play(page, `${dull}\n${HUM}\nnote("a4").s("hum")`);
  await expectFrequency(page, 440);
  await change(page, "decay(1)", "decay(9999)");
  await expect(log(page)).toContainText("'decay' has to be from 0 to 3600 seconds, not 9999");
  await expect(page.locator(".cm-line").first().locator(".cm-diagnostic-error")).toHaveText("9");
  await expect(page.locator("#status")).toHaveText("Playing");
  await expectFrequency(page, 440);
  await change(page, "decay(9999)", "decay(2)");
  await expect(log(page)).not.toHaveClass(/error/);
  await expectFrequency(page, 440);
});

test("of many quick edits, some of them wrong, the last one is heard", async ({ page }) => {
  await play(page, `${HUM}\nnote("a4").s("hum")`);
  for (const times of ["3", "(", "4", "1 * ", "2 * pich", "2"]) {
    await replaceCode(page, `${HUM.replace("sine(pitch)", `sine(pitch * ${times})`)}\nnote("a4").s("hum")`);
  }
  await expectFrequency(page, 880);
  await expect(log(page)).not.toHaveClass(/error/);
  await page.waitForTimeout(300);
  await expectFrequency(page, 880);
});

test("a sound of the score plays beside a recorded sample, and they cannot share a name", async ({ page }) => {
  test.setTimeout(30_000);
  await play(page, `${HUM}\nnote("a4").s("hum")`);
  await page.locator("#sounds-toggle").click();
  await page.locator("#local-picker summary").click();
  await page.locator("#local-file").setInputFiles(tone(660));
  await page.locator("#local-name").fill("breath");
  await page.locator("#local-load").click();
  await expect(page.locator("#local-list")).toContainText("Loaded");
  await page.locator("#local-file").setInputFiles(tone(660));
  await page.locator("#local-name").fill("hum");
  await page.locator("#local-load").click();
  await expect(page.locator("#local-status")).toContainText("duplicate sound name 'hum'");
  await expect(page.locator("#local-list")).not.toContainText("hum");
  await expect(log(page)).not.toHaveClass(/error/);
  await page.locator("#sounds-toggle").click();
  await replaceCode(page, `${HUM}\nnote("a4 ~").s("hum") + note("~ a4").s("breath")`);
  await expectFrequency(page, 660);
  await expectFrequency(page, 440);
  await replaceCode(page, `${HUM.replace("hum", "breath")}\nnote("a4").s("breath")`);
  await expect(log(page)).toContainText("duplicate sound name 'breath'");
  await expect(page.locator(".cm-diagnostic-error")).toHaveText("b");
});

test("a sound is one language and the score another", async ({ page }) => {
  await play(page, `${BEEP}\n${ECHO}\n${TUNE}.gain(0.8)`);
  await expect(log(page)).not.toHaveClass(/error/);
  // The one knob is that of the score.
  await expect(page.locator(".cm-inline-control")).toHaveCount(1);
  const colour = (word: string) => page.locator(".cm-line span").filter({ hasText: new RegExp(`^${word}$`) }).first()
    .evaluate(span => getComputedStyle(span).color);
  const plain = await page.locator(".cm-content").evaluate(content => getComputedStyle(content).color);
  for (const word of ["sound", "output", "beep"]) expect(await colour(word), word).not.toBe(plain);

  await page.locator(".cm-line").last().click();
  await page.keyboard.press("End");
  await page.keyboard.type(".ec");
  await page.keyboard.press("Control+Space");
  await page.locator(".cm-completionLabel").filter({ hasText: /^echo$/ }).click();
  await expect.poll(() => readCode(page)).toContain(".gain(0.8).echo(time)");
});

test("a phrase keeps its open controls while the names of its sound change", async ({ page }) => {
  await play(page, `${BEEP}\n${TUNE}`);
  await page.locator(".cm-line").last().click();
  await openPitchControls(page);
  await change(page, "sound beep(pitch, open = 2000)", "sound beep(pitch, open = 2000, loud = 0.4)");
  await change(page, "0.4 *", "loud *");
  await page.locator(".cm-line").last().click();
  await page.keyboard.press("End");
  await page.keyboard.type(".lo");
  await page.keyboard.press("Control+Space");
  await expect(page.locator(".cm-completionLabel").filter({ hasText: /^loud$/ })).toBeVisible();
  await expect(page.locator(".pattern-pitch-editor")).toHaveAttribute("open", "");
});

test("pitch controls stay open when the cursor leaves the phrase at once", async ({ page }) => {
  await play(page, `${BEEP}\n${TUNE}`);
  await page.locator(".cm-line").last().click();
  await expect(page.locator(".pattern-pitch-editor")).toBeVisible();
  // In one step, as the browser tells of the opening only after it.
  await page.evaluate(() => {
    document.querySelector<HTMLElement>(".pattern-pitch-editor > summary")!.click();
    document.querySelector(".cm-content")!
      .dispatchEvent(new KeyboardEvent("keydown", { key: "Home", ctrlKey: true, bubbles: true, cancelable: true }));
  });
  await expect(page.locator(".pattern-pitch-editor")).toHaveCount(0);
  await page.locator(".cm-line").last().click();
  await expect(page.locator(".pattern-pitch-editor")).toHaveAttribute("open", "");
});

test("a preview plays a sound of the score as it is written now", async ({ page }) => {
  await page.goto("/");
  await expect(page.locator("body")).toHaveAttribute("data-authoring", "ready");
  await page.evaluate(() => {
    const heard: number[] = [];
    const start = AudioBufferSourceNode.prototype.start;
    AudioBufferSourceNode.prototype.start = function(...args) {
      const samples = this.buffer!.getChannelData(0);
      let rises = 0;
      for (let i = 1; i < this.buffer!.sampleRate / 4; i++) if (samples[i - 1] < 0 && samples[i] >= 0) rises++;
      heard.push(Math.round(rises / 10) * 40);
      return Reflect.apply(start, this, args);
    };
    Object.assign(window, { heard });
  });
  const heard = () => page.evaluate(() => (window as unknown as { heard: number[] }).heard);
  await replaceCode(page, `${HUM.replace("pitch)", "pitch = 440)")}\ns("hum")`);
  await page.locator("#sounds-toggle").click();
  const preview = page.getByRole("button", { name: "Preview hum", exact: true });
  await preview.click();
  await expect.poll(heard).toEqual([440]);
  await change(page, "sine(pitch)", "sine(pitch * 2)");
  await expect(log(page)).not.toHaveClass(/error/);
  await expect.poll(async () => { await preview.click(); return (await heard()).at(-1); }).toBe(880);
  await expect(page.locator("#sound-browser-error")).toBeHidden();
  await replaceCode(page, 's("bd")');
  await expect(preview).toHaveCount(0);
});

test("Help says how a sound is written, and what it shows can be played", async ({ page }) => {
  await page.goto("/");
  await page.getByRole("button", { name: "Help", exact: true }).click();
  await page.getByText("Write a sound", { exact: true }).click();
  const help = page.locator("#write-a-sound");
  for (const part of ["sine(pitch, bend = 0)", "attack(seconds)"]) await expect(help.locator("dt").filter({ hasText: part })).toBeVisible();
  const shown = await help.locator("pre").allTextContents();
  expect(shown).toHaveLength(2);
  for (const text of shown) expect(new Draft(text).state().problem, text).toBeNull();
});
