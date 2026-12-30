import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";
import { buildParser } from "@lezer/generator";
import { EditorState } from "@codemirror/state";
import { applySoundEdit, findSoundTarget, targetSoundName } from "../src/sound-edit";
import { parseSoundCatalog } from "../src/sound-catalog";
import {
  beginAudition,
  clearAudition,
  createBrowserModel,
  endAudition,
  failAudition,
  nextNavigationSound,
  projectSoundRows,
  selectFilter,
} from "../src/sound-browser-model";
import { readCode, replaceCode } from "./editor-helpers";

const parser = buildParser(readFileSync(new URL("../src/lang/minilive.grammar", import.meta.url), "utf8"));

function stateAt(doc: string, cursorMarker = "|"): EditorState {
  const pos = doc.indexOf(cursorMarker);
  const text = pos >= 0 ? doc.slice(0, pos) + doc.slice(pos + 1) : doc;
  return EditorState.create({
    doc: text,
    selection: { anchor: pos >= 0 ? pos : 0 },
  });
}

function applyEditToDoc(doc: string, sound: string): string {
  const state = stateAt(doc);
  const target = findSoundTarget(state, parser.parse(state.doc.toString()));
  expect(target, doc).not.toBeNull();
  const edit = applySoundEdit(target!, sound);
  return state.update({ changes: edit.changes }).state.doc.toString();
}

const TEST_VOCAB = {
  sounds: [
    { name: "bd", description: "bass drum", source: "instrument" },
    { name: "triangle", description: "soft triangle tone", source: "instrument" },
    { name: "bass", description: "bass line", source: "instrument" },
    { name: "piano_c4", description: "piano C4", source: "recorded" },
    { name: "ping", description: "ping", source: "generated" },
    { name: "burst", description: "burst", source: "generated" },
  ],
  defaultSound: "triangle",
  signals: [],
  calls: [],
} as const;

test("findSoundTarget and applySoundEdit append or replace .s() on note and chord phrases", () => {
  expect(applyEditToDoc('note("C4 |E4")', "bass")).toBe('note("C4 E4").s("bass")');
  expect(applyEditToDoc('chord("Cm7 |F7").slow(2)', "pad")).toBe('chord("Cm7 F7").slow(2).s("pad")');
  expect(applyEditToDoc('note("C4 |E4").s("pad").gain(0.6)', "pluck")).toBe('note("C4 E4").s("pluck").gain(0.6)');
  expect(applyEditToDoc('let lead = note("|C4").s("pad").s("bass").lpf(1200)', "piano_c4")).toBe(
    'let lead = note("C4").s("pad").s("piano_c4").lpf(1200)',
  );
  // Cursor on the same line outside the chain still resolves to the nearest note/chord chain.
  expect(applyEditToDoc('|let lead = note("C4 E4")', "sawtooth")).toBe('let lead = note("C4 E4").s("sawtooth")');

  const omitted = stateAt('note("|C4")');
  const omittedTarget = findSoundTarget(omitted, parser.parse(omitted.doc.toString()))!;
  expect(omittedTarget.site.kind).toBe("append");
  expect(targetSoundName(omittedTarget, "triangle")).toBe("triangle");

  const explicit = stateAt('note("|C4").s("bass")');
  const explicitTarget = findSoundTarget(explicit, parser.parse(explicit.doc.toString()))!;
  expect(explicitTarget.site.kind).toBe("replace");
  expect(targetSoundName(explicitTarget, "triangle")).toBe("bass");
});

test("a sound written by name is replaced in place, and a rhythm of names keeps its steps", () => {
  expect(applyEditToDoc('s("ba|ss").gain(0.5)', "pad")).toBe('s("pad").gain(0.5)');
  expect(applyEditToDoc('s("ba|ss") + note("C4")', "pad")).toBe('s("pad") + note("C4")');
  expect(applyEditToDoc('s("bd |sd")', "pad")).toBe('s("bd sd").s("pad")');
  expect(applyEditToDoc('s("bd |sd").s("pad")', "ping")).toBe('s("bd sd").s("ping")');

  const rhythm = stateAt('s("bd |sd")');
  expect(targetSoundName(findSoundTarget(rhythm, parser.parse(rhythm.doc.toString()))!, "triangle")).toBeNull();
  const blankState = stateAt('note("C4")\n|');
  expect(findSoundTarget(blankState, parser.parse(blankState.doc.toString()))).toBeNull();
});

test("parseSoundCatalog resolves audition plans from vocabulary", () => {
  const catalog = parseSoundCatalog({
    ...TEST_VOCAB,
    sounds: [
      ...TEST_VOCAB.sounds,
      { name: "breath", source: "local", description: "local" },
      { name: "beep", source: "written", description: "a sound of this score" },
    ],
  });

  expect(catalog.defaultSound).toBe("triangle");
  const byName = new Map(catalog.sounds.map(s => [s.name, s]));
  expect(byName.get("breath")?.audition).toEqual({ kind: "local", name: "breath", score: 'bpm(120); s("breath").slow(64)' });
  expect(byName.get("beep")).toMatchObject({
    category: "instrument",
    audition: { kind: "written", score: 'bpm(120); s("beep").gate(0.5)' },
  });
  expect(byName.get("triangle")).toMatchObject({
    audition: { kind: "synthesized", score: 'bpm(120); s("triangle").gate(0.5)' },
  });
  expect(byName.get("bass")).toMatchObject({
    audition: { kind: "synthesized", score: 'bpm(120); s("bass").gate(0.5)' },
  });
  expect(byName.get("piano_c4")).toMatchObject({
    audition: { kind: "recorded", name: "piano_c4", score: 'bpm(120); s("piano_c4").slow(64)' },
  });
  expect(byName.get("ping")).toMatchObject({
    audition: { kind: "synthesized", score: 'bpm(120); s("ping")' },
  });
  expect(byName.get("burst")).toMatchObject({
    audition: { kind: "synthesized", score: 'bpm(120); s("burst")' },
  });
  // The editor's drums have a tab of their own; they sound like any instrument.
  expect(byName.get("bd")).toMatchObject({
    category: "drum",
    audition: { kind: "synthesized", score: 'bpm(120); s("bd").gate(0.5)' },
  });
});

test("sound-browser-model transitions filter, selection, preview, error, and keyboard navigation purely", () => {
  const catalog = parseSoundCatalog(TEST_VOCAB);
  const soundByName = (name: string) => catalog.sounds.find(s => s.name === name)!;
  const piano = soundByName("piano_c4");
  const ping = soundByName("ping");
  const burst = soundByName("burst");

  const state = stateAt('note("|C4")');
  const target = findSoundTarget(state, parser.parse(state.doc.toString()));
  let model = createBrowserModel(catalog, target);

  // Initial model has no selected row, while the default sound is marked applied.
  const initialRows = projectSoundRows(model);
  expect(initialRows.every(r => !r.selected && !r.previewing)).toBe(true);
  expect(initialRows.find(r => r.sound.name === "triangle")?.applied).toBe(true);

  // Filtering narrows visible rows and keeps keyboard navigation within visible items.
  model = selectFilter(model, "sample");
  const visible = projectSoundRows(model).filter(r => r.visible).map(r => r.sound.name);
  expect(visible).toEqual(["piano_c4", "ping", "burst"]);

  expect(nextNavigationSound(model, "ArrowDown", null)).toBe(piano);
  expect(nextNavigationSound(model, "ArrowDown", piano)).toBe(ping);
  expect(nextNavigationSound(model, "End", ping)).toBe(burst);
  expect(nextNavigationSound(model, "ArrowUp", burst)).toBe(ping);

  // Stale endAudition or failAudition for a previous sound does not disturb a newer preview.
  model = beginAudition(model, burst);
  expect(endAudition(model, ping).audition).toEqual({ kind: "previewing", sound: burst });
  expect(failAudition(model, ping, "stale error")).toBe(model);
  expect(endAudition(model, burst).audition).toEqual({ kind: "selected", sound: burst });
  expect(failAudition(model, burst, "decode failed")).toMatchObject({
    audition: { kind: "selected", sound: burst },
    error: "decode failed",
  });
  expect(clearAudition(model)).toMatchObject({ audition: { kind: "idle" }, error: null });
});

test("sound browser lists voices, samples, and drums, applies .s(), and Undo restores the score", async ({ page }) => {
  let wasmRequests = 0;
  await page.route("**/moonbit_dsp.wasm", async route => {
    wasmRequests++;
    await route.continue();
  });
  await page.goto("/");
  await expect(page.locator("#start")).toBeEnabled();

  await replaceCode(page, 'bpm(120);\nnote("C4 E4 G4").gain(0.7)');
  // Place cursor on the note() line.
  await page.locator(".cm-line").nth(1).click();

  await page.locator("#sounds-toggle").click();
  const drawer = page.locator("#sound-browser");
  await expect(drawer).toBeVisible();
  await expect(drawer.locator(".sound-row.is-selected")).toHaveCount(0);
  await expect(drawer.getByRole("button", { name: "Use triangle" })).toHaveAttribute("aria-pressed", "true");

  // Built-in voices, samples, and drums are all listed.
  await expect(drawer.locator('.sound-row[data-sound="bass"]')).toBeVisible();
  await expect(drawer.locator('.sound-row[data-sound="piano_c4"]')).toBeVisible();
  await expect(drawer.locator('.sound-row[data-sound="bd"]')).toBeVisible();

  // Category filter tabs narrow the list.
  await drawer.getByRole("tab", { name: "Samples" }).click();
  await expect(drawer.locator('.sound-row[data-sound="piano_c4"]')).toBeVisible();
  await expect(drawer.locator('.sound-row[data-sound="bass"]')).toBeHidden();

  await drawer.getByRole("tab", { name: "All" }).click();

  // Picking a sound edits the phrase under the cursor.
  await drawer.getByRole("button", { name: "Use bass" }).click();
  await expect.poll(() => readCode(page)).toBe('bpm(120);\nnote("C4 E4 G4").gain(0.7).s("bass")');
  await expect(drawer.getByRole("button", { name: "Use bass" })).toHaveAttribute("aria-pressed", "true");

  // Picking a sample updates the existing .s() in place.
  await drawer.getByRole("button", { name: "Use piano_c4" }).click();
  await expect.poll(() => readCode(page)).toBe('bpm(120);\nnote("C4 E4 G4").gain(0.7).s("piano_c4")');

  // Notes can play a drum too.
  await drawer.getByRole("button", { name: "Use bd" }).click();
  await expect.poll(() => readCode(page)).toBe('bpm(120);\nnote("C4 E4 G4").gain(0.7).s("bd")');
  await expect(drawer.getByRole("button", { name: "Use bd" })).toHaveAttribute("aria-pressed", "true");
  await page.locator("#undo").click();

  // Undo restores the previous sound, and a second Undo restores the original phrase.
  await page.locator("#undo").click();
  await expect.poll(() => readCode(page)).toBe('bpm(120);\nnote("C4 E4 G4").gain(0.7).s("bass")');
  await page.locator("#undo").click();
  await expect.poll(() => readCode(page)).toBe('bpm(120);\nnote("C4 E4 G4").gain(0.7)');

  // Previewing a built-in voice, procedural samples (ping/burst), and a FLAC sample produces no error banner.
  for (const name of ["pluck", "ping", "burst", "piano_c4"]) {
    const btn = drawer.getByRole("button", { name: `Preview ${name}` });
    await btn.click();
    await expect(btn).toHaveAttribute("aria-pressed", "true");
    await expect(page.locator("#sound-browser-error")).toBeHidden();
  }

  // Clicking a sound name selects & auditions it, and ArrowDown moves selection & focus to the next visible sound.
  const firstRow = drawer.locator('.sound-row[data-sound="triangle"]');
  const secondRow = drawer.locator('.sound-row[data-sound="bass"]');
  const firstPreview = drawer.getByRole("button", { name: "Preview triangle" });
  const secondPreview = drawer.getByRole("button", { name: "Preview bass" });
  await firstPreview.locator(".sound-name").click();
  await expect(firstPreview).toBeFocused();
  await expect(firstRow).toHaveClass(/is-selected/);
  await page.keyboard.press("ArrowDown");
  await expect(secondPreview).toBeFocused();
  await expect(secondRow).toHaveClass(/is-selected/);
  await expect(firstRow).not.toHaveClass(/is-selected/);
  await expect(secondPreview).toHaveAttribute("aria-pressed", "true");
  await expect(secondPreview).toHaveAttribute("aria-pressed", "false");
  await expect(page.locator("#sound-browser-error")).toBeHidden();

  // Opening Help closes the Sounds drawer (mutually exclusive side drawer group).
  await page.locator("#cheat-toggle").click();
  await expect(page.locator("#cheat")).toBeVisible();
  await expect(drawer).toBeHidden();

  // Starting main playback reuses the Wasm module already compiled for sound auditioning.
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Playing");
  expect(wasmRequests).toBe(1);
});

test("a synthesized preview finishes without changing the live score or its tempo", async ({ page }) => {
  await page.goto("/");
  await expect(page.locator("#start")).toBeEnabled();
  const source = 'bpm(93); note("C4 E4 G4")';
  await replaceCode(page, source);
  await page.locator("#start").click();
  await expect(page.locator("#status")).toHaveText("Playing");
  await page.locator("#sounds-toggle").click();
  const preview = page.getByRole("button", { name: "Preview pluck", exact: true });
  await preview.click();
  await expect(preview).toHaveAttribute("aria-pressed", "true");
  await expect(preview).toHaveAttribute("aria-pressed", "false");
  await expect(page.locator("#sound-browser-error")).toBeHidden();
  await expect(page.locator("#status")).toHaveText("Playing");
  await expect(page.getByText("93 BPM", { exact: true })).toBeVisible();
  expect(await readCode(page)).toBe(source);
});
