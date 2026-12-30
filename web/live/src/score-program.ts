import { instantiateMoonBitWasm, wasmFunction } from "../../moonbit-wasm.js";
import { BLOCK_FRAMES } from "../../sound-ring.js";
import type { PlaybackInput, SourceProblem } from "./authoring";
import type { PlayerSnapshot, Refusal } from "./playback-protocol";

type ProgramExports = WebAssembly.Exports & {
  sample_store_init(sampleRate: number): number;
  player_init(blockSize: number): number;
  player_set_gain(gain: number): number;
  player_process(): number;
  player_left_sample(index: number): number;
  player_right_sample(index: number): number;
  player_state(): number;
  player_mode(): number;
  player_cycle_position(): number;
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
  score_text_clear(): void;
  score_text_push(unit: number): void;
  score_words_expect(count: number): void;
  score_word_push(word: number): void;
  score_word_count(): number;
  score_word(index: number): number;
  score_sounds(): number;
  score_compile(): number;
  score_take(restart: number, between: WebAssembly.ExportValue): number;
  score_restart(between: WebAssembly.ExportValue): number;
};

// The order of the constructors in browser/*.mbt.
const STATES = ["Empty", "Ready", "Playing", "Paused", "Ended", "Fault"] as const;
const MODES = ["none", "pattern", "song"] as const;
const ACCEPTED = 0, RESTART_REQUIRED = 2, PROBLEM = 3;

/** A score to compile, and the text of the sounds that it can name beside the built-in ones. */
export type ScoreText = Pick<PlaybackInput, "wire" | "sounds">;
/** What becomes of it. */
export type CompiledScore = Readonly<{ words: Int32Array<ArrayBuffer>; sounds: string }>;

/** The WebAssembly program that reads, compiles and plays scores, with a player in it. */
export class ScoreProgram {
  readonly wasm: ProgramExports;
  private readonly between: WebAssembly.ExportValue;
  /** The sounds that were read last. */
  private sounds = "";

  /** `between` runs after each piece of work that `take` and `restart` do. It may render. */
  constructor(module: WebAssembly.Module, sampleRate: number, between: () => void) {
    this.wasm = instantiateMoonBitWasm(module).exports as ProgramExports;
    this.between = wasmFunction(between);
    if (!this.wasm.sample_store_init(sampleRate)) throw new Error("The sample store cannot be made");
    if (!this.wasm.player_init(BLOCK_FRAMES)) throw new Error(`Nothing can be played at ${sampleRate} Hz`);
  }

  private push(text: string): void {
    this.wasm.score_text_clear();
    for (let i = 0; i < text.length; i++) this.wasm.score_text_push(text.charCodeAt(i));
  }

  private read(sounds: string): Refusal | null {
    if (sounds === this.sounds) return null;
    this.push(sounds);
    const refusal = this.refusal(this.wasm.score_sounds());
    if (!refusal) this.sounds = sounds;
    return refusal;
  }

  compile({ wire, sounds }: ScoreText): CompiledScore | SourceProblem | Refusal {
    const { wasm } = this;
    const unread = this.read(sounds);
    if (unread) return unread;
    this.push(wire);
    const answer = wasm.score_compile();
    if (answer === PROBLEM) return JSON.parse(this.message()) as SourceProblem;
    const refusal = this.refusal(answer);
    if (refusal) return refusal;
    const words = new Int32Array(wasm.score_word_count());
    for (let i = 0; i < words.length; i++) words[i] = wasm.score_word(i);
    return { words, sounds };
  }

  /** Play a score from its beginning, or let it go on from where the old one is. */
  take({ words, sounds }: CompiledScore, from: "beginning" | "here"): Refusal | null {
    const { wasm } = this;
    const unread = this.read(sounds);
    if (unread) return unread;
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
    if (!this.wasm.player_process()) throw new Error(this.message());
  }

  snapshot(): PlayerSnapshot {
    const { wasm } = this;
    return {
      state: STATES[wasm.player_state()],
      mode: MODES[wasm.player_mode()],
      cyclePosition: wasm.player_cycle_position(),
      samplePosition: wasm.player_sample_position(),
      tempo: wasm.player_bpm(),
      rejectedCount: wasm.player_rejected_count(),
    };
  }

  private refusal(answer: number): Refusal | null {
    if (answer === ACCEPTED) return null;
    return { kind: answer === RESTART_REQUIRED ? "restart-required" : "rejected", message: this.message() };
  }

  private message(): string {
    let message = "";
    for (let i = 0; i < this.wasm.player_error_length(); i++) message += String.fromCharCode(this.wasm.player_error_char(i));
    return message;
  }
}
