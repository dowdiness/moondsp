import { commitSampleLayout, type SampleEntry } from "../../sample-loader.js";
import { announce, type SoundRing } from "../../sound-ring.js";
import type { SourceProblem } from "./authoring";
import type { Refusal } from "./playback-protocol";
import type { ScoreRequest } from "./score-engine";
import { ScoreProgram } from "./score-program";

export type CompilerSetup = Readonly<{
  module: WebAssembly.Module;
  sampleRate: number;
  ring: SoundRing;
  engine: MessagePort;
}>;
/** Without a text it asks for the last one again. It comes this way to stay in order. */
export type Submission = Readonly<{ id: number; run: number; wire: string | null; entries: readonly SampleEntry[] }>;
/** Follows each text. */
export type Compiled = Readonly<{ id: number; refusal: SourceProblem | Refusal | null }>;

self.onmessage = ({ data }: MessageEvent<CompilerSetup>) => {
  const { module, sampleRate, ring, engine } = data;
  // It never plays. It is there to say what a score is compiled for.
  const program = new ScoreProgram(module, sampleRate, () => {});
  const send = (request: ScoreRequest, transfer: Transferable[]) => {
    engine.postMessage(request, transfer);
    announce(ring);
  };
  self.onmessage = ({ data }: MessageEvent<Submission>) => {
    const { id, run, wire, entries } = data;
    if (wire === null) return send({ type: "score", id, run, words: null, entries }, []);
    if (!commitSampleLayout(program.wasm, entries)) throw new Error("The samples were refused");
    const words = program.compile(wire);
    const isCompiled = words instanceof Int32Array;
    if (isCompiled) send({ type: "score", id, run, words, entries }, [words.buffer]);
    postMessage({ id, refusal: isCompiled ? null : words } satisfies Compiled);
  };
};
