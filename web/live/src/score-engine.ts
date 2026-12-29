import { SampleLoader, type SampleEntry, type SampleReport } from "../../sample-loader.js";
import { BLOCK_FRAMES, type RingWriter } from "../../sound-ring.js";
import type { PlayerSnapshot, Refusal } from "./playback-protocol";
import { ScoreProgram } from "./score-program";

/** A score on its way to the engine. Each belongs to a run: the first one of a run starts it. */
export type ScoreRequest = Readonly<{
  type: "score";
  id: number;
  run: number;
  /** The compiled score, or null for the one that was played last. */
  words: Int32Array | null;
  entries: readonly SampleEntry[];
}>;

/** What the engine tells the page. Frames are those of the ring. */
export type EngineReport =
  /** After the status of a run that starts. */
  | Readonly<{ type: "answer"; id: number; run: number; refusal: Refusal | null }>
  | Readonly<{ type: "status"; run: number; frame: number; snapshot: PlayerSnapshot }>
  /** Rows of browser/observation_wire.mbt, with a frame in place of the first field. */
  | Readonly<{ type: "observations"; run: number; onsets: number[][]; signals: number[][] }>;

const GAIN = 0.6;
const BLOCKS_PER_STATUS = 32;
/** A screen shows less than one value of a signal in six blocks. */
const FRAMES_PER_SIGNAL = 4 * BLOCK_FRAMES;

const ONSET_BINDINGS = 6;
const SIGNAL_FIELDS = 5;

/** Plays scores into the ring, ahead of the audio callback. */
export class ScoreEngine {
  private readonly program: ScoreProgram;
  private readonly samples: SampleLoader;
  private run = 0;
  private blocks = 0;
  /** The state that was reported last, as the program numbers it. */
  private state = 0;
  private onsets: number[][] = [];
  private signals: number[][] = [];

  constructor(
    module: WebAssembly.Module,
    sampleRate: number,
    private readonly writer: RingWriter,
    private readonly post: (report: EngineReport | SampleReport) => void,
    observes: boolean,
  ) {
    this.program = new ScoreProgram(module, sampleRate, () => this.fill());
    this.samples = new SampleLoader(this.program.wasm, post);
    this.program.wasm.player_set_gain(GAIN);
    this.program.wasm.player_onset_enable(observes ? 1 : 0);
    this.program.wasm.player_signal_enable(observes ? 1 : 0);
  }

  receive(message: ScoreRequest | { type: string }): void {
    // Others, as "wake", are only there to be received.
    if (isScore(message)) this.take(message);
    else this.samples.receive(message);
  }

  /** Fill the ring and do one other piece of work. */
  work(): "busy" | "ahead" | "silent" {
    this.writer.learn();
    this.fill();
    this.report();
    if (this.samples.step()) return "busy";
    return this.writer.isSilent() ? "silent" : "ahead";
  }

  private take({ id, run, words, entries }: ScoreRequest): void {
    this.samples.installLayout(entries);
    const starts = run !== this.run;
    const refusal = words === null ? this.program.restart() : this.program.take(words, starts ? "beginning" : "here");
    if (!refusal) {
      this.report();
      if (starts) {
        this.run = run;
        this.writer.start(run);
      }
      this.reportStatus();
    }
    this.post({ type: "answer", id, run, refusal });
  }

  private fill(): void {
    // There is nothing to hear before the first run.
    while (this.run && this.writer.isDue()) this.render();
  }

  private render(): void {
    const { program: { wasm }, writer } = this;
    const { frame } = writer;
    const sample = wasm.player_sample_position();
    this.program.process();
    writer.write(wasm.player_left_sample, wasm.player_right_sample);
    this.observe(frame, sample);
    this.blocks += 1;
    if (this.blocks >= BLOCKS_PER_STATUS || wasm.player_state() !== this.state) this.reportStatus();
  }

  private reportStatus(): void {
    this.blocks = 0;
    this.state = this.program.wasm.player_state();
    this.post({ type: "status", run: this.run, frame: this.writer.frame, snapshot: this.program.snapshot() });
  }

  /** Keep the rows of the block that was rendered: `sample` of the player is `frame`. */
  private observe(frame: number, sample: number): void {
    const { wasm } = this.program;
    const row = (field: typeof wasm.player_onset_field, index: number, count: number) => {
      const fields = [(frame + field(index, 0) - sample) | 0];
      for (let i = 1; i < count; i++) fields.push(field(index, i));
      return fields;
    };
    for (let i = 0; i < wasm.player_onset_count(); i++) {
      const bindings = wasm.player_onset_field(i, ONSET_BINDINGS);
      this.onsets.push(row(wasm.player_onset_field, i, ONSET_BINDINGS + 1 + 3 * bindings));
    }
    wasm.player_onset_clear();
    if (frame % FRAMES_PER_SIGNAL === 0) {
      for (let i = 0; i < wasm.player_signal_count(); i++) this.signals.push(row(wasm.player_signal_field, i, SIGNAL_FIELDS));
    }
    wasm.player_signal_clear();
  }

  private report(): void {
    const { onsets, signals } = this;
    if (!onsets.length && !signals.length) return;
    this.post({ type: "observations", run: this.run, onsets, signals });
    this.onsets = [];
    this.signals = [];
  }
}

function isScore(message: { type: string }): message is ScoreRequest {
  return message.type === "score";
}
