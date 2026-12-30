import { SampleLoader, type SampleEntry, type SampleLoad } from "../../sample-loader.js";
import { BLOCK_FRAMES } from "../../sound-ring.js";
import { ScoreProgram } from "./score-program";

const SECONDS = 0.85;
const FADE_OUT_SECONDS = 0.02;

export type PreviewRequest = Readonly<{
  text: string;
  /** The samples that the user added, if the text names one of them. */
  entries?: readonly SampleEntry[];
  /** The sample that is heard, to its end. */
  load?: SampleLoad;
}>;
export type Preview = Readonly<{ left: Float32Array<ArrayBuffer>; right: Float32Array<ArrayBuffer> }>;

/** Renders the beginning of a score, as loud as the engine plays it. */
export class Previewer {
  private readonly program: ScoreProgram;
  private readonly samples: SampleLoader;

  constructor(module: WebAssembly.Module, readonly sampleRate: number) {
    this.program = new ScoreProgram(module, sampleRate, () => {});
    this.samples = new SampleLoader(this.program.wasm, () => {});
  }

  render({ text, entries = [], load }: PreviewRequest): Preview {
    const { program, sampleRate } = this;
    this.samples.installLayout(entries);
    if (load) this.fill(load);
    const score = program.compile({ text });
    if (!("words" in score)) throw new Error(score.message);
    const refusal = program.take(score, "beginning");
    if (refusal) throw new Error(refusal.message);

    const length = load ? load.data.length / load.channels : SECONDS * sampleRate;
    const blocks = Math.ceil(length / BLOCK_FRAMES);
    const left = new Float32Array(blocks * BLOCK_FRAMES);
    const right = new Float32Array(left.length);
    for (let block = 0; block < blocks; block++) {
      program.process();
      left.set(program.left, block * BLOCK_FRAMES);
      right.set(program.right, block * BLOCK_FRAMES);
    }
    const fade = Math.min(left.length, Math.floor(FADE_OUT_SECONDS * sampleRate));
    for (let i = 1; i <= fade; i++) {
      left[left.length - i] *= i / fade;
      right[right.length - i] *= i / fade;
    }
    return { left, right };
  }

  private fill(load: SampleLoad): void {
    const { samples } = this;
    samples.receive(load);
    while (samples.step());
    const { failed, overLimit } = samples.status();
    const name = samples.names[load.slot];
    const failure = failed.find(sample => sample.name === name)?.reason
      ?? overLimit.find(sample => sample.name === name)?.limit;
    if (failure) throw new Error(`${name}: ${failure}`);
  }
}
