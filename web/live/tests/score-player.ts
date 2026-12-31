import { readFile } from "node:fs/promises";
import { BLOCK_FRAMES, RingControl, RingReader, RingWriter, createRing } from "../../sound-ring.js";
import { ScoreEngine, type EngineReport } from "../src/score-engine";
import { ScoreProgram, type CompiledScore, type ScoreText } from "../src/score-program";

export const RATE = 48000;
export const wasm = new WebAssembly.Module(await readFile(new URL("../../../_build/wasm-gc/release/build/dowdiness/moondsp-browser/moondsp-browser.wasm", import.meta.url)));
const compiler = new ScoreProgram(wasm, RATE, () => {});

export function compile(text: string | ScoreText): CompiledScore {
  const score = compiler.compile(typeof text === "string" ? { text } : text);
  if (!("words" in score)) throw Error(score.message);
  return score;
}

/** The engine, the ring and the callback in one thread, which take turns. */
export class ScorePlayer {
  readonly ring = createRing(RATE);
  readonly control = new RingControl(this.ring);
  readonly reports: EngineReport[] = [];
  readonly engine: ScoreEngine;
  private readonly reader = new RingReader(this.ring);

  constructor(
    observes = true,
    private readonly report: (report: EngineReport) => void = () => {},
    /** The frame of the audio context. */
    private context = 0,
  ) {
    this.engine = new ScoreEngine(wasm, RATE, new RingWriter(this.ring, RATE), message => {
      const report = structuredClone(message) as EngineReport;
      this.reports.push(report);
      this.report(report);
    }, observes);
  }

  /** Give the engine a text, or null for the last one again, and return its answer. */
  send(id: number, run: number, text: string | ScoreText | null): EngineReport {
    this.engine.receive({ type: "score", id, run, score: text === null ? null : compile(text), entries: [] });
    return this.reports.at(-1)!;
  }

  /** The left channel of the next blocks. */
  listen(blocks: number): number[] {
    const heard: number[] = [];
    for (let block = 0; block < blocks; block++) {
      this.engine.work();
      heard.push(...this.callback());
    }
    return heard;
  }

  /** The engine does nothing until the sound breaks off. */
  miss(): void {
    const { misses } = this.control.statistics();
    while (this.control.statistics().misses === misses) this.callback();
  }

  private callback(): Float32Array {
    const left = new Float32Array(BLOCK_FRAMES);
    this.reader.read(left, new Float32Array(BLOCK_FRAMES), this.context);
    this.context += BLOCK_FRAMES;
    return left;
  }

  reportsOf<T extends EngineReport["type"]>(type: T): Extract<EngineReport, { type: T }>[] {
    return this.reports.filter((report): report is Extract<EngineReport, { type: T }> => report.type === type);
  }
}
