import { readFile } from "node:fs/promises";
import { BLOCK_FRAMES, RingControl, RingReader, RingWriter, createRing } from "../../sound-ring.js";
import { ScoreEngine, type EngineReport } from "../src/score-engine";
import { ScoreProgram } from "../src/score-program";

export const RATE = 48000;
export const wasm = new WebAssembly.Module(await readFile(new URL("../../../_build/wasm-gc/release/build/browser/browser.wasm", import.meta.url)));
const compiler = new ScoreProgram(wasm, RATE, () => {});

export function compile(text: string): Int32Array {
  const words = compiler.compile(JSON.stringify({ schema: 2, text }));
  if (!(words instanceof Int32Array)) throw Error(words.message);
  return words;
}

/** The engine, the ring and the callback in one thread, which take turns. */
export class ScorePlayer {
  readonly ring = createRing();
  readonly control = new RingControl(this.ring);
  readonly reports: EngineReport[] = [];
  readonly engine: ScoreEngine;
  private readonly reader = new RingReader(this.ring);
  private context = 0;

  constructor(observes = true, private readonly report: (report: EngineReport) => void = () => {}) {
    this.engine = new ScoreEngine(wasm, RATE, new RingWriter(this.ring, RATE), message => {
      const report = structuredClone(message) as EngineReport;
      this.reports.push(report);
      this.report(report);
    }, observes);
  }

  /** Give the engine a text, or null for the last one again, and return its answer. */
  send(id: number, run: number, text: string | null): EngineReport {
    this.engine.receive({ type: "score", id, run, words: text === null ? null : compile(text), entries: [] });
    return this.reports.at(-1)!;
  }

  /** The left channel of the next blocks. */
  listen(blocks: number): number[] {
    const heard: number[] = [];
    for (let block = 0; block < blocks; block++) {
      this.engine.work();
      const left = new Float32Array(BLOCK_FRAMES);
      this.reader.read(left, new Float32Array(BLOCK_FRAMES), this.context);
      this.context += BLOCK_FRAMES;
      heard.push(...left);
    }
    return heard;
  }

  reportsOf<T extends EngineReport["type"]>(type: T): Extract<EngineReport, { type: T }>[] {
    return this.reports.filter((report): report is Extract<EngineReport, { type: T }> => report.type === type);
  }
}
