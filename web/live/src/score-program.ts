import { instantiateMoonBitWasm, wasmFunction } from "../../moonbit-wasm.js";
import { pushText } from "../../sample-loader.js";
import { BLOCK_FRAMES } from "../../sound-ring.js";
import type { SourceProblem } from "./authoring";
import type { PlayerSnapshot, PlayingPart, Refusal } from "./playback-protocol";

type ProgramExports = WebAssembly.Exports & {
  sample_store_init(sampleRate: number): number;
  player_init(blockSize: number): number;
  player_process(): number;
  player_left_sample(index: number): number;
  player_right_sample(index: number): number;
  player_state(): number;
  player_mode(): number;
  player_cycle_position(): number;
  player_parts(): number;
  player_part_cycle(index: number): number;
  player_part_id_length(index: number): number;
  player_part_id_char(index: number, at: number): number;
  player_sample_position(): number;
  player_bpm(): number;
  player_rejected_count(): number;
  player_error_length(): number;
  player_error_char(index: number): number;
  player_onset_enable(enabled: number): void;
  player_onset_count(): number;
  player_onset_field(index: number, field: number): number;
  player_onset_clear(): void;
  player_signal_enable(enabled: number): void;
  player_signal_count(): number;
  player_signal_field(index: number, field: number): number;
  player_signal_clear(): void;
  text_clear(): void;
  text_push(unit: number): void;
  score_identity_push(number: number): void;
  score_words_expect(count: number): void;
  score_word_push(word: number): void;
  score_word_count(): number;
  score_word(index: number): number;
  score_compile(): number;
  score_take(restart: number, between: WebAssembly.ExportValue): number;
  score_restart(between: WebAssembly.ExportValue): number;
};

// The order of the constructors in browser/*.mbt.
const STATES = ["Empty", "Ready", "Playing", "Paused", "Ended", "Fault"] as const;
const MODES = ["none", "pattern", "song"] as const;
const ACCEPTED = 0, RESTART_REQUIRED = 2, PROBLEM = 3;

/** A text to compile, with the identities of its parts if it is a document (`PlaybackInput`). */
export type ScoreText = Readonly<{ text: string; identities?: readonly number[] }>;
/** The text of a document. */
export type DocumentText = Required<ScoreText>;
/** What becomes of it. The sounds in the text are read again where it is played. */
export type CompiledScore = Readonly<{ words: Int32Array<ArrayBuffer>; text: string }>;

/** The WebAssembly program that reads, compiles and plays scores, with a player in it. */
export class ScoreProgram {
  readonly wasm: ProgramExports;
  /** The block that was rendered last. */
  readonly left = new Float32Array(BLOCK_FRAMES);
  readonly right = new Float32Array(BLOCK_FRAMES);
  private readonly between: WebAssembly.ExportValue;

  /** `between` runs after each piece of work that `take` and `restart` do. It may render. */
  constructor(module: WebAssembly.Module, sampleRate: number, between: () => void) {
    this.wasm = instantiateMoonBitWasm(module).exports as ProgramExports;
    this.between = wasmFunction(between);
    if (!this.wasm.sample_store_init(sampleRate)) throw new Error("The sample store cannot be made");
    if (!this.wasm.player_init(BLOCK_FRAMES)) throw new Error(`Nothing can be played at ${sampleRate} Hz`);
  }

  compile({ text, identities }: ScoreText): CompiledScore | SourceProblem | Refusal {
    const { wasm } = this;
    pushText(wasm, text);
    for (const number of identities ?? []) wasm.score_identity_push(number);
    const answer = wasm.score_compile();
    if (answer === PROBLEM) return JSON.parse(this.message()) as SourceProblem;
    const refusal = this.refusal(answer);
    if (refusal) return refusal;
    const words = new Int32Array(wasm.score_word_count());
    for (let i = 0; i < words.length; i++) words[i] = wasm.score_word(i);
    return { words, text };
  }

  /** Play a score from its beginning, or let it go on from where the old one is. */
  take({ words, text }: CompiledScore, from: "beginning" | "here"): Refusal | null {
    const { wasm } = this;
    pushText(wasm, text);
    wasm.score_words_expect(words.length);
    for (const word of words) wasm.score_word_push(word);
    return this.refusal(wasm.score_take(from === "beginning" ? 1 : 0, this.between));
  }

  /** Play the score that was taken last from its beginning. */
  restart(): Refusal | null {
    return this.refusal(this.wasm.score_restart(this.between));
  }

  /** Render the next block. */
  process(): void {
    const { wasm, left, right } = this;
    if (!wasm.player_process()) throw new Error(this.message());
    for (let i = 0; i < BLOCK_FRAMES; i++) {
      left[i] = wasm.player_left_sample(i);
      right[i] = wasm.player_right_sample(i);
    }
  }

  snapshot(): PlayerSnapshot {
    const { wasm } = this;
    return {
      state: STATES[wasm.player_state()],
      mode: MODES[wasm.player_mode()],
      cyclePosition: wasm.player_cycle_position(),
      parts: this.parts(),
      samplePosition: wasm.player_sample_position(),
      tempo: wasm.player_bpm(),
      rejectedCount: wasm.player_rejected_count(),
    };
  }

  private parts(): PlayingPart[] {
    const { wasm } = this;
    return Array.from({ length: wasm.player_parts() }, (_, i) => ({
      id: this.string(wasm.player_part_id_length(i), at => wasm.player_part_id_char(i, at)),
      cycle: wasm.player_part_cycle(i),
    }));
  }

  private refusal(answer: number): Refusal | null {
    if (answer === ACCEPTED) return null;
    return { kind: answer === RESTART_REQUIRED ? "restart-required" : "rejected", message: this.message() };
  }

  private message(): string {
    return this.string(this.wasm.player_error_length(), at => this.wasm.player_error_char(at));
  }

  private string(length: number, unit: (at: number) => number): string {
    let text = "";
    for (let at = 0; at < length; at++) text += String.fromCharCode(unit(at));
    return text;
  }
}
