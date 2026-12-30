// A text with sounds is the same music in the editor as on the command line.
//   node web/live/scripts/sync-assets.mjs && moon build cmd/main --target native --release
//   node web/live/scripts/compare-with-command-line.mjs <moondsp>
// tests/playback-output.spec.ts shows that a browser gives out what the engine renders.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { create_draft, draft_state, factory_catalog, prepare_playback } from "../src/generated/authoring.js";
import { ScoreProgram } from "../src/score-program.ts";
import { BLOCK_FRAMES } from "../../sound-ring.js";

const RATE = 48000;
/** That of the command line. The editor is louder. */
const GAIN = 0.3;
/** One step of a 16-bit sample, and what the two targets round differently. */
const NEAR = 1.01 / 32768;

const [commandLine] = process.argv.slice(2);
const wasm = new WebAssembly.Module(readFileSync(new URL("../public/moonbit_dsp.wasm", import.meta.url)));
const example = name => readFileSync(new URL(`../../../examples/instruments/${name}.mini`, import.meta.url), "utf8");
const folder = mkdtempSync(join(tmpdir(), "moondsp-"));

/** What the editor sends to its compiler. */
function prepared(text) {
  let draft;
  create_draft(text, factory_catalog(), created => { draft = created; }, message => { throw new Error(message); });
  const { ok, input, message } = JSON.parse(prepare_playback(draft));
  assert(ok, message);
  return { wire: input, sounds: JSON.parse(draft_state(draft)).sounds };
}

class Editor {
  program = new ScoreProgram(wasm, RATE, () => {});
  constructor(text) {
    this.program.wasm.player_set_gain(GAIN);
    this.take(text, "beginning");
  }
  take(text, from) {
    const score = this.program.compile(prepared(text));
    assert("words" in score, score.message);
    assert.equal(this.program.take(score, from), null);
  }
  /** Play blocks until these cycles are over, and give their samples, left and right in turn. */
  play(cycles) {
    const samples = [];
    const length = 2 * Math.ceil(cycles * RATE * 240 / this.program.snapshot().tempo);
    while (samples.length < length) {
      this.program.process();
      for (let i = 0; i < BLOCK_FRAMES; i++) {
        samples.push(this.program.wasm.player_left_sample(i), this.program.wasm.player_right_sample(i));
      }
    }
    return samples.slice(0, length);
  }
}

/** What the command line writes of these cycles. Behind them is what still rings. */
function written(text, from, to) {
  const path = join(folder, "out.wav");
  execFileSync(commandLine, ["-", "--cycles", `${from}..${to}`, "-o", path], { input: text, stdio: ["pipe", "ignore", "pipe"] });
  const wav = readFileSync(path);
  assert.deepEqual([wav.readUInt16LE(20), wav.readUInt16LE(22), wav.readUInt32LE(24)], [1, 2, RATE]);
  const data = wav.subarray(wav.indexOf("data") + 8);
  return Array.from({ length: data.length / 2 }, (_, i) => data.readInt16LE(2 * i) / 32768);
}

function same(what, heard, expected) {
  assert(expected.length >= heard.length && heard.some(sample => Math.abs(sample) > 0.01), `${what}: nothing to compare`);
  const at = heard.findIndex((sample, i) => !(Math.abs(sample - expected[i]) < NEAR));
  assert.equal(at, -1, `${what} differs after ${at / 2 / RATE} s: ${heard[at]} in the editor, ${expected[at]} on the command line`);
  console.log(`${what}: ${(heard.length / 2 / RATE).toFixed(2)} s are the same`);
}

/** A text of which one place reads otherwise. */
function changed(text, old, now) {
  assert.equal(text.split(old).length, 2, `'${old}' is not there once`);
  return text.replace(old, now);
}

try {
  for (const [name, cycles] of [["beep", 4], ["five", 4], ["echoes", 8]]) {
    const text = example(name);
    same(name, new Editor(text).play(cycles), written(text, 0, cycles));
  }

  // What is changed while it plays is, when the old notes and echoes are over, the last text.
  let text = example("beep");
  const editor = new Editor(text);
  for (const [old, now] of [["saw(pitch)", "saw(pitch * 2)"], ["echo(0.3)", "echo(0.2)"], ["500 4000", "700 3000"]]) {
    editor.play(0.4);
    text = changed(text, old, now);
    editor.take(text, "here");
  }
  const { cyclePosition } = editor.program.snapshot();
  editor.play(16 - cyclePosition);
  same("beep, changed three times", editor.play(2), written(text, 16, 18));
} finally {
  rmSync(folder, { recursive: true });
}
